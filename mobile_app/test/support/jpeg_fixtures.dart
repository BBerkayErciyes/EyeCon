import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Sol üst çeyreği kırmızı, kalanı mavi `w x h` JPEG; [exif] verilirse EXIF
/// yön etiketi yazılır.
Uint8List quadrantJpeg({int w = 64, int h = 32, int? exif}) {
  final image = img.Image(width: w, height: h);

  img.fill(image, color: img.ColorRgb8(0, 0, 255));
  img.fillRect(
    image,
    x1: 0,
    y1: 0,
    x2: w ~/ 2 - 1,
    y2: h ~/ 2 - 1,
    color: img.ColorRgb8(255, 0, 0),
  );

  if (exif != null) image.exif.imageIfd.orientation = exif;

  return Uint8List.fromList(img.encodeJpg(image, quality: 95));
}

/// (r, g, b) — JPEG kaybı için kaba karşılaştırmada kullanılır.
(int, int, int) pixelAt(Uint8List jpeg, int x, int y) {
  final p = img.decodeJpg(jpeg)!.getPixel(x, y);

  return (p.r.toInt(), p.g.toInt(), p.b.toInt());
}

bool isRed((int, int, int) p) => p.$1 > 200 && p.$3 < 80;

bool isBlue((int, int, int) p) => p.$3 > 200 && p.$1 < 80;
