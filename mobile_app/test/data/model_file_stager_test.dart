import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mobile_app/data/vision/model_file_stager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late Directory staging;
  late Directory legacy;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('stager_test');
    staging = Directory(p.join(root.path, 'support', 'eyecon_models'));
    legacy = Directory(p.join(root.path, 'documents'))
      ..createSync(recursive: true);
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  ModelFileStager stagerFor(Map<String, Uint8List> assets) {
    return ModelFileStager(
      stagingDirectory: () async => staging,
      legacyDirectory: () async => legacy,
      loadAsset: (path) async =>
          assets[path] ?? (throw StateError('asset yok: $path')),
    );
  }

  Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

  group('aynı adlı iki dosya karışmaz (eklenti dosya adıyla önbellekliyordu)', () {
    const defaultAsset = 'assets/models/yolo26n_int8.tflite';
    const variantAsset = 'assets/models/variants/yolo26n_int8.tflite';

    test('farklı klasör + aynı ad -> farklı dosya yolu ve içerik', () async {
      final stager = stagerFor({
        defaultAsset: bytes('varsayilan model (coco8, 8 goruntu)'),
        variantAsset: bytes('varyant model (300+ goruntu)'),
      });

      final first = await stager.stage(defaultAsset);
      final second = await stager.stage(variantAsset);

      expect(first.filePath, isNot(second.filePath));
      expect(first.sha256, isNot(second.sha256));
      expect(
        File(first.filePath).readAsStringSync(),
        'varsayilan model (coco8, 8 goruntu)',
      );
      expect(
        File(second.filePath).readAsStringSync(),
        'varyant model (300+ goruntu)',
      );
      expect(first.name, 'yolo26n_int8');
      expect(second.name, 'variants/yolo26n_int8');
    });

    test(
      'eklentiye verilen yol mutlaktır: eklentinin assets/ önbellek dalına girmez',
      () async {
        final loaded = await stagerFor({
          defaultAsset: bytes('x'),
        }).stage(defaultAsset);

        expect(p.isAbsolute(loaded.filePath), isTrue);
        expect(loaded.filePath.startsWith('assets/'), isFalse);
        expect(loaded.filePath, startsWith(staging.path));
      },
    );

    test(
      'dosya adı sha256 içerir: ad+uzunluk anahtarlı GPU önbelleği de karışmaz',
      () async {
        // Aynı ad ve AYNI uzunluk, farklı içerik.
        final stager = stagerFor({
          defaultAsset: bytes('AAAA'),
          variantAsset: bytes('BBBB'),
        });

        final first = await stager.stage(defaultAsset);
        final second = await stager.stage(variantAsset);

        expect(first.sizeBytes, second.sizeBytes);
        expect(p.basename(first.filePath), isNot(p.basename(second.filePath)));
        expect(
          p.basename(first.filePath),
          contains(first.sha256.substring(0, 16)),
        );
      },
    );

    test(
      'gerçek dosyalar: eski varsayılan (arşiv, coco8) ve variants/yolo26n_int8 farklı sha256 ve yol',
      () async {
        // Eski varsayılan artık pakette değil; arşiv kopyası aynı adla (başka klasör) yüklenir.
        const archived = '../ai_vision_models/weights/yolo26n_int8.tflite';
        final disk = {defaultAsset: archived, variantAsset: variantAsset};

        if (!disk.values.every((f) => File(f).existsSync())) {
          markTestSkipped('model dosyaları bu ortamda yok');
          return;
        }

        final stager = ModelFileStager(
          stagingDirectory: () async => staging,
          loadAsset: (path) async => File(disk[path]!).readAsBytes(),
        );
        final first = await stager.stage(defaultAsset);
        final second = await stager.stage(variantAsset);

        expect(first.sha256, isNot(second.sha256));
        expect(first.filePath, isNot(second.filePath));
        expect(first.sizeBytes, File(archived).lengthSync());
        expect(second.sizeBytes, File(variantAsset).lengthSync());
        expect(
          File(first.filePath).readAsBytesSync(),
          File(archived).readAsBytesSync(),
        );
        expect(
          File(second.filePath).readAsBytesSync(),
          File(variantAsset).readAsBytesSync(),
        );
        expect(
          second.calibration,
          isNot(first.calibration),
          reason: 'iki dosyanın gömülü kalibrasyon verisi farklı',
        );
        expect(first.exporterVersion, isNotNull);
        expect(second.exporterVersion, isNotNull);
      },
    );
  });

  group('kimlik', () {
    test('sha256 ve boyut dosyanın baytlarından hesaplanır', () async {
      final data = bytes('kimlik testi');
      final loaded = await stagerFor({
        'assets/models/a.tflite': data,
      }).stage('assets/models/a.tflite');

      expect(loaded.sha256, sha256.convert(data).toString());
      expect(loaded.sizeBytes, data.length);
      expect(loaded.shortSha, loaded.sha256.substring(0, 12));
      expect(loaded.describe(), contains('sha256=${loaded.sha256}'));
      expect(loaded.describe(), contains('boyut=${data.length} B'));
      expect(loaded.describe(), contains('asset=assets/models/a.tflite'));
      expect(
        loaded.describe(),
        contains('kalibrasyon=yok'),
        reason: 'metadata yoksa açıkça yok',
      );
    });

    test(
      'ikinci yükleme hazır dosyayı yeniden kullanır, aynı yolu verir',
      () async {
        final stager = stagerFor({'assets/models/a.tflite': bytes('icerik')});

        final first = await stager.stage('assets/models/a.tflite');
        final second = await stager.stage('assets/models/a.tflite');

        expect(first.reusedFile, isFalse);
        expect(second.reusedFile, isTrue);
        expect(second.filePath, first.filePath);
      },
    );

    test('yarım/bozuk kalan dosya (boyut uyuşmaz) yeniden yazılır', () async {
      final data = bytes('tam icerik');
      final stager = stagerFor({'assets/models/a.tflite': data});
      final first = await stager.stage('assets/models/a.tflite');

      File(first.filePath).writeAsBytesSync(data.sublist(0, 3));

      final second = await stager.stage('assets/models/a.tflite');

      expect(second.reusedFile, isFalse);
      expect(File(second.filePath).readAsBytesSync(), data);
    });

    test(
      'uygulama güncellenip dosya içeriği değişirse yeni içerik yüklenir (eski sonsuza dek kalmaz)',
      () async {
        final oldBuild = await stagerFor({
          'assets/models/a.tflite': bytes('eski'),
        }).stage('assets/models/a.tflite');
        final newBuild = await stagerFor({
          'assets/models/a.tflite': bytes('yeni!'),
        }).stage('assets/models/a.tflite');

        expect(newBuild.filePath, isNot(oldBuild.filePath));
        expect(File(newBuild.filePath).readAsStringSync(), 'yeni!');
      },
    );

    test('geçici dosya kalmaz', () async {
      await stagerFor({
        'assets/models/a.tflite': bytes('x'),
      }).stage('assets/models/a.tflite');

      expect(
        staging.listSync().whereType<File>().where(
          (f) => f.path.endsWith('.tmp'),
        ),
        isEmpty,
      );
    });
  });

  test('eklentinin eski documents/<ad>.tflite kopyası silinir', () async {
    final stale = File(p.join(legacy.path, 'a.tflite'))
      ..writeAsStringSync('eski eklenti kopyasi');
    final other = File(p.join(legacy.path, 'baska.txt'))
      ..writeAsStringSync('dokunma');

    await stagerFor({
      'assets/models/variants/a.tflite': bytes('x'),
    }).stage('assets/models/variants/a.tflite');

    expect(stale.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });

  test(
    'asset okunamazsa hata fırlatılır (sessizce başka dosya verilmez)',
    () async {
      expect(
        stagerFor({}).stage('assets/models/yok.tflite'),
        throwsA(isA<StateError>()),
      );
    },
  );
}
