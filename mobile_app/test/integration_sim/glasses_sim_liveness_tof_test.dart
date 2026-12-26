// Integration tests, part 2: the REAL WebSocket adapter against the protocol v2 glasses
// simulator (tools/mock_esp32) for
//   9.  a half-open socket (real Wi-Fi loss: silence, no close frame) and the app's liveness rule,
//   10. ToF approach profiles -> Saver burst -> ObstaclePipeline -> HAPTIC back to the simulator,
//   11. a button press / capture request in the middle of an approach.
//
// Loopback only, random port, real (short) timers: the liveness limit is shortened through
// the link's own `livenessTimeout` parameter, the Saver cooldown through the scenario.
// The 12 s default and dart:io's own 5 s ping are NOT exercised here (hardware / real time).
// ignore_for_file: avoid_relative_lib_imports
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/buttons/button_action_controller.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/pipeline/detector_arbiter.dart';
import 'package:mobile_app/application/pipeline/obstacle_pipeline.dart';
import 'package:mobile_app/application/pipeline/obstacle_reporter.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/device/ws_device_ports.dart';
import 'package:mobile_app/data/device/ws_mode_port.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/object_detector_port.dart';

import '../fakes/fakes.dart';
import 'glasses_sim_integration_test.dart' show Rig, waitUntil;

/// TTS that finishes at once (the queue then never waits on the speech engine).
class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

/// Detector that takes a little time and records how many inferences ran at once.
class _SlowDetector implements ObjectDetectorPort {
  final Duration delay;
  int running = 0;
  int maxConcurrent = 0;
  int calls = 0;

  _SlowDetector(this.delay);

  @override
  String get name => 'slow';

  @override
  bool get isBusy => running > 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async {
    calls++;
    running++;
    if (running > maxConcurrent) maxConcurrent = running;

    await Future<void>.delayed(delay);
    running--;

    return const DetectionResult(
      detections: [],
      timings: StageTimings(inference: Duration(milliseconds: 1)),
    );
  }

  @override
  Future<void> dispose() async {}
}

/// Wire value of a HAPTIC `side` / `pattern` (docs/device_protocol_v2.md "enums unchanged").
int _side(HapticSide side) => side.index;
int _pattern(HapticPattern pattern) => pattern.index;

void main() {
  late Rig rig;

  Future<void> begin(
    Map<String, Object?> scenario, {
    Duration livenessTimeout = const Duration(seconds: 3),
  }) async {
    rig = await Rig.start(scenario, livenessTimeout: livenessTimeout);
  }

  Future<void> connected({int handshakes = 1}) => waitUntil(
    () =>
        rig.link.connectionState == DeviceConnectionState.connected &&
        rig.count('handshake_ok') >= handshakes,
    what: 'connected on both sides ($handshakes)',
  );

  tearDown(() => rig.stop());

  group('9. half-open socket (real Wi-Fi loss) and the liveness rule', () {
    // The app's rule (WebSocketClientLink): no message at all for `livenessTimeout` after the
    // handshake = connection lost (12 s in production, 1 s here), on top of dart:io's own
    // 5 s WebSocket ping. A close frame is NOT needed.

    test(
      'silence just below the limit: the link is kept and traffic resumes',
      () async {
        await begin({
          'tofIntervalMs': 20,
        }, livenessTimeout: const Duration(milliseconds: 1000));
        await connected();

        final states = <DeviceConnectionState>[];
        final readings = <Object>[];

        rig.link.connectionStates.listen(states.add);
        rig.link.readings.listen(readings.add);
        await waitUntil(() => readings.length >= 3, what: 'TOF flowing');

        rig.server.goSilent();
        await Future<void>.delayed(const Duration(milliseconds: 600));

        expect(rig.link.connectionState, DeviceConnectionState.connected);
        expect(states, isEmpty);

        final before = readings.length;

        rig.server.resume();
        await waitUntil(
          () => readings.length >= before + 3,
          what: 'TOF after silence',
        );

        // Past the original deadline (1000 ms after the last pre-silence message): the
        // liveness timer was re-armed by the new traffic, not left running.
        await Future<void>.delayed(const Duration(milliseconds: 800));

        expect(states, isEmpty, reason: 'never left connected');
        expect(
          rig.server.acceptedConnections,
          1,
          reason: 'no reconnect happened',
        );
        expect(rig.count('handshake_ok'), 1);
      },
    );

    test(
      'silence above the limit: lost, user told, reconnect held, back to normal',
      () async {
        await begin({
          'tofIntervalMs': 20,
        }, livenessTimeout: const Duration(milliseconds: 1000));
        await connected();

        final tts = _InstantTts();
        final container = ProviderContainer(
          overrides: [
            appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
            ttsProvider.overrideWithValue(tts),
            hapticProvider.overrideWithValue(FakeHaptic()),
            frameSourceProvider.overrideWithValue(FakeFrameSource()),
            distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
            objectDetectorProvider.overrideWithValue(
              FakeDetector()..autoResult = [],
            ),
            deviceConnectionProvider.overrideWithValue(
              WsDeviceConnection(rig.link),
            ),
            signalSourceProvider.overrideWithValue(FakeSignalSource()),
            metricsLogProvider.overrideWithValue((_) {}),
          ],
        );
        addTearDown(container.dispose);

        await container.read(assistantControllerProvider.notifier).start();
        await pumpEventQueue();

        expect(
          container.read(assistantControllerProvider).connection,
          DeviceConnectionState.connected,
        );

        final readings = <Object>[];

        rig.link.readings.listen(readings.add);
        await waitUntil(() => readings.length >= 3, what: 'TOF flowing');

        final clock = Stopwatch()..start();

        rig.server.goSilent();
        await waitUntil(
          () => rig.link.connectionState != DeviceConnectionState.connected,
          timeout: const Duration(seconds: 3),
          what: 'link declared lost',
        );
        final lostAfter = clock.elapsed;

        expect(
          lostAfter.inMilliseconds,
          inInclusiveRange(900, 1800),
          reason: 'about the 1000 ms limit, not earlier',
        );

        await pumpEventQueue();

        expect(
          container.read(assistantControllerProvider).connection,
          DeviceConnectionState.listening,
        );
        expect(
          tts.spoken,
          contains(
            'Gözlük bağlantısı koptu. Engel titreşimi gözlükte çalışmaya devam ediyor.',
          ),
        );

        // Still silent: the reconnect attempt is neither accepted nor refused.
        await waitUntil(
          () => rig.count('half_open_held') >= 1,
          what: 'held attempt',
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));

        expect(rig.server.acceptedConnections, 1);
        expect(
          rig.link.connectionState,
          isNot(DeviceConnectionState.connected),
        );

        rig.server.resume();
        await connected(handshakes: 2);

        final after = readings.length;

        await waitUntil(
          () => readings.length >= after + 3,
          what: 'TOF after the reconnect',
        );
        await pumpEventQueue();

        expect(rig.server.acceptedConnections, 2);
        expect(
          container.read(assistantControllerProvider).connection,
          DeviceConnectionState.connected,
        );
        expect(
          tts.spoken,
          containsAllInOrder([
            'Gözlük bağlantısı koptu. Engel titreşimi gözlükte çalışmaya devam ediyor.',
            'Gözlük yeniden bağlandı.',
          ]),
        );
        expect(
          tts.spoken.where(
            (t) =>
                t ==
                'Gözlük bağlantısı koptu. Engel titreşimi gözlükte çalışmaya devam ediyor.',
          ),
          hasLength(1),
        );
      },
    );
  });

  // --- 10 / 11: the app side of a ToF approach ---

  late _InstantTts tts;
  late WsFrameSource frames;
  late ObstaclePipeline pipeline;
  late ObstacleReporter reporter;
  late AnnouncementQueue queue;
  late DetectorArbiter arbiter;
  late _SlowDetector detector;

  /// The real adapters wired the way the device build wires them.
  Future<void> startApp() async {
    tts = _InstantTts();
    queue = AnnouncementQueue(tts: tts);
    detector = _SlowDetector(const Duration(milliseconds: 40));
    arbiter = DetectorArbiter(detector);
    frames = WsFrameSource(rig.link, ackEnabled: () => true);
    pipeline = ObstaclePipeline(
      frames: frames,
      sensors: WsDistanceSensor(rig.link),
      detector: arbiter.stream,
    )..start();
    reporter = ObstacleReporter(
      reports: pipeline.reports,
      haptic: WsHapticDriver(rig.link),
      announcements: queue,
    )..start();
  }

  Future<void> stopApp() async {
    await reporter.stop();
    await pipeline.stop();
    await queue.dispose();
  }

  Map<String, Object?> approachScenario(
    Map<String, Object?> profile, {
    Map<String, Object?> extra = const {},
  }) => {
    'tofIntervalMs': 20,
    'saverTrigger': true,
    'saverCooldownMs': 400,
    'burstFrames': 3,
    'burstIntervalMs': 20,
    'burstDurationMs': 800,
    'burstAckTimeoutMs': 1500,
    'tofProfiles': {'approach': profile},
    ...extra,
  };

  /// Every `burst_frame` waits for the previous frame's FRAME_DONE (or its timeout).
  void expectOneFrameInFlight(List<String> events) {
    final inFlight = <String>{};

    for (final event in events) {
      if (event.startsWith('burst_frame:')) {
        expect(
          inFlight,
          isEmpty,
          reason:
              'a second frame went out before the first was released ($event)',
        );
        inFlight.add(event.substring('burst_frame:'.length));
      } else if (event.startsWith('frame_done:')) {
        inFlight.remove(event.substring('frame_done:'.length));
      } else if (event.startsWith('burst_ack_timeout:') ||
          event.startsWith('burst_end') ||
          event.startsWith('burst_aborted')) {
        inFlight.clear();
      }
    }
  }

  group('10. ToF approach -> burst -> ObstaclePipeline -> HAPTIC', () {
    test(
      'left approach: one burst, one frame in flight, hysteresis 2.0 -> 2.5 m, HAPTIC on the left only',
      () async {
        await begin(
          approachScenario(
            {
              'left': [
                [0, 3000],
                [300, 1900], // crosses 2.0 m: burst 1
                [600, 900], // warning
                [800, 400], // danger
                [1000, 400],
                [1200, 2200], // retreat, NOT beyond 2.5 m
                [1400, 1800], // below 2.0 m again: no burst (not re-armed)
                [1600, 2800], // beyond 2.5 m: re-armed
                [1800, 1500], // burst 2
                [2600, 1500],
              ],
              'right': [
                [0, 3000],
              ],
            },
            extra: {
              'script': [
                {'atMs': 100, 'cmd': 'profile approach'},
              ],
            },
          ),
        );
        await startApp();
        addTearDown(stopApp);
        await connected();

        await waitUntil(
          () =>
              rig.server.bursts.length >= 2 &&
              rig.server.bursts.last.endMs != null,
          timeout: const Duration(seconds: 6),
          what: 'two bursts',
        );
        // The profile runs ~2.7 s after the handshake; let it finish before counting.
        await Future<void>.delayed(const Duration(milliseconds: 1000));

        final bursts = rig.server.bursts;

        expect(
          bursts,
          hasLength(2),
          reason: 'the bounce at 1.8 m without passing 2.5 m triggers nothing',
        );
        expect(
          bursts[1].startMs - bursts[0].startMs,
          greaterThan(1200),
          reason:
              'burst 2 comes from the approach after the 2.8 m re-arm (~1.5 s later), '
              'not from the retreat or the bounce',
        );
        expect(bursts.every((b) => b.sides == 2), isTrue, reason: 'left only');
        expect(bursts.map((b) => b.frames), [3, 3]);
        expect(
          rig.count('burst_ack_timeout'),
          0,
          reason: 'the app released every frame',
        );
        expect(rig.count('burst_frame'), 6);
        expect(rig.count('frame_done'), 6);
        expectOneFrameInFlight(rig.events);

        // HAPTIC that reached the simulator: left only, warning then danger, right/both never.
        final haptics = rig.server.haptics;

        expect(haptics, isNotEmpty);
        expect(
          haptics.every((h) => h.side == _side(HapticSide.left)),
          isTrue,
          reason: 'right and ahead stay silent',
        );
        expect(
          haptics.map((h) => (h.pattern, h.intensity, h.durationMs)),
          containsAll([
            (_pattern(HapticPattern.doublePulse), 140, 400),
            (_pattern(HapticPattern.rapid), 255, 600),
          ]),
        );
        expect(
          haptics.indexWhere(
            (h) => h.pattern == _pattern(HapticPattern.doublePulse),
          ),
          lessThan(
            haptics.indexWhere(
              (h) => h.pattern == _pattern(HapticPattern.rapid),
            ),
          ),
          reason: 'warning (0.9 m) comes before danger (0.4 m)',
        );
        expect(
          pipeline.processedFrames + pipeline.detectorBusyFrames,
          greaterThanOrEqualTo(1),
        );
      },
    );

    test(
      'right alone, then both sides together: own cooldown per side, HAPTIC right then both',
      () async {
        await begin(
          approachScenario(
            {
              'left': [
                [0, 3000],
                [1500, 3000],
                [1700, 400],
                [2600, 400],
              ],
              'right': [
                [0, 3000],
                [200, 1500], // burst 1: right
                [600, 400],
                [2600, 400],
              ],
            },
            extra: {
              'script': [
                {'atMs': 100, 'cmd': 'profile approach'},
              ],
            },
          ),
        );
        await startApp();
        addTearDown(stopApp);
        await connected();

        await waitUntil(
          () =>
              rig.server.bursts.length >= 2 &&
              rig.server.bursts.last.endMs != null,
          timeout: const Duration(seconds: 6),
          what: 'two bursts',
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));

        // Right triggered first (flag bit2); left, with its own arming, triggers later (bit1)
        // although the right side is still close (not re-armed, nothing to repeat).
        expect(rig.server.bursts.map((b) => b.sides), [4, 2]);
        expect(rig.server.bursts, hasLength(2));
        expectOneFrameInFlight(rig.events);

        final haptics = rig.server.haptics;
        final firstRightDanger = haptics.indexWhere(
          (h) =>
              h.side == _side(HapticSide.right) &&
              h.pattern == _pattern(HapticPattern.rapid),
        );
        final firstBoth = haptics.indexWhere(
          (h) => h.side == _side(HapticSide.both),
        );

        expect(
          haptics.first.side,
          _side(HapticSide.right),
          reason: 'the first obstacle is on the right',
        );
        expect(firstRightDanger, isNonNegative);
        expect(
          firstBoth,
          greaterThan(firstRightDanger),
          reason: 'both sides at 0.4 m: one command for both',
        );
        expect(haptics[firstBoth].pattern, _pattern(HapticPattern.rapid));
        expect(haptics[firstBoth].intensity, 255);
        expect(
          haptics
              .take(firstRightDanger)
              .any((h) => h.side == _side(HapticSide.left)),
          isFalse,
          reason: 'nothing on the left while only the right side is close',
        );
      },
    );

    test(
      'the same side re-triggers only after its cooldown (counted from the burst end)',
      () async {
        await begin(
          approachScenario(
            {
              'left': [
                [0, 3000],
                [150, 1500], // burst 1
                [500, 2800], // re-armed
                [650, 1500], // below 2.0 m again while still cooling down
                [3000, 1500],
              ],
            },
            extra: {
              'saverCooldownMs': 700,
              'script': [
                {'atMs': 100, 'cmd': 'profile approach'},
              ],
            },
          ),
        );
        await startApp();
        addTearDown(stopApp);
        await connected();

        await waitUntil(
          () =>
              rig.server.bursts.length >= 2 &&
              rig.server.bursts.last.endMs != null,
          timeout: const Duration(seconds: 6),
          what: 'two bursts',
        );

        final bursts = rig.server.bursts;

        expect(bursts[1].startMs - bursts[0].endMs!, greaterThanOrEqualTo(700));
        expect(rig.server.bursts, hasLength(2));
      },
    );
  });

  group('11. button press / capture request in the middle of an approach', () {
    // The documented rule: none (the protocol is silent on a button press during a burst;
    // DetectorArbiter says so in its own header). What is verified is the app's own rule
    // (DetectorArbiter): the user capture runs next, at most one inference at a time, streamed
    // frames are dropped (and still acknowledged), never queued.

    test(
      'BUTTON_EVENT -> capture -> user result; the burst and the obstacle HAPTIC carry on',
      () async {
        await begin(
          approachScenario(
            {
              'left': [
                [0, 3000],
                [300, 1900],
                [600, 900],
                [800, 400],
                [2000, 400],
              ],
            },
            extra: {
              'burstFrames': 4,
              'frameDoneDelayMs':
                  80, // camera time between frames: the burst is still running
              'script': [
                {'atMs': 100, 'cmd': 'profile approach'},
              ],
            },
          ),
        );
        await startApp();
        addTearDown(stopApp);

        final recognised = <(int?, bool)>[];
        final modePort = WsModePort(rig.link)..start();
        final buttons = ButtonActionController(
          buttons: WsDeviceEvents(rig.link).buttons,
          mode: modePort,
          onRecognise: () async {
            final frame = await captureFrame(
              frames,
              CaptureResolution.vga,
              timeout: const Duration(seconds: 2),
            );
            final result = await arbiter.user.detect(frame.jpegBytes);

            // The pipeline acknowledges the requested frame itself (see its _onFrame).
            recognised.add((frame.requestId, result != null));
          },
          onReadText: () async {},
          announcements: queue,
        )..start();

        addTearDown(() async {
          await buttons.stop();
          await modePort.stop();
        });

        await connected();
        await waitUntil(
          () => rig.count('burst_start') >= 1,
          what: 'burst running',
        );

        expect(rig.server.runCommand('b single'), 'sent BUTTON_EVENT');

        await waitUntil(
          () => recognised.isNotEmpty,
          what: 'recognition result',
        );
        await waitUntil(
          () =>
              rig.server.bursts.isNotEmpty &&
              rig.server.bursts.first.endMs != null,
          what: 'burst end',
        );
        await Future<void>.delayed(const Duration(milliseconds: 500));

        expect(
          recognised.single.$1,
          isNotNull,
          reason: 'the frame answered our CAPTURE_REQUEST',
        );
        expect(
          recognised.single.$2,
          isTrue,
          reason: 'the user capture got the detector (not rejected)',
        );
        expect(arbiter.userRejected, 0);
        expect(
          detector.maxConcurrent,
          1,
          reason: 'at most one inference at a time',
        );
        expect(
          pipeline.onDemandSkipped,
          1,
          reason: 'the pipeline leaves the requested frame to the requester',
        );

        // The burst was not disturbed: all frames released, one in flight, plus the capture frame.
        expect(rig.server.bursts.first.frames, 4);
        expect(rig.count('burst_ack_timeout'), 0);
        expect(
          rig.count('frame_done'),
          5,
          reason: '4 burst frames + the capture frame',
        );
        expectOneFrameInFlight(rig.events);
        expect(rig.count('capture:'), 1);

        // Obstacle HAPTIC kept coming through the whole thing.
        expect(
          rig.server.haptics.any(
            (h) =>
                h.side == _side(HapticSide.left) &&
                h.pattern == _pattern(HapticPattern.rapid),
          ),
          isTrue,
        );
      },
    );
  });
}
