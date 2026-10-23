import '../../domain/entities/camera_frame.dart';

enum FrameDropReason {
  /// Yeni kare gelince işlenmemiş eskisinin üzerine yazıldı.
  overwritten,

  /// Kare, işlenmeye sıra gelmeden `maxAge` süresini aştı.
  stale,
}

/// Tek hücreli "posta kutusu". Kare kuyruğu yoktur: yeni kare, bekleyen
/// eskisini atar; tüketici her zaman en güncel kareyi alır.
class LatestFrameSlot {
  final Duration maxAge;
  final DateTime Function() _clock;

  /// Atılan her kare için çağrılır (ör. ESP32'ye `FRAME_DONE` göndermek için).
  void Function(CameraFrame frame, FrameDropReason reason)? onDrop;

  CameraFrame? _pending;

  int offered = 0;
  int overwritten = 0;
  int stale = 0;
  int taken = 0;

  LatestFrameSlot({
    this.maxAge = const Duration(milliseconds: 500),
    DateTime Function()? clock,
    this.onDrop,
  }) : _clock = clock ?? DateTime.now;

  bool get hasPending => _pending != null;

  void offer(CameraFrame frame) {
    offered++;

    final previous = _pending;
    _pending = frame;

    if (previous != null) {
      overwritten++;
      onDrop?.call(previous, FrameDropReason.overwritten);
    }
  }

  /// Bekleyen kareyi alır ve kutuyu boşaltır. Kare bayatsa atılır, null döner.
  CameraFrame? take() {
    final frame = _pending;
    _pending = null;

    if (frame == null) return null;

    if (_clock().difference(frame.receivedAt) > maxAge) {
      stale++;
      onDrop?.call(frame, FrameDropReason.stale);
      return null;
    }

    taken++;
    return frame;
  }
}
