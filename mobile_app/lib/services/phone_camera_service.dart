
import 'dart:typed_data';

import 'package:camera/camera.dart';

class PhoneCameraService {
  CameraController? _controller;
  Future<void>? _initializing;

  Future<void> initialize() {
    return _initializing ??= _initializeCamera();
  }

  Future<void> _initializeCamera() async {
    try {
      final cameras = await availableCameras();

      if (cameras.isEmpty) {
        throw StateError('No camera available.');
      }

      final backCamera = cameras.firstWhere(
        (camera) =>
            camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCamera,
        ResolutionPreset.medium,
        enableAudio: false,
      );

      _controller = controller;
      await controller.initialize();
    } catch (_) {
      _initializing = null;
      rethrow;
    }
  }

  Future<Uint8List> captureImage() async {
    await initialize();

    final controller = _controller!;

    if (!controller.value.isInitialized) {
      throw StateError('Camera not initialized.');
    }

    final image = await controller.takePicture();
    return image.readAsBytes();
  }

  Future<void> dispose() async {
    await _initializing?.catchError((Object _) {});
    await _controller?.dispose();
    _controller = null;
    _initializing = null;
  }
}
