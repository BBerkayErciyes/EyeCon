import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/recognition/recognition_controller.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/application/speech/announcement_keys.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/announcement.dart';

import '../fakes/fakes.dart';

/// Konuşmayı beklemeden bitirir.
class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

void main() {
  // Saat hiç ilerlemez: tüm mesajlar "aynı milisaniyede" gelir.
  final frozen = DateTime(2026, 5, 1, 12);

  late _InstantTts tts;
  late AnnouncementQueue queue;

  setUp(() {
    tts = _InstantTts();
    queue = AnnouncementQueue(tts: tts, clock: () => frozen);
  });

  tearDown(() => queue.dispose());

  group('AnnouncementKeyFactory', () {
    test('aynı önekle bile her anahtar benzersizdir', () {
      final factory = AnnouncementKeyFactory();
      final keys = [for (var i = 0; i < 1000; i++) factory.next('ocr')];

      expect(keys.toSet(), hasLength(1000));
    });

    test('paylaşılan örnek tek bir sayaç kullanır', () {
      final a = AnnouncementKeyFactory.shared.next('x');
      final b = AnnouncementKeyFactory.shared.next('x');

      expect(a, isNot(b));
    });

    test(
      'kontrol: sabit anahtar aynı anda gelen ikinci mesajı bastırır',
      () async {
        for (final text in ['bir', 'iki']) {
          queue.enqueue(
            Announcement(
              key: 'sabit',
              text: text,
              priority: AnnouncementPriority.critical,
            ),
          );
        }
        await pumpEventQueue();

        expect(tts.spoken, ['bir']);
      },
    );

    test(
      'fabrika anahtarlarıyla aynı milisaniyedeki iki mesaj da kalır',
      () async {
        final factory = AnnouncementKeyFactory();

        for (final text in ['bir', 'iki']) {
          queue.enqueue(
            Announcement(
              key: factory.next('mesaj'),
              text: text,
              priority: AnnouncementPriority.critical,
            ),
          );
        }
        await pumpEventQueue();

        expect(tts.spoken, ['bir', 'iki']);
      },
    );
  });

  group('denetleyiciler donmuş saatle', () {
    test('RecognitionController: art arda iki tanıma da okunur', () async {
      final frames = FakeFrameSource();
      frames.onRequestCapture = () => frames.controller.add(frameAt(1, frozen));
      final detector = FakeDetector()
        ..autoResult = [detectionAt('person', 0.1, 0.4)];
      final controller = RecognitionController(
        frames: frames,
        detector: detector,
        announcements: queue,
        clock: () => frozen,
      );

      await controller.recognise();
      await controller.recognise();
      await pumpEventQueue();

      expect(tts.spoken, ['Görüntüde: insan.', 'Görüntüde: insan.']);
    });

    test('ayar önizlemesi: art arda iki "Örnek konuş" da okunur', () async {
      final container = ProviderContainer(
        overrides: [
          ttsProvider.overrideWithValue(tts),
          announcementQueueProvider.overrideWithValue(queue),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
        ],
      );
      addTearDown(container.dispose);

      final settings = container.read(userSettingsControllerProvider.notifier);

      settings.previewSpeech();
      settings.previewSpeech();
      await pumpEventQueue();

      expect(tts.spoken, hasLength(2));
    });
  });
}
