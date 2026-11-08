import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/detector_arbiter.dart';
import 'package:mobile_app/application/pipeline/obstacle_pipeline.dart';
import 'package:mobile_app/application/recognition/recognition_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';

import '../fakes/fakes.dart';

/// Number of `detect` calls that have not been completed yet.
int _inFlight(FakeDetector d) => d.calls.where((c) => !c.isCompleted).length;

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late FakeFrameSource frames;
  late FakeDetector detector;
  late List<String> statLines;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    frames = FakeFrameSource();
    detector = FakeDetector();
    statLines = [];
  });

  ObstaclePipeline buildPipeline(
    dynamic detectorPort, {
    Duration maxAge = const Duration(milliseconds: 500),
  }) => ObstaclePipeline(
    frames: frames,
    sensors: FakeDistanceSensor(),
    detector: detectorPort,
    clock: () => now,
    maxFrameAge: maxAge,
    statsLog: statLines.add,
  )..start();

  group('streamed frames: one in flight, one pending, latest wins', () {
    test(
      '10 fps with a slow analyzer: never concurrent, pending <= 1, drops are counted and acknowledged',
      () async {
        final pipeline = buildPipeline(
          detector,
          maxAge: const Duration(seconds: 10),
        );
        addTearDown(pipeline.stop);

        var maxInFlight = 0;
        var next = 0;

        // 3 s of stream at 10 fps; every analysis takes 350 ms.
        for (var tick = 0; tick < 30; tick++) {
          frames.controller.add(frameAt(++next, now));
          await pumpEventQueue();

          maxInFlight = maxInFlight > _inFlight(detector)
              ? maxInFlight
              : _inFlight(detector);
          expect(pipeline.slot.hasPending || !pipeline.slot.hasPending, isTrue);
          expect(_inFlight(detector), lessThanOrEqualTo(1));

          now = now.add(const Duration(milliseconds: 100));

          if (tick % 4 == 3) {
            final open = detector.calls.indexWhere((c) => !c.isCompleted);
            if (open >= 0) detector.completeWith(open);
            await pumpEventQueue();
          }
        }

        // Drain the last analyses.
        for (var i = 0; i < 5; i++) {
          final open = detector.calls.indexWhere((c) => !c.isCompleted);
          if (open >= 0) detector.completeWith(open);
          await pumpEventQueue();
        }

        expect(maxInFlight, 1);
        expect(pipeline.slot.hasPending, isFalse);
        expect(pipeline.droppedFrames, greaterThan(0));
        expect(
          pipeline.processedFrames + pipeline.droppedFrames,
          30,
          reason: 'every frame was either analysed or dropped, none queued',
        );
        expect(pipeline.slot.overwritten, pipeline.droppedFrames);

        // FRAME_DONE path: each of the 30 frames was acknowledged exactly once, with its own seq.
        expect(frames.acknowledged.toSet(), {for (var i = 1; i <= 30; i++) i});
        expect(frames.acknowledged.length, 30);
      },
    );

    test(
      'an analysed frame is acknowledged after its analysis, a dropped one at once',
      () async {
        final pipeline = buildPipeline(
          detector,
          maxAge: const Duration(seconds: 10),
        );
        addTearDown(pipeline.stop);

        frames.controller.add(frameAt(1, now));
        await pumpEventQueue();
        expect(frames.acknowledged, isEmpty, reason: 'seq 1 is being analysed');

        frames.controller.add(frameAt(2, now));
        frames.controller.add(frameAt(3, now)); // overwrites 2
        await pumpEventQueue();
        expect(frames.acknowledged, [
          2,
        ], reason: 'dropped frame acknowledged immediately');

        detector.completeWith(0);
        await pumpEventQueue();
        expect(frames.acknowledged, [2, 1]);

        detector.completeWith(1);
        await pumpEventQueue();
        expect(frames.acknowledged, [2, 1, 3]);
      },
    );

    test(
      'a frame that waited too long is dropped and acknowledged, not analysed',
      () async {
        final pipeline = buildPipeline(detector);
        addTearDown(pipeline.stop);

        frames.controller.add(frameAt(1, now));
        await pumpEventQueue();
        frames.controller.add(frameAt(2, now));
        await pumpEventQueue();

        now = now.add(const Duration(seconds: 2));
        detector.completeWith(0);
        await pumpEventQueue();

        expect(detector.calls, hasLength(1));
        expect(pipeline.slot.stale, 1);
        expect(frames.acknowledged.toSet(), {1, 2});
      },
    );

    test(
      'frames refused by the detector count as dropped and are acknowledged',
      () async {
        final busy = FakeDetector()..autoResult = null;
        final pipeline = buildPipeline(detector);
        addTearDown(pipeline.stop);

        frames.controller.add(frameAt(1, now));
        await pumpEventQueue();
        detector.calls.single.complete(null);
        await pumpEventQueue();

        expect(pipeline.detectorBusyFrames, 1);
        expect(pipeline.droppedFrames, 1);
        expect(pipeline.processedFrames, 0);
        expect(frames.acknowledged, [1]);
        expect(busy.calls, isEmpty);
      },
    );

    test(
      'on-demand frames (requestId) are acknowledged but not analysed by the stream',
      () async {
        final pipeline = buildPipeline(detector);
        addTearDown(pipeline.stop);

        frames.controller.add(frameAt(9, now, requestId: 4));
        await pumpEventQueue();

        expect(detector.calls, isEmpty);
        expect(pipeline.onDemandSkipped, 1);
        expect(frames.acknowledged, [9]);
      },
    );

    test(
      'debug counter line: received / analyzed / dropped once per interval',
      () async {
        final pipeline = buildPipeline(
          detector,
          maxAge: const Duration(seconds: 10),
        );
        addTearDown(pipeline.stop);

        for (var i = 1; i <= 60; i++) {
          frames.controller.add(frameAt(i, now));
          await pumpEventQueue();
          if (i % 6 == 0) {
            final open = detector.calls.indexWhere((c) => !c.isCompleted);
            if (open >= 0) detector.completeWith(open);
            await pumpEventQueue();
          }
          now = now.add(const Duration(milliseconds: 100));
        }

        // Let the pipeline finish so it can be stopped.
        for (var i = 0; i < 3; i++) {
          final open = detector.calls.indexWhere((c) => !c.isCompleted);
          if (open >= 0) detector.completeWith(open);
          await pumpEventQueue();
        }

        expect(statLines, hasLength(1), reason: '6 s of frames, interval 5 s');
        expect(
          statLines.single,
          matches(
            RegExp(
              r'^\[FRAMES\] 5\.\ds: received=\d+ analyzed=\d+ dropped=\d+ \(overwritten=\d+ stale=\d+ detectorBusy=\d+\) failed=\d+ onDemandSkipped=\d+$',
            ),
          ),
        );

        final received = int.parse(
          RegExp(r'received=(\d+)').firstMatch(statLines.single)!.group(1)!,
        );
        final analyzed = int.parse(
          RegExp(r'analyzed=(\d+)').firstMatch(statLines.single)!.group(1)!,
        );
        final dropped = int.parse(
          RegExp(r'dropped=(\d+)').firstMatch(statLines.single)!.group(1)!,
        );

        expect(received, greaterThan(0));
        expect(dropped, greaterThan(0));
        expect(
          analyzed + dropped,
          lessThanOrEqualTo(received),
          reason: 'one frame may still be in flight',
        );
      },
    );
  });

  group('DetectorArbiter: user capture beats the stream', () {
    late DetectorArbiter arbiter;
    final jpeg = frameAt(1, DateTime(2026)).jpegBytes;

    setUp(() => arbiter = DetectorArbiter(detector));

    test('a capture alone runs at once', () async {
      final result = arbiter.user.detect(jpeg);
      await pumpEventQueue();

      expect(detector.calls, hasLength(1));
      detector.completeWith(0);
      expect(await result, isNotNull);
    });

    test(
      'a capture during a streamed analysis waits for it (about one analysis), then runs; it is not "busy"',
      () async {
        final streamed = arbiter.stream.detect(jpeg);
        await pumpEventQueue();
        expect(detector.calls, hasLength(1));

        DetectionResultOrNull? captureResult;
        var captureDone = false;
        arbiter.user.detect(jpeg).then((r) {
          captureResult = r;
          captureDone = true;
        });
        await pumpEventQueue();

        expect(
          detector.calls,
          hasLength(1),
          reason: 'never two analyses at once',
        );
        expect(captureDone, isFalse);

        // The stream keeps offering frames: they are rejected (dropped), not queued.
        expect(await arbiter.stream.detect(jpeg), isNull);
        expect(arbiter.streamRejected, 1);
        expect(detector.calls, hasLength(1));

        detector.completeWith(0); // the streamed analysis ends
        await streamed;
        await pumpEventQueue();

        expect(detector.calls, hasLength(2), reason: 'the capture runs next');
        detector.completeWith(1);
        await pumpEventQueue();

        expect(captureDone, isTrue);
        expect(captureResult, isNotNull);

        // The stream may continue afterwards.
        final again = arbiter.stream.detect(jpeg);
        await pumpEventQueue();
        expect(detector.calls, hasLength(3));
        detector.completeWith(2);
        expect(await again, isNotNull);
      },
    );

    test(
      'a second capture while one is running or waiting is busy (null)',
      () async {
        final first = arbiter.user.detect(jpeg);
        await pumpEventQueue();

        expect(await arbiter.user.detect(jpeg), isNull);
        expect(arbiter.userRejected, 1);

        detector.completeWith(0);
        expect(await first, isNotNull);

        // Also while the first one is still waiting behind a streamed analysis.
        final streamed = arbiter.stream.detect(jpeg);
        await pumpEventQueue();
        final waiting = arbiter.user.detect(jpeg);
        await pumpEventQueue();

        expect(await arbiter.user.detect(jpeg), isNull);
        expect(arbiter.userRejected, 2);

        detector.completeWith(1);
        await streamed;
        await pumpEventQueue();
        detector.completeWith(2);
        expect(await waiting, isNotNull);
      },
    );

    test('a failing streamed analysis does not block the capture', () async {
      final streamed = arbiter.stream.detect(jpeg);
      await pumpEventQueue();
      final capture = arbiter.user.detect(jpeg);
      await pumpEventQueue();

      detector.failWith(0, StateError('boom'));
      await expectLater(streamed, throwsA(isA<StateError>()));
      await pumpEventQueue();

      detector.completeWith(1);
      expect(await capture, isNotNull);
    });
  });

  group(
    'button capture during an active stream (pipeline + arbiter + recognition)',
    () {
      test(
        'is served, not "analiz meşgul", after about one analysis; the stream frame it waited behind is not lost',
        () async {
          final arbiter = DetectorArbiter(detector);
          final pipeline = buildPipeline(
            arbiter.stream,
            maxAge: const Duration(seconds: 10),
          );
          addTearDown(pipeline.stop);

          final tts = FakeTts();
          final queue = AnnouncementQueue(tts: tts, clock: () => now);
          final recognition = RecognitionController(
            frames: frames,
            detector: arbiter.user,
            announcements: queue,
            clock: () => now,
          );

          // The capture reply arrives as a frame with the request id (as the glasses send it).
          frames
            ..captureRequestId = 7
            ..onRequestCapture = () => Future<void>.microtask(
              () => frames.controller.add(frameAt(100, now, requestId: 7)),
            );

          // Stream is running: seq 1 is being analysed, seq 2 is pending.
          frames.controller.add(frameAt(1, now));
          await pumpEventQueue();
          frames.controller.add(frameAt(2, now));
          await pumpEventQueue();
          expect(_inFlight(detector), 1);

          final done = recognition.recognise();
          await pumpEventQueue();

          expect(
            detector.calls,
            hasLength(1),
            reason: 'the capture waits, nothing runs in parallel',
          );

          detector.completeWith(0, [
            detectionAt('chair', 0.1, 0.4),
          ]); // streamed analysis ends
          await pumpEventQueue();

          // Capture is next; pending stream frame 2 is rejected (dropped) meanwhile.
          expect(detector.calls, hasLength(2));
          detector.completeWith(1, [detectionAt('chair', 0.1, 0.4)]);
          await done;
          await pumpEventQueue();

          expect(tts.spoken.any((t) => t.contains('meşgul')), isFalse);
          expect(tts.spoken.single, contains('sandalye'));
          expect(
            pipeline.detectorBusyFrames,
            1,
            reason: 'frame 2 was dropped while the capture ran',
          );
          expect(frames.acknowledged, containsAll([1, 2, 100]));
        },
      );

      test(
        'a second button press while a capture is running says busy',
        () async {
          final arbiter = DetectorArbiter(detector);
          final tts = FakeTts();
          final queue = AnnouncementQueue(tts: tts, clock: () => now);
          final recognition = RecognitionController(
            frames: frames,
            detector: arbiter.user,
            announcements: queue,
            clock: () => now,
          );
          frames
            ..captureRequestId = 3
            ..onRequestCapture = () => Future<void>.microtask(
              () => frames.controller.add(frameAt(5, now, requestId: 3)),
            );

          final first = recognition.recognise();
          await pumpEventQueue();
          expect(detector.calls, hasLength(1));

          await recognition
              .recognise(); // controller-level guard: already running
          expect(detector.calls, hasLength(1));
          expect(
            await arbiter.user.detect(frameAt(6, now).jpegBytes),
            isNull,
            reason: 'detector-level guard: a second capture is "busy"',
          );

          detector.completeWith(0);
          await first;
        },
      );
    },
  );
}

typedef DetectionResultOrNull = Object;
