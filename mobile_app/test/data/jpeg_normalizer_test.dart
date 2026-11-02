import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/jpeg_normalizer.dart';
import 'package:mobile_app/domain/services/image_orientation.dart';

import '../support/jpeg_fixtures.dart';

void main() {
  final normalize = jpegNormalizer(sensorRotation: 90);

  test('EXIF 6: 90° saat yönü döner; sol üst kırmızı sağ üste geçer', () async {
    final result = await normalize(quadrantJpeg(w: 64, h: 32, exif: 6));

    expect(result.rotatedBy, 90);
    expect((result.width, result.height), (32, 64));

    final info = readJpegInfo(result.bytes)!;

    expect((info.width, info.height), (32, 64));
    expect(info.exifOrientation, isNull, reason: 'EXIF temizlenmeli');
    expect(isRed(pixelAt(result.bytes, 28, 4)), isTrue);
    expect(isBlue(pixelAt(result.bytes, 4, 4)), isTrue);
  });

  test('EXIF 8: 270° (sol üst kırmızı sol alta geçer)', () async {
    final result = await normalize(quadrantJpeg(w: 64, h: 32, exif: 8));

    expect(result.rotatedBy, 270);
    expect(isRed(pixelAt(result.bytes, 4, 60)), isTrue);
  });

  test('EXIF 3: 180° (sol üst kırmızı sağ alta geçer)', () async {
    final result = await normalize(quadrantJpeg(w: 64, h: 32, exif: 3));

    expect(result.rotatedBy, 180);
    expect((result.width, result.height), (64, 32));
    expect(isRed(pixelAt(result.bytes, 60, 28)), isTrue);
  });

  test('EXIF yok, kare yatay: sensör dönüşü (90°) uygulanır', () async {
    final result = await normalize(quadrantJpeg(w: 64, h: 32));

    expect(result.rotatedBy, 90);
    expect((result.width, result.height), (32, 64));
  });

  test('EXIF 1 ya da zaten dik kare: baytlara dokunulmaz', () async {
    final upright = quadrantJpeg(w: 32, h: 64, exif: 1);
    final result = await normalize(upright);

    expect(result.rotatedBy, 0);
    expect(identical(result.bytes, upright), isTrue);
    expect((result.width, result.height), (32, 64));
  });

  test('JPEG olmayan veri olduğu gibi geçer', () async {
    final junk = Uint8List.fromList([1, 2, 3]);
    final result = await normalize(junk);

    expect(identical(result.bytes, junk), isTrue);
    expect((result.width, result.height), (0, 0));
  });
}
