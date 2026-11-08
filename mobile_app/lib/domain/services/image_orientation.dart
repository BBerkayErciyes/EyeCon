import 'dart:typed_data';

/// JPEG başlığından okunanlar. `exifOrientation` EXIF yön etiketidir (1..8);
/// etiket yoksa null.
class JpegInfo {
  final int width;
  final int height;
  final int? exifOrientation;

  const JpegInfo({
    required this.width,
    required this.height,
    this.exifOrientation,
  });

  @override
  String toString() =>
      'JpegInfo(${width}x$height, exif=${exifOrientation ?? '-'})';
}

/// JPEG'in SOF (boyut) ve EXIF yön bilgisini okur; JPEG değilse ya da bozuksa
/// null döner. Görüntüyü çözmez, bu yüzden her kare için ucuzdur.
///
/// Neden gerekli: `ultralytics_yolo` baytları `BitmapFactory.decodeByteArray`
/// ile çözer ve EXIF'i yok sayar; kare yalnızca EXIF ile "dik" ise model yan
/// yatmış görüntü görür.
JpegInfo? readJpegInfo(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;

  int? exif;
  var i = 2;

  while (i + 4 <= bytes.length) {
    if (bytes[i] != 0xFF) return null;

    final marker = bytes[i + 1];

    // Dolgu baytları ve parametresiz işaretler.
    if (marker == 0xFF) {
      i++;
      continue;
    }

    if (marker == 0xD8 ||
        (marker >= 0xD0 && marker <= 0xD7) ||
        marker == 0x01) {
      i += 2;
      continue;
    }

    if (marker == 0xD9 || marker == 0xDA) return null;

    final length = (bytes[i + 2] << 8) | bytes[i + 3];

    if (length < 2 || i + 2 + length > bytes.length) return null;

    final body = i + 4;

    if (marker == 0xE1) exif ??= _exifOrientation(bytes, body, i + 2 + length);

    final isSof =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;

    if (isSof) {
      if (length < 8) return null;

      return JpegInfo(
        height: (bytes[body + 1] << 8) | bytes[body + 2],
        width: (bytes[body + 3] << 8) | bytes[body + 4],
        exifOrientation: exif,
      );
    }

    i += 2 + length;
  }

  return null;
}

int? _exifOrientation(Uint8List b, int start, int end) {
  // "Exif\0\0" + TIFF başlığı.
  if (end - start < 14) return null;

  const magic = [0x45, 0x78, 0x69, 0x66, 0, 0];

  for (var k = 0; k < magic.length; k++) {
    if (b[start + k] != magic[k]) return null;
  }

  final tiff = start + 6;
  final little = b[tiff] == 0x49 && b[tiff + 1] == 0x49;

  if (!little && !(b[tiff] == 0x4D && b[tiff + 1] == 0x4D)) return null;

  int u16(int o) => little ? b[o] | (b[o + 1] << 8) : (b[o] << 8) | b[o + 1];
  int u32(int o) => little
      ? b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)
      : (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

  final ifd = tiff + u32(tiff + 4);

  if (ifd + 2 > end) return null;

  final count = u16(ifd);

  for (var n = 0; n < count; n++) {
    final entry = ifd + 2 + n * 12;

    if (entry + 12 > end) return null;

    if (u16(entry) == 0x0112) {
      final value = u16(entry + 8);

      return value >= 1 && value <= 8 ? value : null;
    }
  }

  return null;
}

/// EXIF yön etiketini, depolanan pikselleri dik hale getirmek için gereken
/// saat yönündeki dönüşe (0/90/180/270) çevirir. Aynalı değerler (2, 4, 5, 7)
/// arka kamerada üretilmez; yalnızca dönüş bileşenleri uygulanır.
int rotationForExif(int orientation) {
  switch (orientation) {
    case 3:
    case 4:
      return 180;
    case 6:
    case 5:
      return 90;
    case 8:
    case 7:
      return 270;
    default:
      return 0;
  }
}

/// Kamera sensörünün ham karesini ekranda dik göstermek için gereken saat
/// yönündeki dönüş (Android `CameraX/Camera2` rehberindeki formül).
///
/// [sensorOrientation]: `CameraDescription.sensorOrientation` (telefonlarda
/// genelde 90). [deviceDegrees]: cihazın doğal dikey yönüne göre saat yönündeki
/// dönüşü (dikey = 0, yatay sol = 90).
int sensorRotationToUpright({
  required int sensorOrientation,
  required int deviceDegrees,
  bool frontFacing = false,
}) {
  final sign = frontFacing ? 1 : -1;

  return ((sensorOrientation + sign * deviceDegrees) % 360 + 360) % 360;
}

/// Bir JPEG'i dik hale getirmek için uygulanacak saat yönündeki dönüş.
///
/// 1. EXIF etiketi varsa o kesindir (eklentiler dönüşü böyle iletir).
/// 2. Etiket yoksa ama kare dikey bekleniyorken yatay çıktıysa, ham sensör
///    karesidir: [sensorRotation] uygulanır.
/// 3. Diğer durumlarda dönüş yoktur.
int rotationToUpright(
  JpegInfo info, {
  required bool expectPortrait,
  required int sensorRotation,
}) {
  final exif = info.exifOrientation;

  if (exif != null) return rotationForExif(exif);

  if (expectPortrait && info.width > info.height) return sensorRotation;

  return 0;
}

/// Saat yönünde [degrees] döndürülmüş görüntünün boyutu.
({int width, int height}) rotatedSize(int width, int height, int degrees) {
  return degrees % 180 == 0
      ? (width: width, height: height)
      : (width: height, height: width);
}
