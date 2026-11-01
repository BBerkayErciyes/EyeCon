import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/device_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/ocr_providers.dart';
import '../../app/providers/persistence_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/announcement.dart';
import '../speech/announcement_keys.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/device_ports.dart';

enum TextReadingPhase { idle, capturing, recognizing, done, failed }

class TextReadingState {
  final TextReadingPhase phase;

  /// Son okunan tam metin (ekranda gösterilir); yoksa boş.
  final String text;

  /// Hata veya "metin yok" gibi kullanıcıya gösterilen kısa mesaj.
  final String? message;

  const TextReadingState({
    this.phase = TextReadingPhase.idle,
    this.text = '',
    this.message,
  });

  bool get isBusy =>
      phase == TextReadingPhase.capturing ||
      phase == TextReadingPhase.recognizing;
}

/// "Metin Oku": o anki kamera karesini alır, OCR'dan geçirir ve metni kritik
/// öncelikle sesli okutur. Asistanın (kameranın) çalışıyor olması gerekir.
class TextReadingController extends Notifier<TextReadingState> {
  /// Yakalama isteğinden sonra kare için beklenecek en uzun süre (testlerde kısaltılır).
  static Duration frameTimeout = const Duration(seconds: 4);

  /// Çok uzun metinler tehlike uyarılarını uzun süre bekletmesin diye sesli
  /// okuma bu kadar karakterle sınırlıdır; tam metin ekranda kalır.
  static const int maxSpokenCharacters = 500;

  @override
  TextReadingState build() => const TextReadingState();

  Future<void> readText({
    RecognitionTrigger trigger = RecognitionTrigger.ui,
  }) async {
    if (state.isBusy) return;

    state = const TextReadingState(phase: TextReadingPhase.capturing);

    Future<CameraFrame>? nextFrame;

    try {
      final frames = ref.read(frameSourceProvider);

      // Yakalama isteğinden önce dinlemeye başla; kare hemen gelebilir.
      nextFrame = frames.frames.first.timeout(frameTimeout);

      await frames.requestCapture(CaptureResolution.svga);

      final frame = await nextFrame;

      state = const TextReadingState(phase: TextReadingPhase.recognizing);

      final raw = await ref.read(textReaderProvider).readText(frame.jpegBytes);
      final text = _clean(raw);

      if (text.isEmpty) {
        state = const TextReadingState(
          phase: TextReadingPhase.done,
          message: 'Metin bulunamadı.',
        );
        _say('Metin bulunamadı.');
        return;
      }

      state = TextReadingState(phase: TextReadingPhase.done, text: text);
      _say(_forSpeech(text));
      _record(trigger, frame, text);
    } catch (error) {
      // Başlamamış `first` future'ının sonradan fırlatacağı zaman aşımı hatası
      // yakalanmamış hata olmasın.
      nextFrame?.ignore();

      final message = _messageFor(error);

      state = TextReadingState(phase: TextReadingPhase.failed, message: message);
      _say(message);
    }
  }

  /// Okunan metni `RecognitionResult` olarak kaydeder; hata okumayı bozmaz.
  void _record(RecognitionTrigger trigger, CameraFrame frame, String text) {
    unawaited(
      ref
          .read(recognitionRepositoryProvider)
          .add(
            RecognitionRecord(
              at: DateTime.now(),
              kind: RecognitionKind.text,
              trigger: trigger,
              mode: ref.read(modePortProvider).state.effective,
              summary: _forSpeech(text),
              payload: {'text': text},
              tofLeftMm: frame.tofLeftMm,
              tofRightMm: frame.tofRightMm,
            ),
          )
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  String _messageFor(Object error) {
    if (error is TimeoutException) return 'Kamera karesi alınamadı.';
    if (error is StateError) return 'Önce asistanı başlatın.';

    return 'Metin okunamadı.';
  }

  String _clean(String raw) => raw.replaceAll(RegExp(r'\s+'), ' ').trim();

  String _forSpeech(String text) {
    if (text.length <= maxSpokenCharacters) return text;

    final cut = text.lastIndexOf(' ', maxSpokenCharacters);
    final end = cut > 0 ? cut : maxSpokenCharacters;

    return '${text.substring(0, end)}. Metnin devamı ekranda.';
  }

  void _say(String text) {
    ref.read(announcementQueueProvider).enqueue(
          Announcement(
            // Her okuma benzersiz anahtar kullanır; cooldown tekrar okumayı engellemesin.
            key: AnnouncementKeyFactory.shared.next('ocr'),
            text: text,
            priority: AnnouncementPriority.critical,
          ),
        );
  }
}

final textReadingControllerProvider =
    NotifierProvider<TextReadingController, TextReadingState>(
  TextReadingController.new,
);
