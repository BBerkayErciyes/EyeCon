import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/recognition/recognition_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';

import '../fakes/fakes.dart';

/// The app-side capture timeouts (kAppCaptureTimeout for recognition,
/// kTextCaptureTimeout for text reading) with a fake clock:
/// no real waiting. Existing tests use short real timeouts; these cover the
/// default value, the "not busy afterwards" rule and the late-frame rule.
void main() {
  group('RecognitionController at the default kAppCaptureTimeout', () {
    late FakeFrameSource frames;
    late FakeDetector detector;
    late FakeTts tts;
    late AnnouncementQueue queue;
    late RecognitionController controller;

    setUp(() {
      frames = FakeFrameSource();
      detector = FakeDetector()..autoResult = [detectionAt('person', 0.1, 0.3)];
      tts = FakeTts();
      queue = AnnouncementQueue(tts: tts);
      controller = RecognitionController(
        frames: frames,
        detector: detector,
        announcements: queue,
        repository: InMemoryRecognitionRepository(),
        mode: FakeModePort()
          ..state = const ModeState(
            power: PowerState.active,
            effective: OperatingMode.saver,
          ),
      );
    });

    tearDown(() => queue.dispose());

    test('no frame: announces at the timeout, not before; then not busy', () {
      fakeAsync((async) {
        frames.onRequestCapture = null;
        controller.recognise();
        async.elapse(kAppCaptureTimeout - const Duration(milliseconds: 100));

        expect(controller.isBusy, isTrue);
        expect(tts.spoken, isEmpty);

        async.elapse(const Duration(milliseconds: 200));
        async.flushMicrotasks();

        expect(tts.spoken, ['Görüntü alınamadı. Tekrar deneyin.']);
        expect(controller.isBusy, isFalse);
      });
    });

    test('a frame 100 ms before the timeout is analysed', () {
      fakeAsync((async) {
        frames.onRequestCapture = null;
        controller.recognise();
        async.elapse(kAppCaptureTimeout - const Duration(milliseconds: 100));
        frames.controller.add(frameAt(1, DateTime(2026)));
        async.flushMicrotasks();

        expect(tts.spoken, ['Solda insan.']);
      });
    });

    test('no frame 100 ms past the timeout: failure announced', () {
      fakeAsync((async) {
        frames.onRequestCapture = null;
        controller.recognise();
        async.elapse(kAppCaptureTimeout + const Duration(milliseconds: 100));
        async.flushMicrotasks();

        expect(tts.spoken, ['Görüntü alınamadı. Tekrar deneyin.']);
      });
    });
    test(
      'late frame after the timeout is ignored (no second announcement)',
      () {
        fakeAsync((async) {
          frames.onRequestCapture = null;
          controller.recognise();
          async.elapse(kAppCaptureTimeout + const Duration(milliseconds: 1));
          async.flushMicrotasks();

          frames.controller.add(frameAt(1, DateTime(2026)));
          async.flushMicrotasks();
          tts.finishCurrent();
          async.flushMicrotasks();

          expect(tts.spoken, ['Görüntü alınamadı. Tekrar deneyin.']);
          expect(
            detector.seenBytes,
            isEmpty,
            reason: 'late frame not analysed',
          );
        });
      },
    );

    test('the next button event works normally after a timeout', () {
      fakeAsync((async) {
        frames.onRequestCapture = null;
        controller.recognise();
        async.elapse(kAppCaptureTimeout + const Duration(milliseconds: 1));
        async.flushMicrotasks();
        tts.finishCurrent();
        async.flushMicrotasks();

        frames.onRequestCapture = () =>
            frames.controller.add(frameAt(2, DateTime(2026)));
        controller.recognise();
        async.flushMicrotasks();

        expect(controller.isBusy, isFalse);
        expect(tts.spoken, hasLength(2));
        expect(tts.spoken.last, 'Solda insan.');
      });
    });
  });

  group('TextReadingController at the default kTextCaptureTimeout', () {
    late FakeFrameSource frames;
    late FakeTextReader reader;
    late FakeTts tts;
    late ProviderContainer container;

    TextReadingController controller() =>
        container.read(textReadingControllerProvider.notifier);

    TextReadingState current() => container.read(textReadingControllerProvider);

    setUp(() {
      TextReadingController.frameTimeout = kTextCaptureTimeout;
      frames = FakeFrameSource();
      reader = FakeTextReader()..result = 'Yazı';
      tts = FakeTts();
      container = ProviderContainer(
        overrides: [
          metricsLogProvider.overrideWithValue((_) {}),
          barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
          eventLogRepositoryProvider.overrideWithValue(
            InMemoryEventLogRepository(),
          ),
          recognitionRepositoryProvider.overrideWithValue(
            InMemoryRecognitionRepository(),
          ),
          frameSourceProvider.overrideWithValue(frames),
          textReaderProvider.overrideWithValue(reader),
          ttsProvider.overrideWithValue(tts),
        ],
      );
    });

    tearDown(() {
      TextReadingController.frameTimeout = kTextCaptureTimeout;
      container.dispose();
    });

    test(
      'no frame: failed at kTextCaptureTimeout with the existing message; not busy',
      () {
        fakeAsync((async) {
          frames.onRequestCapture = null;
          controller().readText();
          async.elapse(kTextCaptureTimeout - const Duration(milliseconds: 100));

          expect(current().isBusy, isTrue);

          async.elapse(const Duration(milliseconds: 200));
          async.flushMicrotasks();

          expect(current().phase, TextReadingPhase.failed);
          expect(current().message, 'Görüntü alınamadı. Tekrar deneyin.');
          expect(current().isBusy, isFalse);
          expect(tts.spoken, ['Görüntü alınamadı. Tekrar deneyin.']);
        });
      },
    );

    test('late frame after the timeout is ignored', () {
      fakeAsync((async) {
        frames.onRequestCapture = null;
        controller().readText();
        async.elapse(kTextCaptureTimeout + const Duration(milliseconds: 1));
        async.flushMicrotasks();

        frames.controller.add(frameAt(1, DateTime(2026)));
        async.flushMicrotasks();

        expect(reader.calls, 0, reason: 'late frame not read');
        expect(tts.spoken, ['Görüntü alınamadı. Tekrar deneyin.']);
        expect(current().phase, TextReadingPhase.failed);
      });
    });

    test('the next reading works after a timeout', () {
      fakeAsync((async) {
        frames.onRequestCapture = null;
        controller().readText();
        async.elapse(kTextCaptureTimeout + const Duration(milliseconds: 1));
        async.flushMicrotasks();
        tts.finishCurrent();
        async.flushMicrotasks();

        frames.onRequestCapture = () =>
            frames.controller.add(frameAt(2, DateTime(2026)));
        controller().readText();
        async.flushMicrotasks();

        expect(current().isBusy, isFalse);
        expect(current().phase, TextReadingPhase.done);
        expect(current().text, 'Yazı');
        expect(reader.calls, 1);
      });
    });
  });
}
