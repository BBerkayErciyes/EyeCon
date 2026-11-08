import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

/// Ultralytics LiteRT dışa aktarımının `.tflite` dosyasının SONUNA eklediği
/// `metadata.json` (zip-tolerant FlatBuffer) içeriğinden okunanlar.
class TfliteMetadata {
  final String? version;

  /// Model giriş boyutu (kare ise tek sayı; yoksa null).
  final int? inputSize;
  final int classes;
  final bool? end2end;

  /// Dışa aktarma argümanlarından: `quantize` (8, w8a32...) ve kalibrasyon `data`.
  final String? quantize;
  final String? calibrationData;

  const TfliteMetadata({
    this.version,
    this.inputSize,
    this.classes = 0,
    this.end2end,
    this.quantize,
    this.calibrationData,
  });

  /// "640x640" gibi; bilinmiyorsa null.
  String? get inputLabel =>
      inputSize == null ? null : '${inputSize}x$inputSize';

  /// Kullanıcıya kısa özet: "int8 · kalibrasyon coco8.yaml · v8.4.183".
  String get summary {
    final parts = [
      switch (quantize) {
        null => 'float32',
        '8' => 'int8',
        final q => q,
      },
      if (calibrationData != null)
        'kalibrasyon ${calibrationData!.split('/').last}',
      if (version != null) 'v$version',
    ];

    return parts.join(' · ');
  }

  /// Dosya baytlarından metadata'yı okur; yoksa/bozuksa null (hata fırlatmaz).
  static TfliteMetadata? parse(Uint8List bytes) {
    try {
      final json = _readMetadataJson(bytes);

      if (json == null) return null;

      final map = jsonDecode(json);

      if (map is! Map) return null;

      final imgsz = map['imgsz'];
      final args = map['args'];
      final names = map['names'];

      return TfliteMetadata(
        version: map['version'] as String?,
        inputSize:
            imgsz is List &&
                imgsz.isNotEmpty &&
                imgsz.every((e) => e == imgsz.first)
            ? (imgsz.first as num).toInt()
            : null,
        classes: names is Map ? names.length : 0,
        end2end: map['end2end'] as bool?,
        quantize: args is Map && args['quantize'] != null
            ? '${args['quantize']}'
            : null,
        calibrationData: args is Map && args['data'] != null
            ? '${args['data']}'
            : null,
      );
    } catch (_) {
      return null;
    }
  }

  /// `.tflite`'a eklenen zip'ten `metadata.json`'u çıkarır. Python `zipfile` bir
  /// dosyanın sonuna eklediğinde ofsetler eklenen zip'in başına göredir; okuyucu
  /// `concat` payını EOCD konumundan hesaplar (aynı yöntem burada).
  static String? _readMetadataJson(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final length = bytes.length;

    // EOCD (0x06054b50), sondan geriye (yorum alanı en çok 65535 bayt).
    var eocd = -1;

    for (var i = length - 22; i >= 0 && i >= length - 22 - 65535; i--) {
      if (data.getUint32(i, Endian.little) == 0x06054b50) {
        eocd = i;
        break;
      }
    }

    if (eocd < 0) return null;

    final entries = data.getUint16(eocd + 10, Endian.little);
    final centralSize = data.getUint32(eocd + 12, Endian.little);
    final centralOffset = data.getUint32(eocd + 16, Endian.little);
    final concat = eocd - centralSize - centralOffset;
    var pos = centralOffset + concat;

    for (var n = 0; n < entries; n++) {
      if (pos < 0 ||
          pos + 46 > length ||
          data.getUint32(pos, Endian.little) != 0x02014b50) {
        return null;
      }

      final method = data.getUint16(pos + 10, Endian.little);
      final compressed = data.getUint32(pos + 20, Endian.little);
      final nameLength = data.getUint16(pos + 28, Endian.little);
      final extraLength = data.getUint16(pos + 30, Endian.little);
      final commentLength = data.getUint16(pos + 32, Endian.little);
      final localOffset = data.getUint32(pos + 42, Endian.little);
      final name = utf8.decode(bytes.sublist(pos + 46, pos + 46 + nameLength));

      if (name == 'metadata.json') {
        final local = localOffset + concat;

        if (data.getUint32(local, Endian.little) != 0x04034b50) return null;

        final start =
            local +
            30 +
            data.getUint16(local + 26, Endian.little) +
            data.getUint16(local + 28, Endian.little);
        final raw = bytes.sublist(start, start + compressed);
        final text = method == 0
            ? raw
            : method == 8
            ? ZLibCodec(raw: true).decode(raw)
            : null;

        return text == null ? null : utf8.decode(text);
      }

      pos += 46 + nameLength + extraLength + commentLength;
    }

    return null;
  }
}
