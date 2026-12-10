import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/camera_frame.dart';
import '../settings/user_settings_controller.dart';
import 'capture_frame.dart';

/// One frame that was actually sent into an analysis (developer mode only).
class LastCapture {
  final CaptureMode mode;
  final Uint8List jpegBytes;
  final DateTime capturedAt;
  final int width;
  final int height;

  /// `true` when the frame answered a glasses CAPTURE_REQUEST (it carries a request id);
  /// `false` for sources without ids (phone camera, mock).
  final bool fromGlasses;

  const LastCapture({
    required this.mode,
    required this.jpegBytes,
    required this.capturedAt,
    required this.width,
    required this.height,
    required this.fromGlasses,
  });

  int get byteSize => jpegBytes.length;

  factory LastCapture.of(CameraFrame frame, CaptureMode mode) => LastCapture(
    mode: mode,
    jpegBytes: frame.jpegBytes,
    capturedAt: frame.receivedAt,
    width: frame.width,
    height: frame.height,
    fromGlasses: frame.requestId != null,
  );
}

/// The latest capture per [CaptureMode], in memory only: never written to disk and never
/// logged. Collects only while developer mode is on; turning it off drops everything and
/// removes the hook, so a normal user's captures are not kept at all.
class LastCaptureController extends Notifier<Map<CaptureMode, LastCapture>> {
  void Function(CameraFrame, CaptureMode)? _hook;

  @override
  Map<CaptureMode, LastCapture> build() {
    final on = ref.watch(
      userSettingsControllerProvider.select((s) => s.developerMode),
    );

    ref.onDispose(_uninstall);

    if (on) {
      final hook = _hook ??= _publish;

      capturedFrameObserver = hook;
    } else {
      _uninstall();
    }

    return const {};
  }

  void _publish(CameraFrame frame, CaptureMode mode) {
    state = {...state, mode: LastCapture.of(frame, mode)};
  }

  void _uninstall() {
    if (_hook != null && identical(capturedFrameObserver, _hook)) {
      capturedFrameObserver = null;
    }
  }
}

final lastCaptureProvider =
    NotifierProvider<LastCaptureController, Map<CaptureMode, LastCapture>>(
      LastCaptureController.new,
    );
