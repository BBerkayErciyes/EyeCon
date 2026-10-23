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

  const CameraFrame({
    required this.sequence,
    required this.receivedAt,
    required this.jpegBytes,
    required this.width,
    required this.height,
    this.tofLeftMm,
    this.tofRightMm,
  });
}
