import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/vision/model_file_stager.dart';
import 'package:mobile_app/data/vision/vision_model_manager.dart';

void main() {
  late DateTime now;
  late int loadAttempts;
  late VisionModelManager manager;
  final jpeg = Uint8List.fromList([1, 2, 3]);

  setUp(() {
    now = DateTime(2026, 11, 17, 12);
    loadAttempts = 0;
    manager = VisionModelManager(
      clock: () => now,
      stager: ModelFileStager(
        stagingDirectory: () async => Directory.systemTemp,
        loadAsset: (path) async {
          loadAttempts++;

          throw StateError('model yok');
        },
      ),
    );
  });

  Future<Object?> detectError() async {
    try {
      await manager.detect(jpeg);
    } catch (error) {
      return error;
    }

    return null;
  }

  test(
    'başarısız yüklemeden sonra her kare yeniden yüklemeyi denemez',
    () async {
      expect(await detectError(), isStateError);
      expect(loadAttempts, 1);

      for (var frame = 0; frame < 20; frame++) {
        now = now.add(const Duration(milliseconds: 600));

        // Same error, no new load.
        expect(await detectError(), isStateError);
      }

      expect(loadAttempts, 1);
    },
  );

  test('30 sn dolunca TEK yeni deneme yapılır', () async {
    await detectError();

    now = now.add(kModelRetryInterval - const Duration(milliseconds: 1));
    await detectError();

    expect(loadAttempts, 1);

    now = now.add(const Duration(milliseconds: 1));
    await detectError();
    await detectError();

    expect(loadAttempts, 2);
  });

  test('açık initialize() (Başlat) süre dolmadan da dener', () async {
    await detectError();

    await expectLater(manager.initialize(), throwsStateError);

    expect(loadAttempts, 2);
  });

  test('meşgul kilidi hata sonrası açılır', () async {
    await detectError();

    expect(manager.isBusy, isFalse);
  });
}
