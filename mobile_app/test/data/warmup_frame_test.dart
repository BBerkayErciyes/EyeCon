import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/vision/warmup_frame.dart';

void main() {
  test('ısınma karesi geçerli bir 640x480 JPEG\'dir', () {
    final bytes = warmupFrameJpeg;

    // SOI ... EOI
    expect(bytes.sublist(0, 2), [0xFF, 0xD8]);
    expect(bytes.sublist(bytes.length - 2), [0xFF, 0xD9]);

    // SOF0/SOF2: [FF Cx][uzunluk:2][hassasiyet:1][yükseklik:2][genişlik:2]
    var offset = 2;
    int? height;
    int? width;

    while (offset + 4 < bytes.length) {
      if (bytes[offset] != 0xFF) break;

      final marker = bytes[offset + 1];
      final length = (bytes[offset + 2] << 8) | bytes[offset + 3];

      if (marker == 0xC0 || marker == 0xC2) {
        height = (bytes[offset + 5] << 8) | bytes[offset + 6];
        width = (bytes[offset + 7] << 8) | bytes[offset + 8];
        break;
      }

      offset += 2 + length;
    }

    expect(width, 640);
    expect(height, 480);
  });
}
