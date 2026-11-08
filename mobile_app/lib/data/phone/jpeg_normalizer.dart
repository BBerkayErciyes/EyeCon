import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../domain/services/image_orientation.dart';

/// Dik hale getirilmiş kare. `rotatedBy` 0 ise [bytes] girdiyle aynıdır.
class UprightJpeg {
  final Uint8List bytes;

  /// Dik karenin boyutu; JPEG okunamadıysa 0.
  final int width;
  final int height;

  final int rotatedBy;
  final int? exifOrientation;

  const UprightJpeg({
    required this.bytes,
    required this.width,
    required this.height,
    this.rotatedBy = 0,
    this.exifOrientation,
  });
}

typedef FrameNormalizer = Future<UprightJpeg> Function(Uint8List jpeg);

/// Kareyi YOLO ve ML Kit'e girmeden önce piksel olarak dik hale getirir; EXIF
/// etiketi temizlenir, böylece sonraki tüm tüketiciler aynı görüntüyü görür.
/// Dönüş gerekmiyorsa baytlara dokunulmaz (ek maliyet yok).
FrameNormalizer jpegNormalizer({
  required int sensorRotation,
  bool expectPortrait = true,
}) {
  return (jpeg) async {
    final info = readJpegInfo(jpeg);

    if (info == null) {
      return UprightJpeg(bytes: jpeg, width: 0, height: 0);
    }

    final degrees = rotationToUpright(
      info,
      expectPortrait: expectPortrait,
      sensorRotation: sensorRotation,
    );
    final size = rotatedSize(info.width, info.height, degrees);

    if (degrees == 0) {
      return UprightJpeg(
        bytes: jpeg,
        width: size.width,
        height: size.height,
        exifOrientation: info.exifOrientation,
      );
    }

    final rotated = await compute(rotateJpeg, (
      jpeg,
      degrees,
      info.exifOrientation != null,
    ));

    return UprightJpeg(
      bytes: rotated,
      width: size.width,
      height: size.height,
      rotatedBy: degrees,
      exifOrientation: info.exifOrientation,
    );
  };
}

/// Dik, EXIF'siz JPEG üretir (izolatta çalıştırılır).
///
/// `image` paketinin `decodeJpg`'si EXIF yönünü kendisi uygular (doğrulandı:
/// EXIF=6'lı 64x32 kare 32x64 çözülür). Bu yüzden EXIF varsa yeniden
/// döndürülmez (çift döndürme olurdu); yalnızca EXIF olmayan ham sensör
/// karesine [degrees] uygulanır.
Uint8List rotateJpeg((Uint8List, int, bool) args) {
  final (bytes, degrees, hadExif) = args;
  final decoded = img.decodeJpg(bytes);

  if (decoded == null) return bytes;

  final upright = hadExif ? decoded : img.copyRotate(decoded, angle: degrees);

  upright.exif = img.ExifData();

  return Uint8List.fromList(img.encodeJpg(upright, quality: 90));
}
