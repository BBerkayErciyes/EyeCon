import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/image_orientation.dart';

import '../support/jpeg_fixtures.dart';

void main() {
  group('sensorRotationToUpright', () {
    test('arka kamera, sensör 90°, dikey telefon -> 90°', () {
      expect(
        sensorRotationToUpright(sensorOrientation: 90, deviceDegrees: 0),
        90,
      );
    });

    test('arka kamera: cihaz döndükçe dönüş azalır', () {
      expect(
        sensorRotationToUpright(sensorOrientation: 90, deviceDegrees: 90),
        0,
      );
      expect(
        sensorRotationToUpright(sensorOrientation: 90, deviceDegrees: 180),
        270,
      );
      expect(
        sensorRotationToUpright(sensorOrientation: 90, deviceDegrees: 270),
        180,
      );
    });

    test('ön kamera ters yönde toplanır', () {
      expect(
        sensorRotationToUpright(
          sensorOrientation: 270,
          deviceDegrees: 90,
          frontFacing: true,
        ),
        0,
      );
    });
  });

  group('rotationForExif', () {
    test('1/3/6/8', () {
      expect(rotationForExif(1), 0);
      expect(rotationForExif(3), 180);
      expect(rotationForExif(6), 90);
      expect(rotationForExif(8), 270);
    });
  });

  test('rotatedSize 90/270 en-boyu değiştirir', () {
    expect(rotatedSize(640, 480, 90), (width: 480, height: 640));
    expect(rotatedSize(640, 480, 270), (width: 480, height: 640));
    expect(rotatedSize(640, 480, 180), (width: 640, height: 480));
    expect(rotatedSize(640, 480, 0), (width: 640, height: 480));
  });

  group('readJpegInfo', () {
    test('boyut ve EXIF yönünü okur', () {
      final info = readJpegInfo(quadrantJpeg(w: 64, h: 32, exif: 6))!;

      expect((info.width, info.height, info.exifOrientation), (64, 32, 6));
    });

    test('EXIF yoksa null', () {
      expect(readJpegInfo(quadrantJpeg())!.exifOrientation, isNull);
    });

    test('JPEG olmayan ya da kesik veri null', () {
      expect(readJpegInfo(Uint8List.fromList([1, 2, 3, 4, 5])), isNull);
      expect(readJpegInfo(quadrantJpeg().sublist(0, 12)), isNull);
      expect(readJpegInfo(Uint8List(0)), isNull);
    });
  });

  group('rotationToUpright', () {
    const landscape = JpegInfo(width: 640, height: 480);

    test('EXIF varsa kesindir (sensör dönüşü yok sayılır)', () {
      expect(
        rotationToUpright(
          const JpegInfo(width: 640, height: 480, exifOrientation: 6),
          expectPortrait: true,
          sensorRotation: 0,
        ),
        90,
      );
      expect(
        rotationToUpright(
          const JpegInfo(width: 480, height: 640, exifOrientation: 1),
          expectPortrait: true,
          sensorRotation: 90,
        ),
        0,
      );
    });

    test(
      'EXIF yok, dikey bekleniyor, kare yatay: ham sensör karesi döndürülür',
      () {
        expect(
          rotationToUpright(
            landscape,
            expectPortrait: true,
            sensorRotation: 90,
          ),
          90,
        );
      },
    );

    test('EXIF yok ve kare zaten dikey: dönüş yok', () {
      expect(
        rotationToUpright(
          const JpegInfo(width: 480, height: 640),
          expectPortrait: true,
          sensorRotation: 90,
        ),
        0,
      );
    });

    test('yatay bekleniyorsa dönüş yok', () {
      expect(
        rotationToUpright(landscape, expectPortrait: false, sensorRotation: 90),
        0,
      );
    });
  });
}
