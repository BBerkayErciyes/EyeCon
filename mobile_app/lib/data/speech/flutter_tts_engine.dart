import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../domain/ports/tts_port.dart';

class TtsConfig {
  final String language;

  /// Android'de 0.5 normal hızdır (eklenti değeri 2 ile çarpar); 0.65 ≈ 1.3×.
  final double speechRate;
  final double volume;
  final double pitch;

  const TtsConfig({
    this.language = 'tr-TR',
    this.speechRate = 0.65,
    this.volume = 1.0,
    this.pitch = 1.0,
  });
}

/// `flutter_tts` ile `TtsPort`. `speak`, konuşma bitince, iptal edilince veya
/// hata olunca tamamlanır (port sözleşmesi).
class FlutterTtsEngine implements TtsPort {
  final FlutterTts _tts;
  final TtsConfig _config;

  /// Kullanıcı ayarı; başlangıçta `TtsConfig` değerleri.
  late double _rate = _config.speechRate;
  late double _volume = _config.volume;

  Future<void>? _configuring;
  Completer<void>? _utterance;
  final StreamController<TtsEvent> _events = StreamController.broadcast();

  @override
  Stream<TtsEvent> get events => _events.stream;

  void _emit(TtsEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// Native end of an utterance (complete, cancel or error).
  void _nativeFinished() {
    _emit(const TtsEvent(TtsEventKind.finished, 1));
    _finishUtterance();
  }

  FlutterTtsEngine({FlutterTts? tts, TtsConfig config = const TtsConfig()})
    : _tts = tts ?? FlutterTts(),
      _config = config;

  /// Başarısız olursa bir sonraki çağrıda yeniden denenir.
  Future<void> initialize() {
    return _configuring ??= _configure().catchError((Object error) {
      _configuring = null;
      throw error;
    });
  }

  @override
  Future<TtsStatus> checkStatus() async {
    try {
      final engines = await _tts.getEngines;

      if (engines is List && engines.isEmpty) return TtsStatus.engineMissing;

      final available = await _tts.isLanguageAvailable(_config.language);

      return _isTrue(available) ? TtsStatus.ready : TtsStatus.languageMissing;
    } catch (_) {
      return TtsStatus.unavailable;
    }
  }

  bool _isTrue(dynamic value) => value == true || value == 1;

  Future<void> _configure() async {
    _tts
      ..setStartHandler(() => _emit(const TtsEvent(TtsEventKind.started)))
      ..setProgressHandler((String text, int start, int end, String word) {
        if (text.isEmpty) return;

        _emit(
          TtsEvent(TtsEventKind.progress, (end / text.length).clamp(0.0, 1.0)),
        );
      })
      ..setCompletionHandler(_nativeFinished)
      ..setCancelHandler(_nativeFinished)
      ..setErrorHandler((Object? _) => _nativeFinished());

    final available = await _tts.isLanguageAvailable(_config.language);

    if (!_isTrue(available)) {
      throw StateError(
        '${_config.language} metin okuma sesi cihazda yüklü değil.',
      );
    }

    await _tts.setLanguage(_config.language);
    await _tts.setSpeechRate(_rate);
    await _tts.setVolume(_volume);
    await _tts.setPitch(_config.pitch);
  }

  @override
  Future<void> speak(String text) async {
    if (kDebugMode) debugPrint('[TTS] $text');
    await initialize();

    // Önceki konuşma bitmediyse onu serbest bırak.
    _finishUtterance();

    final utterance = Completer<void>();
    _utterance = utterance;

    final result = await _tts.speak(text, focus: true);

    // Android başarıda 1 döner; aksi halde bitiş olayı gelmeyebilir.
    if (result != 1) _finishUtterance();

    return utterance.future;
  }

  /// İlk konuşmadan önce çağrılırsa değerler başlangıç yapılandırmasında
  /// uygulanır; sonra çağrılırsa motora hemen iletilir.
  @override
  Future<void> configure({required double rate, required double volume}) async {
    _rate = rate;
    _volume = volume;

    final configuring = _configuring;

    if (configuring == null) return;

    try {
      await configuring;
      await _tts.setSpeechRate(rate);
      await _tts.setVolume(volume);
    } catch (_) {
      // Başlatma başarısızsa değerler bir sonraki denemede kullanılır.
    }
  }

  @override
  Future<void> stop() async {
    await _tts.stop();
    _finishUtterance();
  }

  void _finishUtterance() {
    final utterance = _utterance;
    _utterance = null;

    if (utterance != null && !utterance.isCompleted) utterance.complete();
  }
}
