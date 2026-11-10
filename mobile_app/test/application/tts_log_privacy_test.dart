import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';

import '../fakes/fakes.dart';

final RegExp _longDigits = RegExp(r'\d{6,}');

void main() {
  group('[TTS] line', () {
    test('system sentences are logged as they are', () async {
      final lines = <String>[];
      final tts = FakeTts();
      final queue = AnnouncementQueue(tts: tts, log: lines.add);

      queue.enqueue(
        const Announcement(key: 'left:chair', text: 'Solda sandalye, 2 metre.'),
      );
      await pumpEventQueue();
      tts.finishCurrent();
      await pumpEventQueue();

      expect(lines, ['[TTS] Solda sandalye, 2 metre.']);
    });

    test('user-captured content: only kind and length', () async {
      final lines = <String>[];
      final tts = FakeTts();
      final queue = AnnouncementQueue(tts: tts, log: lines.add);

      queue.enqueue(
        const Announcement(
          key: 'ocr:1',
          text: 'Barkod: 8 6 9 0 0 0 0 0 1 1 0 1 1',
          source: 'barkod',
        ),
      );
      await pumpEventQueue();
      tts.finishCurrent();
      await pumpEventQueue();

      expect(lines, ['[TTS] kaynak=barkod uzunluk=33']);
      expect(lines.join(), isNot(matches(_longDigits)));
    });
  });

  group('whole reading: no captured content in any log line', () {
    late FakeTts tts;
    late ProviderContainer container;
    final logged = <String>[];

    Future<void> run({
      required String ocr,
      List<BarcodeResult> barcode = const [],
    }) async {
      final settings = InMemorySettingsRepository();

      await settings.save(
        const UserSettings(
          allergenProfile: ['en:milk'],
          productLookupEnabled: false,
        ),
      );

      final frames = FakeFrameSource();

      frames.onRequestCapture = () =>
          frames.controller.add(frameAt(1, DateTime.now()));

      final reader = FakeTextReader()..result = ocr;

      tts = FakeTts();

      final queue = AnnouncementQueue(tts: tts, log: logged.add);

      container = ProviderContainer(
        overrides: [
          metricsLogProvider.overrideWithValue(logged.add),
          barcodeReaderProvider.overrideWithValue(
            FakeBarcodeReader()..result = barcode,
          ),
          recognitionRepositoryProvider.overrideWithValue(
            InMemoryRecognitionRepository(),
          ),
          eventLogRepositoryProvider.overrideWithValue(
            InMemoryEventLogRepository(),
          ),
          settingsRepositoryProvider.overrideWithValue(settings),
          frameSourceProvider.overrideWithValue(frames),
          textReaderProvider.overrideWithValue(reader),
          ttsProvider.overrideWithValue(tts),
          announcementQueueProvider.overrideWithValue(queue),
          productLookupConfiguredProvider.overrideWithValue(true),
        ],
      );
      container.read(userSettingsControllerProvider);
      await pumpEventQueue();
      await container.read(textReadingControllerProvider.notifier).readText();
      for (var i = 0; i < 8; i++) {
        await pumpEventQueue();
        tts.finishCurrent();
      }
    }

    setUp(logged.clear);
    tearDown(() => container.dispose());

    test('OCR text', () async {
      await run(ocr: 'İçindekiler: süt tozu, fındık 1234567890123');

      final all = logged.join('\n');

      expect(logged, isNotEmpty);
      expect(all, isNot(contains('süt tozu')));
      expect(all, isNot(contains('fındık')));
      expect(all, isNot(matches(_longDigits)));
    });

    test('barcode', () async {
      await run(
        ocr: '',
        barcode: const [BarcodeResult(value: '8690000000011', format: 'ean13')],
      );

      expect(logged.join('\n'), isNot(matches(_longDigits)));
    });
  });
}
