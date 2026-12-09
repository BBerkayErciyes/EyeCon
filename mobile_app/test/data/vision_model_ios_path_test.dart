import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/vision/model_file_stager.dart';
import 'package:mobile_app/data/vision/vision_config.dart';
import 'package:mobile_app/data/vision/vision_model_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int stagedAssets;
  late Directory staging;

  VisionModelManager makeManager({
    required bool isIOS,
    VisionConfig config = const VisionConfig(),
  }) {
    return VisionModelManager(
      config: config,
      isIOS: isIOS,
      stager: ModelFileStager(
        stagingDirectory: () async => staging,
        loadAsset: (path) async {
          stagedAssets++;

          return Uint8List.fromList([1, 2, 3]);
        },
      ),
    );
  }

  setUp(() {
    stagedAssets = 0;
    staging = Directory.systemTemp.createTempSync('eyecon_ios_path_test');
  });

  tearDown(() {
    staging.deleteSync(recursive: true);
  });

  test('Android: model asset dosyaya kopyalanır (stager çalışır)', () async {
    final manager = makeManager(isIOS: false);

    await manager.initialize().catchError((_) {});

    expect(stagedAssets, 1);
    expect(manager.loadedModel, isNotNull);
  });

  test('iOS: asset→dosya kopyası ATLANIR, stager hiç çağrılmaz', () async {
    final manager = makeManager(isIOS: true);

    await manager.initialize().catchError((_) {});

    expect(stagedAssets, 0);
    expect(manager.loadedModel, isNull);
    expect(staging.listSync(), isEmpty);
  });

  test('iOS: .tflite yolu .mlpackage.zip asset yoluna çevrilir', () {
    expect(
      VisionModelManager.iosPluginPathFor(
        'assets/models/variants/yolo26n_w8a32.tflite',
      ),
      'assets/models/ios/yolo26n.mlpackage.zip',
    );
  });

  test('iOS: zaten .mlpackage.zip olan yol aynen geçer', () {
    expect(
      VisionModelManager.iosPluginPathFor('assets/models/ios/x.mlpackage.zip'),
      'assets/models/ios/x.mlpackage.zip',
    );
  });
}
