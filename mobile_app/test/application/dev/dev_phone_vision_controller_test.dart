import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/phone_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/dev/dev_phone_vision_controller.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/data/vision/vision_config.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/dev_camera_port.dart';
import 'package:mobile_app/domain/ports/object_detector_port.dart';

import '../../fakes/fakes.dart';
import '../../support/test_container.dart';

class _Camera implements DevCameraPort {
  final StreamController<CameraFrame> controller =
      StreamController<CameraFrame>.broadcast();
  final List<int> acknowledged = [];
  int starts = 0;
  int stops = 0;
  Object? failStart;
  bool _running = false;

  @override
  bool get isRunning => _running;

  @override
  Stream<CameraFrame> get frames => controller.stream;

  @override
  Future<void> start() async {
    starts++;

    final error = failStart;

    if (error != null) throw error;

    _running = true;
  }

  @override
  Future<void> stop() async {
    if (!_running) return;

    stops++;
    _running = false;
  }

  @override
  Future<void> acknowledge(int sequence) async => acknowledged.add(sequence);
}

class _Assistant extends AssistantController {
  final AssistantPhase initial;
  int builds = 0;

  _Assistant(this.initial);

  @override
  AssistantState build() {
    builds++;
    return AssistantState(phase: initial);
  }

  void setPhase(AssistantPhase phase) => state = AssistantState(phase: phase);
}

class _Settings extends UserSettingsController {
  @override
  UserSettings build() => const UserSettings(
    modelProfile: ModelProfile.balanced,
    modelProfileAuto: false,
  );

  void pin(ModelProfile profile) =>
      state = state.copyWith(modelProfile: profile, modelProfileAuto: false);
}

CameraFrame _frame(int seq) => CameraFrame(
  sequence: seq,
  receivedAt: DateTime(2026),
  jpegBytes: Uint8List.fromList([seq, 1, 2, 3]),
  width: 480,
  height: 640,
);

Detection _det(String name, double confidence) => Detection(
  className: name,
  confidence: confidence,
  box: const BoundingBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.5),
);

class _Rig {
  final camera = _Camera();
  final detector = FakeDetector();
  final List<String> modelPaths = [];
  late final _Assistant assistant;
  late final ProviderContainer container;
  late final ProviderSubscription<DevPhoneVisionState> subscription;
  DateTime now = DateTime(2026, 1, 1, 12);
  bool sharedCameraBusy = false;

  _Rig({
    AssistantPhase phase = AssistantPhase.idle,
    bool realDetectorProvider = false,
  }) {
    assistant = _Assistant(phase);
    container = makeContainer(
      overrides: [
        devPhoneCameraProvider.overrideWith((ref) => camera),
        sharedPhoneCameraBusyProvider.overrideWithValue(() => sharedCameraBusy),
        assistantControllerProvider.overrideWith(() => assistant),
        userSettingsControllerProvider.overrideWith(_Settings.new),
        diagnosticsClockProvider.overrideWithValue(() => now),
        if (realDetectorProvider)
          devVisionModelFactoryProvider.overrideWithValue((
            VisionConfig config,
          ) {
            modelPaths.add(config.modelPath);
            return detector;
          })
        else
          devPhoneDetectorProvider.overrideWith((ref) => detector),
      ],
    );
    addTearDown(camera.controller.close);
  }

  Future<void> open() async {
    subscription = container.listen(devPhoneVisionProvider, (_, _) {});
    await pumpEventQueue();
  }

  DevPhoneVisionState get state => container.read(devPhoneVisionProvider);

  DevPhoneVisionController get controller =>
      container.read(devPhoneVisionProvider.notifier);

  Future<void> emit(int seq) async {
    camera.controller.add(_frame(seq));
    await pumpEventQueue();
  }
}

void main() {
  group('DevPhoneVisionController', () {
    test(
      'opens the camera and draws the analysed frame with its detections',
      () async {
        final rig = _Rig();

        await rig.open();

        expect(rig.camera.starts, 1);
        expect(rig.state.status, DevPhoneVisionStatus.running);

        await rig.emit(1);

        expect(rig.detector.calls, hasLength(1));
        expect(rig.state.frame, isNull, reason: 'shown only once analysed');

        rig.detector.completeWith(0, [_det('chair', 0.8), _det('cup', 0.1)]);
        await pumpEventQueue();

        expect(rig.state.frame?.sequence, 1);
        expect(
          rig.state.detections.map((d) => d.className),
          ['chair'],
          reason: 'below the overlay threshold is not drawn',
        );
        expect(rig.state.inferenceMs, 150);
        expect(rig.camera.acknowledged, [1]);
      },
    );

    test(
      'never two inferences at once: a frame during one is acknowledged and dropped',
      () async {
        final rig = _Rig();

        await rig.open();
        await rig.emit(1);

        rig.now = rig.now.add(const Duration(seconds: 1));
        await rig.emit(2);
        await rig.emit(3);

        expect(rig.detector.calls, hasLength(1));
        expect(rig.camera.acknowledged, [2, 3]);
        expect(rig.controller.skippedFrames, 2);

        rig.detector.completeWith(0);
        await pumpEventQueue();

        rig.now = rig.now.add(const Duration(seconds: 1));
        await rig.emit(4);

        expect(rig.detector.calls, hasLength(2));
      },
    );

    test('throttled: at most one inference start per 250 ms', () async {
      final rig = _Rig();

      await rig.open();
      await rig.emit(1);
      rig.detector.completeWith(0);
      await pumpEventQueue();

      rig.now = rig.now.add(const Duration(milliseconds: 100));
      await rig.emit(2);

      expect(rig.detector.calls, hasLength(1));
      expect(rig.camera.acknowledged, [1, 2]);

      rig.now = rig.now.add(kDevPhoneMinInferenceGap);
      await rig.emit(3);

      expect(rig.detector.calls, hasLength(2));
    });

    test(
      'disposing (source change / leaving the screen) closes the camera',
      () async {
        final rig = _Rig();

        await rig.open();
        await rig.emit(1);

        expect(rig.camera.controller.hasListener, isTrue);

        rig.subscription.close();
        await pumpEventQueue();

        expect(rig.camera.stops, 1);
        expect(rig.camera.isRunning, isFalse);
        expect(rig.camera.controller.hasListener, isFalse);

        // A late inference result changes nothing.
        rig.detector.completeWith(0, [_det('chair', 0.9)]);
        await pumpEventQueue();
      },
    );

    test('background closes the camera; foreground opens it again', () async {
      final rig = _Rig();

      await rig.open();

      rig.controller.setForeground(false);
      await pumpEventQueue();

      expect(rig.camera.stops, 1);
      expect(rig.state.status, DevPhoneVisionStatus.paused);
      expect(rig.state.frame, isNull);

      rig.controller.setForeground(true);
      await pumpEventQueue();

      expect(rig.camera.starts, 2);
      expect(rig.state.status, DevPhoneVisionStatus.running);
    });

    test('assistant running: no camera, no change to the assistant', () async {
      final rig = _Rig(phase: AssistantPhase.running);

      await rig.open();

      expect(rig.camera.starts, 0);
      expect(rig.state.status, DevPhoneVisionStatus.assistantBusy);
      expect(
        rig.container.read(assistantControllerProvider).phase,
        AssistantPhase.running,
      );
      expect(rig.assistant.builds, 1);
    });

    test(
      'assistant starting while the test runs: camera released at once, reopened when idle',
      () async {
        final rig = _Rig();

        await rig.open();

        expect(rig.camera.isRunning, isTrue);

        rig.assistant.setPhase(AssistantPhase.starting);
        await pumpEventQueue();

        expect(rig.camera.isRunning, isFalse);
        expect(rig.state.status, DevPhoneVisionStatus.assistantBusy);
        expect(
          rig.container.read(assistantControllerProvider).phase,
          AssistantPhase.starting,
          reason: 'the assistant is never stopped or changed',
        );

        rig.assistant.setPhase(AssistantPhase.stopped);
        await pumpEventQueue();

        expect(rig.camera.starts, 2);
        expect(rig.state.status, DevPhoneVisionStatus.running);
      },
    );

    test('the assistant\'s camera open: no second session', () async {
      final rig = _Rig()..sharedCameraBusy = true;

      await rig.open();

      expect(rig.camera.starts, 0);
      expect(rig.state.status, DevPhoneVisionStatus.cameraBusy);
    });

    test('permission denied: a clear message, no crash', () async {
      final rig = _Rig();

      rig.camera.failStart = StateError(
        'Kamera izni verilmedi. Ayarlardan EyeCon için kamera iznini açın.',
      );

      await rig.open();

      expect(rig.state.status, DevPhoneVisionStatus.cameraError);
      expect(rig.state.message, contains('Kamera izni verilmedi'));
      expect(rig.camera.controller.hasListener, isFalse);
    });

    test('a failed inference keeps the camera running', () async {
      final rig = _Rig();

      await rig.open();
      await rig.emit(1);
      rig.detector.failWith(0, StateError('model'));
      await pumpEventQueue();

      expect(rig.state.status, DevPhoneVisionStatus.running);
      expect(rig.state.message, 'Model bu karede çalıştırılamadı.');
      expect(rig.camera.acknowledged, [1]);
      expect(rig.camera.isRunning, isTrue);
    });

    test(
      'a profile change loads the new model path; the camera keeps running',
      () async {
        final rig = _Rig(realDetectorProvider: true);

        await rig.open();

        expect(rig.modelPaths, ['assets/models/variants/yolo26n_w8a32.tflite']);

        (rig.container.read(userSettingsControllerProvider.notifier)
                as _Settings)
            .pin(ModelProfile.eyecon89);
        await pumpEventQueue();

        expect(rig.modelPaths.last, contains('yolo26n_eyecon89_w8a32_try4'));
        expect(rig.camera.starts, 1);

        await rig.emit(1);

        expect(rig.detector.calls, hasLength(1));
      },
    );

    test(
      'the dev detector is its own instance, not the assistant\'s',
      () async {
        final rig = _Rig(realDetectorProvider: true);

        await rig.open();

        final ObjectDetectorPort dev = rig.container.read(
          devPhoneDetectorProvider,
        );

        expect(rig.container.exists(objectDetectorProvider), isFalse);
        expect(dev, isNot(same(rig.detector)), reason: 'policy-wrapped');
      },
    );
  });
}
