import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/phone_providers.dart';
import '../../app/providers/vision_providers.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/detection.dart';
import '../../domain/ports/dev_camera_port.dart';
import '../../domain/ports/object_detector_port.dart';
import '../assistant/assistant_controller.dart';
import '../assistant/assistant_state.dart';

/// Shortest gap between the starts of two inferences: at most four per second. Frames that
/// arrive sooner, or while one is in flight, are acknowledged and dropped (no queue).
const Duration kDevPhoneMinInferenceGap = Duration(milliseconds: 250);

enum DevPhoneVisionStatus {
  /// Opening the camera (the platform may show the permission dialog).
  starting,

  /// Camera open, frames analysed.
  running,

  /// The assistant is starting, running or stopping: the test waits (never stops it).
  assistantBusy,

  /// The assistant's phone camera has a session open: no second session.
  cameraBusy,

  /// The camera could not be opened (permission denied, no camera...).
  cameraError,

  /// The app is in the background: camera closed until it returns.
  paused,
}

class DevPhoneVisionState {
  final DevPhoneVisionStatus status;

  /// The last ANALYSED frame (its boxes belong to it). Memory only: never on disk or in a log.
  final CameraFrame? frame;

  /// Detections of [frame] at or above the overlay threshold.
  final List<Detection> detections;

  /// Inference time of [frame] (model only).
  final int? inferenceMs;

  /// Short Turkish reason for [DevPhoneVisionStatus.cameraError] or a failed inference.
  final String? message;

  const DevPhoneVisionState({
    this.status = DevPhoneVisionStatus.starting,
    this.frame,
    this.detections = const [],
    this.inferenceMs,
    this.message,
  });
}

/// Developer screen only: the phone camera feeds the ACTIVE model ([devPhoneDetectorProvider])
/// and the boxes are drawn; nothing else. Isolated from the assistant: no TTS, no haptics, no
/// SOS, no ToF fusion, no assistant state is written. It never opens the camera while the
/// assistant is busy or the assistant's camera is open, and it closes the camera (and drops
/// the frame) when it is disposed (source change, leaving the screen) or the app goes to the
/// background ([setForeground]).
class DevPhoneVisionController
    extends AutoDisposeNotifier<DevPhoneVisionState> {
  DevCameraPort? _camera;
  StreamSubscription<CameraFrame>? _frameSub;
  ObjectDetectorPort? _detector;
  final StreamController<void> _inferences = StreamController<void>.broadcast();

  bool _disposed = false;
  bool _foreground = true;
  bool _ownsCamera = false;
  bool _inFlight = false;
  DateTime? _lastInferenceAt;
  int _session = 0;

  /// Frames dropped by the throttle or because one was in flight (tests, diagnostics).
  int skippedFrames = 0;

  /// One event per finished inference (the developer screen's detection fps).
  Stream<void> get inferences => _inferences.stream;

  @override
  DevPhoneVisionState build() {
    ref.onDispose(() {
      _disposed = true;
      _session++;
      unawaited(_closeCamera());
      unawaited(_inferences.close());
    });

    // The detector follows the active profile/variant; a change rebuilds it (the old one is
    // disposed by its provider), the camera keeps running.
    ref.listen<ObjectDetectorPort>(
      devPhoneDetectorProvider,
      (_, next) => _detector = next,
      fireImmediately: true,
    );

    // Listened, not read: keeps the autoDispose camera alive without rebuilding this notifier.
    // A new adapter (capture resolution changed) replaces the old, which its provider closes.
    ref.listen<DevCameraPort>(devPhoneCameraProvider, (previous, next) {
      if (previous == null) {
        _camera = next;
        return;
      }

      _session++;
      unawaited(
        _closeCamera().then((_) {
          _camera = next;
          if (!_disposed) return _open();
        }),
      );
    }, fireImmediately: true);

    ref.listen<AssistantPhase>(
      assistantControllerProvider.select((s) => s.phase),
      (_, phase) => _onAssistantPhase(phase),
    );

    scheduleMicrotask(_open);

    return const DevPhoneVisionState();
  }

  static bool _assistantBusy(AssistantPhase phase) =>
      phase == AssistantPhase.starting ||
      phase == AssistantPhase.running ||
      phase == AssistantPhase.stopping;

  void _onAssistantPhase(AssistantPhase phase) {
    if (_disposed) return;

    if (_assistantBusy(phase)) {
      // Release the camera at once, before the assistant opens its own.
      _session++;
      unawaited(_closeCamera());
      state = const DevPhoneVisionState(
        status: DevPhoneVisionStatus.assistantBusy,
      );
    } else if (state.status == DevPhoneVisionStatus.assistantBusy) {
      unawaited(_open());
    }
  }

  /// Background: close the camera; foreground: open it again.
  void setForeground(bool foreground) {
    if (_disposed || foreground == _foreground) return;

    _foreground = foreground;

    if (foreground) {
      unawaited(_open());
    } else {
      _session++;
      unawaited(_closeCamera());
      state = const DevPhoneVisionState(status: DevPhoneVisionStatus.paused);
    }
  }

  Future<void> _open() async {
    if (_disposed || !_foreground || _ownsCamera) return;

    if (_assistantBusy(ref.read(assistantControllerProvider).phase)) {
      state = const DevPhoneVisionState(
        status: DevPhoneVisionStatus.assistantBusy,
      );
      return;
    }

    if (ref.read(sharedPhoneCameraBusyProvider)()) {
      state = const DevPhoneVisionState(
        status: DevPhoneVisionStatus.cameraBusy,
      );
      return;
    }

    final session = ++_session;
    final camera = _camera;

    if (camera == null) return;

    state = const DevPhoneVisionState(status: DevPhoneVisionStatus.starting);
    _ownsCamera = true;
    _frameSub = camera.frames.listen(_onFrame);

    try {
      await camera.start();
    } catch (error) {
      if (session != _session) return;

      await _closeCamera();
      state = DevPhoneVisionState(
        status: DevPhoneVisionStatus.cameraError,
        message: error is StateError
            ? error.message
            : 'Kamera açılamadı. Kamera iznini kontrol edin.',
      );
      return;
    }

    // Left (or backgrounded, or the assistant started) while the camera was opening.
    if (session != _session) {
      await camera.stop();
      return;
    }

    state = const DevPhoneVisionState(status: DevPhoneVisionStatus.running);
  }

  Future<void> _closeCamera() async {
    final sub = _frameSub;
    final camera = _camera;
    final owned = _ownsCamera;

    _frameSub = null;
    _ownsCamera = false;

    // Not awaited: the camera is closed at once, the cancel needs no waiting.
    unawaited(sub?.cancel());

    if (owned && camera != null) {
      try {
        await camera.stop();
      } catch (_) {
        // A failed close must not break leaving the screen.
      }
    }
  }

  void _onFrame(CameraFrame frame) {
    final camera = _camera;
    final now = ref.read(diagnosticsClockProvider)();
    final last = _lastInferenceAt;
    final detector = _detector;

    if (_inFlight ||
        detector == null ||
        (last != null && now.difference(last) < kDevPhoneMinInferenceGap)) {
      skippedFrames++;
      unawaited(camera?.acknowledge(frame.sequence));
      return;
    }

    _inFlight = true;
    _lastInferenceAt = now;
    unawaited(_analyse(frame, detector, _session));
  }

  Future<void> _analyse(
    CameraFrame frame,
    ObjectDetectorPort detector,
    int session,
  ) async {
    try {
      final result = await detector.detect(frame.jpegBytes);

      if (_disposed || session != _session) return;

      if (result == null) {
        skippedFrames++;
        return;
      }

      final threshold = ref.read(activePolicyProvider).overlayMinConfidence;

      state = DevPhoneVisionState(
        status: DevPhoneVisionStatus.running,
        frame: frame,
        detections: [
          for (final d in result.detections)
            if (d.confidence >= threshold) d,
        ],
        inferenceMs: result.timings.inference.inMilliseconds,
      );
      _inferences.add(null);
    } catch (_) {
      if (_disposed || session != _session) return;

      // The error itself is not shown or logged (it may carry a device path).
      state = DevPhoneVisionState(
        status: DevPhoneVisionStatus.running,
        frame: frame,
        message: 'Model bu karede çalıştırılamadı.',
      );
    } finally {
      _inFlight = false;

      if (!_disposed) unawaited(_camera?.acknowledge(frame.sequence));
    }
  }
}

final devPhoneVisionProvider =
    AutoDisposeNotifierProvider<DevPhoneVisionController, DevPhoneVisionState>(
      DevPhoneVisionController.new,
    );
