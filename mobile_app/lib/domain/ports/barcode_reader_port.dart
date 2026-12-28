import 'dart:typed_data';

/// Retail product codes (ML Kit format names). Only these are looked up in the
/// product database; a package often carries other codes (ITF, Code 128, Data
/// Matrix, QR) that are not product numbers.
const Set<String> kProductBarcodeFormats = {'ean13', 'ean8', 'upca', 'upce'};

class BarcodeResult {
  /// Barkodun çözülmüş içeriği (rakamlar, metin, URL...).
  final String value;

  /// ML Kit biçim adı (ör. `ean13`, `qrCode`); bilinmiyorsa `unknown`.
  final String format;

  const BarcodeResult({required this.value, this.format = 'unknown'});

  bool get isProductCode => kProductBarcodeFormats.contains(format);
}

/// The code to act on among the codes of one frame ([found] is largest first):
/// the largest product code, else the largest code; null when [found] is empty.
BarcodeResult? preferredBarcode(List<BarcodeResult> found) {
  for (final barcode in found) {
    if (barcode.isProductCode) return barcode;
  }

  return found.isEmpty ? null : found.first;
}

abstract class BarcodeReaderPort {
  /// JPEG karedeki barkodlar; yoksa boş liste. En belirgin (en büyük) barkod önce.
  Future<List<BarcodeResult>> read(Uint8List jpegBytes);

  Future<void> dispose();
}
