import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/ui_mode_provider.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/device/last_frame_controller.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

import '../support/test_container.dart';

class _Assistant extends AssistantController {
  AssistantPhase initial;

  _Assistant(this.initial);

  @override
  AssistantState build() => AssistantState(phase: initial);

  void setPhase(AssistantPhase phase) => state = AssistantState(phase: phase);
}

class _Settings extends UserSettingsController {
  final UserSettings initial;

  _Settings(this.initial);

  @override
  UserSettings build() => initial;
}

CameraFrame _frame(
  int seq, {
  int atMs = 0,
  int? requestId,
  Duration? latency,
}) => CameraFrame(
  sequence: seq,
  receivedAt: DateTime(2026).add(Duration(milliseconds: atMs)),
  jpegBytes: Uint8List.fromList([seq, 1, 2, 3]),
  width: 640,
  height: 480,
  requestId: requestId,
  requestLatency: latency,
);

Detection _det(String name, double confidence) => Detection(
  className: name,
  confidence: confidence,
  box: const BoundingBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.5),
);

ObstacleReport _report(int seq, List<Detection> detections) => ObstacleReport(
  kind: ReportKind.vision,
  obstacles: const [],
  frameSequence: seq,
  detections: detections,
);

class _Rig {
  final frames = StreamController<CameraFrame>.broadcast();
  final reports = StreamController<ObstacleReport>.broadcast();
  late final ProviderContainer container;
  int emissions = 0;

  _Rig({
    AppEnvironment env = AppEnvironment.device,
    bool debugOrProfile = true,
    bool switchOn = true,
    bool developerMode = false,
    bool developerScreen = false,
    AssistantPhase phase = AssistantPhase.running,
  }) {
    container = makeContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(env),
        debugOrProfileBuildProvider.overrideWithValue(debugOrProfile),
        userSettingsControllerProvider.overrideWith(
          () => _Settings(
            UserSettings(
              framePreviewEnabled: switchOn,
              developerMode: developerMode,
            ),
          ),
        ),
        uiModeProvider.overrideWith(
          (ref) => developerScreen ? UiMode.developer : UiMode.user,
        ),
        deviceFrameStreamProvider.overrideWithValue(frames.stream),
        lastFrameReportsProvider.overrideWithValue(reports.stream),
        assistantControllerProvider.overrideWith(() => _Assistant(phase)),
      ],
    );
    container.listen(lastFrameControllerProvider, (_, _) => emissions++);
    addTearDown(frames.close);
    addTearDown(reports.close);
  }

  LastFrameState get state => container.read(lastFrameControllerProvider);

  void setPhase(AssistantPhase p) =>
      (container.read(assistantControllerProvider.notifier) as _Assistant)
          .setPhase(p);
}

void main() {
  group('preview gate (one provider)', () {
    bool gate({
      AppEnvironment env = AppEnvironment.device,
      bool debugOrProfile = true,
      bool switchOn = true,
      bool developerMode = false,
      bool developerScreen = false,
    }) => _Rig(
      env: env,
      debugOrProfile: debugOrProfile,
      switchOn: switchOn,
      developerMode: developerMode,
      developerScreen: developerScreen,
    ).container.read(framePreviewEnabledProvider);

    test('debug/profile-like build, device, switch on: open', () {
      expect(gate(), isTrue);
    });

    test('release-like build: off unless developer mode is on', () {
      expect(gate(debugOrProfile: false, switchOn: true), isFalse);
      expect(
        gate(debugOrProfile: false, switchOn: true, developerScreen: true),
        isFalse,
        reason: 'developer screen without the saved developer mode',
      );
      expect(
        gate(debugOrProfile: false, switchOn: true, developerMode: true),
        isFalse,
        reason: 'developer mode on, but the user face is showing',
      );
    });

    test(
      'release-like build: developer mode on AND developer screen open: open',
      () {
        expect(
          gate(
            debugOrProfile: false,
            switchOn: false,
            developerMode: true,
            developerScreen: true,
          ),
          isTrue,
          reason: 'the saved preview switch does not matter here',
        );
        expect(
          gate(
            env: AppEnvironment.phone,
            debugOrProfile: false,
            developerMode: true,
            developerScreen: true,
          ),
          isFalse,
          reason: 'glasses frames exist only in the device environment',
        );
      },
    );

    test('switch off closes it in a debug/profile-like build', () {
      expect(gate(switchOn: false), isFalse);
    });

    test('phone and mock never get it', () {
      expect(gate(env: AppEnvironment.phone), isFalse);
      expect(gate(env: AppEnvironment.mock), isFalse);
    });

    test('the switch is persisted state with a default of on', () {
      expect(const UserSettings().framePreviewEnabled, isTrue);
      expect(
        const UserSettings().copyWith(framePreviewEnabled: false),
        isNot(const UserSettings()),
      );
    });
  });

  group('latest frame', () {
    test('a frame updates the state; none before', () {
      fakeAsync((async) {
        final rig = _Rig();

        expect(rig.state.frame, isNull);

        rig.frames.add(_frame(1));
        async.flushMicrotasks();

        expect(rig.state.frame?.sequence, 1);
      });
    });

    test('frames are ignored while the assistant is not running', () {
      fakeAsync((async) {
        final rig = _Rig(phase: AssistantPhase.idle);

        rig.frames.add(_frame(1));
        async.flushMicrotasks();

        expect(rig.state.frame, isNull);
      });
    });

    test('Stop clears the frame from memory and later frames are ignored', () {
      fakeAsync((async) {
        final rig = _Rig();

        rig.frames.add(_frame(1));
        async.flushMicrotasks();
        expect(rig.state.frame, isNotNull);

        rig.setPhase(AssistantPhase.stopping);
        async.flushMicrotasks();
        expect(rig.state.frame, isNull);

        rig.setPhase(AssistantPhase.stopped);
        rig.frames.add(_frame(2));
        async.flushMicrotasks();
        expect(rig.state.frame, isNull);
      });
    });

    test('a lost connection keeps the last frame', () {
      fakeAsync((async) {
        final rig = _Rig();

        rig.frames.add(_frame(7));
        async.flushMicrotasks();

        // The link only stops emitting; the assistant keeps running.
        async.elapse(const Duration(minutes: 1));

        expect(rig.state.frame?.sequence, 7);
      });
    });

    test('at most five refreshes per second', () {
      fakeAsync((async) {
        final rig = _Rig();
        var seq = 0;

        for (var t = 0; t < 990; t += 10) {
          rig.frames.add(_frame(++seq, atMs: t));
          async.elapse(const Duration(milliseconds: 10));
        }

        expect(rig.emissions, lessThanOrEqualTo(5));
        expect(rig.emissions, greaterThanOrEqualTo(4));
        // The newest frames win; nothing is queued behind them.
        async.elapse(const Duration(milliseconds: 300));
        expect(rig.state.frame?.sequence, seq);
      });
    });
  });

  group('detections', () {
    test('only detections above the 0.40 overlay threshold are kept', () {
      fakeAsync((async) {
        final rig = _Rig();

        rig.frames.add(_frame(1));
        async.flushMicrotasks();
        rig.reports.add(
          _report(1, [_det('chair', 0.9), _det('tv', 0.4), _det('cup', 0.39)]),
        );
        async.elapse(const Duration(milliseconds: 250));

        expect(rig.state.frame?.sequence, 1);
        expect(rig.state.detections.map((d) => d.className), ['chair', 'tv']);
      });
    });

    test('boxes belong to their own frame, not to a newer one', () {
      fakeAsync((async) {
        final rig = _Rig();

        rig.frames.add(_frame(1, atMs: 0));
        async.flushMicrotasks();
        rig.frames.add(_frame(2, atMs: 50));
        async.flushMicrotasks();
        rig.reports.add(_report(1, [_det('chair', 0.9)]));
        async.elapse(const Duration(milliseconds: 250));

        // Frame 2 is newer but unanalysed and only 50 ms newer: the analysed frame is shown.
        expect(rig.state.frame?.sequence, 1);
        expect(rig.state.detections, hasLength(1));
      });
    });

    test(
      'an on-demand frame wins over an older analysed one (within one gate period) and carries no stale boxes',
      () {
        fakeAsync((async) {
          final rig = _Rig();

          rig.frames.add(_frame(1, atMs: 0));
          async.flushMicrotasks();
          rig.reports.add(_report(1, [_det('chair', 0.9)]));
          async.elapse(const Duration(milliseconds: 250));

          rig.frames.add(
            _frame(
              2,
              atMs: 300,
              requestId: 9,
              latency: const Duration(milliseconds: 143),
            ),
          );
          async.elapse(const Duration(milliseconds: 200));

          expect(rig.state.frame?.sequence, 2);
          expect(rig.state.frame?.requestId, 9);
          expect(rig.state.frame?.requestLatency?.inMilliseconds, 143);
          expect(rig.state.detections, isEmpty);
        });
      },
    );

    test('a report for an unknown frame is ignored', () {
      fakeAsync((async) {
        final rig = _Rig();

        rig.frames.add(_frame(1));
        async.flushMicrotasks();
        rig.reports.add(_report(99, [_det('chair', 0.9)]));
        async.elapse(const Duration(milliseconds: 250));

        expect(rig.state.detections, isEmpty);
      });
    });
  });

  group('closed gate', () {
    test(
      'release-like build without developer mode: nothing is stored or subscribed',
      () {
        fakeAsync((async) {
          final rig = _Rig(debugOrProfile: false);

          expect(rig.frames.hasListener, isFalse);

          rig.frames.add(_frame(1));
          async.flushMicrotasks();

          expect(rig.state.frame, isNull);
          expect(rig.frames.hasListener, isFalse);
          expect(rig.reports.hasListener, isFalse);
        });
      },
    );

    test(
      'release + developer mode: leaving the developer screen drops the frame',
      () {
        fakeAsync((async) {
          final rig = _Rig(
            debugOrProfile: false,
            developerMode: true,
            developerScreen: true,
          );

          rig.state;
          rig.frames.add(_frame(1));
          async.flushMicrotasks();

          expect(rig.state.frame?.sequence, 1);

          rig.container.read(uiModeProvider.notifier).state = UiMode.user;
          async.flushMicrotasks();

          expect(rig.state.frame, isNull);
          expect(rig.frames.hasListener, isFalse);
          expect(rig.reports.hasListener, isFalse);
        });
      },
    );
  });
}
