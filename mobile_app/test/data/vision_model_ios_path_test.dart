import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/vision/model_file_stager.dart';
import 'package:mobile_app/data/vision/vision_config.dart';
import 'package:mobile_app/data/vision/vision_model_manager.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int stagedAssets;
  late Directory staging;

  VisionModelManager makeManager({
    required bool isIOS,
    VisionConfig config = const VisionConfig(),
    Future<bool> Function(String assetPath)? assetExists,
    void Function(String line)? log,
  }) {
    return VisionModelManager(
      config: config,
      isIOS: isIOS,
      assetExists: assetExists,
      log: log,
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

  const eyeconIos = 'assets/models/ios/yolo26n_eyecon89_try4.mlpackage.zip';
  const eyeconTflite =
      'assets/models/variants/yolo26n_eyecon89_w8a32_try4.tflite';

  test('iOS: profilin kendi zip yolu kullanılır (pakette varsa)', () {
    expect(
      VisionModelManager.iosPluginPathFor(
        eyeconTflite,
        profileIosPath: eyeconIos,
      ),
      eyeconIos,
    );
  });

  test('iOS: profilin zip yolu pakette yoksa baseline kullanılır', () {
    expect(
      VisionModelManager.iosPluginPathFor(
        eyeconTflite,
        profileIosPath: eyeconIos,
        profileBundled: false,
      ),
      VisionConfig.iosModelPath,
    );
  });

  test(
    'VisionConfig.fromPolicy: yalnız eyecon89 ailesi bir iOS profil yolu taşır',
    () {
      final policy = DetectionPolicy.fromJsonString(
        File('assets/config/detection_policy.json').readAsStringSync(),
      );

      for (final profile in ModelProfile.values) {
        final config = VisionConfig.fromPolicy(policy, profile);

        expect(config.iosProfileModelPath, switch (profile) {
          ModelProfile.eyecon89 => eyeconIos,
          ModelProfile.eyecon89Try6 =>
            'assets/models/ios/yolo26n_eyecon89_try6.mlpackage.zip',
          ModelProfile.eyecon89Try7 =>
            'assets/models/ios/yolo26n_eyecon89_try7.mlpackage.zip',
          _ => isNull,
        }, reason: '$profile');
      }

      // A developer variant picks the iOS model of the file, not of the profile.
      expect(
        VisionConfig.fromPolicy(
          policy,
          ModelProfile.eyecon89,
          variantFile: 'yolo26n_w8a32.tflite',
        ).iosProfileModelPath,
        isNull,
      );
      expect(
        VisionConfig.fromPolicy(
          policy,
          ModelProfile.balanced,
          variantFile: 'yolo26n_eyecon89_w8a32_try4.tflite',
        ).iosProfileModelPath,
        eyeconIos,
      );
    },
  );

  test(
    'iOS: zip pakette yoksa çökmez, baseline için açık bir günlük satırı yazılır',
    () async {
      final logs = <String>[];
      final checked = <String>[];
      final manager = makeManager(
        isIOS: true,
        config: const VisionConfig(
          modelPath: eyeconTflite,
          iosProfileModelPath: eyeconIos,
        ),
        assetExists: (path) async {
          checked.add(path);

          return false;
        },
        log: logs.add,
      );

      // The plugin load itself fails in a unit test; only the path choice matters.
      await manager.initialize().catchError((_) {});

      expect(checked, [eyeconIos]);
      expect(stagedAssets, 0);
      expect(
        logs.where((l) => l.startsWith('[MODEL] iOS:')).single,
        '[MODEL] iOS: profil modeli pakette yok '
        '(yolo26n_eyecon89_try4.mlpackage.zip), baseline kullanılıyor: '
        'yolo26n.mlpackage.zip',
      );
    },
  );

  test('iOS: zip paketteyse fallback günlüğü yazılmaz', () async {
    final logs = <String>[];
    final manager = makeManager(
      isIOS: true,
      config: const VisionConfig(
        modelPath: eyeconTflite,
        iosProfileModelPath: eyeconIos,
      ),
      assetExists: (path) async => true,
      log: logs.add,
    );

    await manager.initialize().catchError((_) {});

    expect(logs.where((l) => l.startsWith('[MODEL] iOS:')), isEmpty);
  });

  test('Android: iOS zip denetimi hiç yapılmaz', () async {
    var checks = 0;
    final manager = makeManager(
      isIOS: false,
      config: const VisionConfig(
        modelPath: eyeconTflite,
        iosProfileModelPath: eyeconIos,
      ),
      assetExists: (path) async {
        checks++;

        return false;
      },
    );

    await manager.initialize().catchError((_) {});

    expect(checks, 0);
    expect(stagedAssets, 1);
  });
}
