import 'dart:typed_data';

import '../services/ocr_reading.dart';

export '../services/ocr_reading.dart' show OcrReading;

abstract class TextReaderPort {
  /// JPEG karedeki metni döner; metin yoksa boş okuma.
  Future<OcrReading> readText(Uint8List jpegBytes);

  Future<void> dispose();
}
