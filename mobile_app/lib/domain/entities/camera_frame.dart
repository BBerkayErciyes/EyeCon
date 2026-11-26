import 'dart:typed_data';

class CameraFrame {
  final int sequence;

  /// Telefonun kareyi aldığı an. Cihaz saatiyle senkronizasyon gerekmez.
  final DateTime receivedAt;

  final Uint8List jpegBytes;
  final int width;
  final int height;

  /// Çekim anında ESP32'nin okuduğu ToF mesafeleri; geçersizse null.
  final int? tofLeftMm;
  final int? tofRightMm;

  /// `CAPTURE_REQUEST`ın kimliği; akış/patlama karelerinde null. İstenen kareyi
  /// akıştaki kareden ayırmak için kullanılır.
  final int? requestId;

  /// CAPTURE_REQUEST sent -> FRAME received on the phone clock; null for streamed frames and
  /// frames whose request time is unknown. Diagnostic only.
  final Duration? requestLatency;

  /// FRAME `flags` (protocol v2): bit0 first frame of a burst, bit1 left and
  /// bit2 right side triggered. Read-only observation data; 0 when the source
  /// has none (phone camera, mock).
  final int flags;

  /// True for a Saver burst frame (FRAME `reason` 0). Observation only.
  final bool saverBurst;

  bool get firstOfBurst => flags & 0x01 != 0;

  const CameraFrame({
    required this.sequence,
    required this.receivedAt,
    required this.jpegBytes,
    required this.width,
    required this.height,
    this.tofLeftMm,
    this.tofRightMm,
    this.requestId,
    this.requestLatency,
    this.flags = 0,
    this.saverBurst = false,
  });
}
