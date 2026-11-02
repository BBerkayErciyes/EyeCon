import 'dart:typed_data';

class BarcodeResult {
  /// Barkodun çözülmüş içeriği (rakamlar, metin, URL...).
  final String value;

  /// ML Kit biçim adı (ör. `ean13`, `qrCode`); bilinmiyorsa `unknown`.
  final String format;

  const BarcodeResult({required this.value, this.format = 'unknown'});
}

abstract class BarcodeReaderPort {
  /// JPEG karedeki barkodlar; yoksa boş liste. En belirgin (en büyük) barkod önce.
  Future<List<BarcodeResult>> read(Uint8List jpegBytes);

  Future<void> dispose();
}
