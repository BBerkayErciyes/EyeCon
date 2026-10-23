import 'dart:typed_data';

abstract class TextReaderPort {
  /// JPEG karedeki metni döner; metin yoksa boş string.
  Future<String> readText(Uint8List jpegBytes);

  Future<void> dispose();
}
