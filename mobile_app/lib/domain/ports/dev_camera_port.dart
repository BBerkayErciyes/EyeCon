import '../entities/camera_frame.dart';

/// The phone camera as the developer screen's isolated YOLO test uses it (no assistant, no
/// pipeline). One frame is in flight at a time: the camera waits for [acknowledge] (or its own
/// timeout) before it delivers the next one, so frames never queue up.
abstract class DevCameraPort {
  /// True while a capture session is open (whoever opened it).
  bool get isRunning;

  Stream<CameraFrame> get frames;

  /// Opens the camera; the platform asks for the camera permission on first use. Throws a
  /// [StateError] with a Turkish message when the permission is denied or no camera exists.
  Future<void> start();

  Future<void> stop();

  Future<void> acknowledge(int sequence);
}
