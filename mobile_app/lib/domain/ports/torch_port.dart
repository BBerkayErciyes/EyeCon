/// Optional capability of a frame source: a torch (camera flash light). Only the
/// phone camera has one; the glasses camera does not implement this port, so a
/// guided scan simply never uses a torch there.
abstract class TorchPort {
  /// False when the camera has no usable torch (or it is not known to work).
  bool get torchSupported;

  /// Turns the torch on or off. May throw; callers treat a failure as "no
  /// torch" and carry on.
  Future<void> setTorch(bool on);
}
