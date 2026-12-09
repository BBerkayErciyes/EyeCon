import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/vision/tflite_metadata.dart';

/// Önüne rastgele bir "FlatBuffer" öneki konmuş, tek girişli (saklı, sıkıştırmasız)
/// zip kurar; ofsetler Python zipfile'ın eklediği gibi zip'in başına göredir.
Uint8List storedZipAfter(Uint8List prefix, String name, List<int> content) {
  final nameBytes = utf8.encode(name);
  final local = BytesBuilder()
    ..add(_u32(0x04034b50))
    ..add(_u16(20))
    ..add(_u16(0))
    ..add(_u16(0)) // yöntem: saklı
    ..add(_u16(0))
    ..add(_u16(0))
    ..add(_u32(0))
    ..add(_u32(content.length))
    ..add(_u32(content.length))
    ..add(_u16(nameBytes.length))
    ..add(_u16(0))
    ..add(nameBytes)
    ..add(content);
  final central = BytesBuilder()
    ..add(_u32(0x02014b50))
    ..add(_u16(20))
    ..add(_u16(20))
    ..add(_u16(0))
    ..add(_u16(0)) // yöntem: saklı
    ..add(_u16(0))
    ..add(_u16(0))
    ..add(_u32(0))
    ..add(_u32(content.length))
    ..add(_u32(content.length))
    ..add(_u16(nameBytes.length))
    ..add(_u16(0))
    ..add(_u16(0))
    ..add(_u16(0))
    ..add(_u16(0))
    ..add(_u32(0))
    ..add(_u32(0)) // yerel başlık ofseti (zip başına göre)
    ..add(nameBytes);
  final localBytes = local.toBytes();
  final centralBytes = central.toBytes();
  final eocd = BytesBuilder()
    ..add(_u32(0x06054b50))
    ..add(_u16(0))
    ..add(_u16(0))
    ..add(_u16(1))
    ..add(_u16(1))
    ..add(_u32(centralBytes.length))
    ..add(_u32(localBytes.length)) // merkezi dizin ofseti (zip başına göre)
    ..add(_u16(0));

  return Uint8List.fromList([
    ...prefix,
    ...localBytes,
    ...centralBytes,
    ...eocd.toBytes(),
  ]);
}

List<int> _u16(int v) => [v & 0xff, (v >> 8) & 0xff];

List<int> _u32(int v) => [
  v & 0xff,
  (v >> 8) & 0xff,
  (v >> 16) & 0xff,
  (v >> 24) & 0xff,
];

final _eyecon89File = File(
  'assets/models/variants/yolo26n_eyecon89_w8a32_try2.tflite',
);

void main() {
  final prefix = Uint8List.fromList(List.generate(5000, (i) => i % 251));

  group('TfliteMetadata.parse', () {
    test(
      'saklı zip girişinden alanları okur (başa eklenmiş zip ofset payı dahil)',
      () {
        final json = jsonEncode({
          'version': '8.4.183',
          'imgsz': [640, 640],
          'names': {'0': 'person', '1': 'bicycle'},
          'end2end': false,
          'args': {'data': 'calib.yaml', 'quantize': 8},
        });
        final meta = TfliteMetadata.parse(
          storedZipAfter(prefix, 'metadata.json', utf8.encode(json)),
        )!;

        expect(meta.version, '8.4.183');
        expect(meta.inputSize, 640);
        expect(meta.inputLabel, '640x640');
        expect(meta.classes, 2);
        expect(meta.end2end, isFalse);
        expect(meta.quantize, '8');
        expect(meta.calibrationData, 'calib.yaml');
        expect(meta.summary, 'int8 · kalibrasyon calib.yaml · v8.4.183');
      },
    );

    test('kalibrasyon yolunun yalnızca dosya adı özette görünür', () {
      final meta = TfliteMetadata.parse(
        storedZipAfter(
          prefix,
          'metadata.json',
          utf8.encode(
            '{"args":{"quantize":8,"data":"/content/calib/calib.yaml"}}',
          ),
        ),
      )!;

      expect(meta.calibrationData, '/content/calib/calib.yaml');
      expect(meta.summary, 'int8 · kalibrasyon calib.yaml');
    });

    test('quantize yoksa float32; w8a32 olduğu gibi yazılır', () {
      final f32 = TfliteMetadata.parse(
        storedZipAfter(
          prefix,
          'metadata.json',
          utf8.encode('{"imgsz":[640,640],"names":{}}'),
        ),
      )!;
      final w8 = TfliteMetadata.parse(
        storedZipAfter(
          prefix,
          'metadata.json',
          utf8.encode('{"args":{"quantize":"w8a32"}}'),
        ),
      )!;

      expect(f32.summary, 'float32');
      expect(w8.summary, 'w8a32');
      expect(w8.inputSize, isNull);
      expect(w8.inputLabel, isNull);
    });

    test('kare olmayan imgsz için giriş boyutu bilinmiyor sayılır', () {
      final meta = TfliteMetadata.parse(
        storedZipAfter(
          prefix,
          'metadata.json',
          utf8.encode('{"imgsz":[640,480]}'),
        ),
      )!;

      expect(meta.inputSize, isNull);
    });

    test('metadata.json olmayan zip, zip olmayan ve kesik veri null döner', () {
      expect(
        TfliteMetadata.parse(
          storedZipAfter(prefix, 'baska.txt', utf8.encode('{}')),
        ),
        isNull,
      );
      expect(TfliteMetadata.parse(prefix), isNull);
      expect(TfliteMetadata.parse(Uint8List(0)), isNull);
      expect(TfliteMetadata.parse(Uint8List(10)), isNull);

      final good = storedZipAfter(
        prefix,
        'metadata.json',
        utf8.encode('{"version":"1"}'),
      );

      expect(TfliteMetadata.parse(good.sublist(0, good.length - 5)), isNull);
    });

    test('JSON olmayan içerik null döner', () {
      expect(
        TfliteMetadata.parse(
          storedZipAfter(prefix, 'metadata.json', utf8.encode('bozuk{')),
        ),
        isNull,
      );
    });
  });

  group(
    'gerçek model dosyaları (deflate sıkıştırmalı, Python zipfile ile eklenmiş)',
    () {
      test(
        'arşivlenmiş eski varsayılan (ai_vision_models/weights): 640, 80 sınıf, int8, coco8 kalibrasyonu',
        () {
          final bytes = File(
            '../ai_vision_models/weights/yolo26n_int8.tflite',
          ).readAsBytesSync();
          final meta = TfliteMetadata.parse(bytes)!;

          expect(meta.inputSize, 640);
          expect(meta.classes, 80);
          expect(meta.end2end, isFalse);
          expect(meta.quantize, '8');
          expect(meta.calibrationData, 'coco8.yaml');
          expect(meta.version, '8.4.183');
        },
      );

      test(
        'fast profili (variants/yolo26n_int8): coco8 DEĞİL, 300+ görüntülük kalibrasyon',
        () {
          final meta = TfliteMetadata.parse(
            File(
              'assets/models/variants/yolo26n_int8.tflite',
            ).readAsBytesSync(),
          )!;

          expect(meta.inputSize, 640);
          expect(meta.quantize, '8');
          expect(meta.calibrationData, isNot('coco8.yaml'));
          expect(meta.calibrationData, isNotNull);
        },
      );

      test('variants/ klasöründeki dosyalar (varsa) okunur', () {
        final dir = Directory('assets/models/variants');
        final files = dir.existsSync()
            ? dir
                  .listSync()
                  .whereType<File>()
                  .where((f) => f.path.endsWith('.tflite'))
                  .toList()
            : <File>[];

        for (final file in files) {
          final meta = TfliteMetadata.parse(file.readAsBytesSync());

          expect(meta, isNotNull, reason: file.path);
          expect(meta!.inputSize, 640, reason: file.path);
          // COCO files carry 80 names; the EyeCon model adds 9 (80 + 9).
          expect(
            meta.classes,
            file.path.contains('eyecon89') ? 89 : 80,
            reason: file.path,
          );
        }
      });

      test(
        'EyeCon 89 sınıflı varyant (yerel kopya varsa): 640, 89 sınıf, w8a32, end2end=false',
        () {
          final meta = TfliteMetadata.parse(_eyecon89File.readAsBytesSync())!;

          expect(meta.inputSize, 640);
          expect(meta.classes, 89);
          expect(meta.end2end, isFalse);
          expect(meta.quantize, 'w8a32');
          expect(meta.version, '8.4.183');
        },
        skip: _eyecon89File.existsSync()
            ? false
            : 'model file is a local, gitignored copy (not in the repo)',
      );
    },
  );
}
