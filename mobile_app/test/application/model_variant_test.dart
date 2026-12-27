import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/bench_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/bench/benchmark_controller.dart';
import 'package:mobile_app/application/bench/model_benchmark.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/data/db/app_database.dart';
import 'package:mobile_app/data/db/sqlite_repositories.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/vision/asset_model_variants.dart';
import 'package:mobile_app/data/vision/scaled_detector.dart';
import 'package:mobile_app/data/vision/tflite_metadata.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/object_detector_port.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FixedDetector implements ObjectDetectorPort {
  final List<Detection> detections;
  bool disposed = false;

  _FixedDetector(this.detections);

  @override
  String get name => 'fixed';

  @override
  bool get isBusy => false;

  @override
  Future<void> initialize() async {}

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async => DetectionResult(
    detections: detections,
    timings: const StageTimings(inference: Duration(milliseconds: 40)),
  );

  @override
  Future<void> dispose() async => disposed = true;
}

/// Yalnızca `AssetManifest.bin` ve gerçek dosya baytları döndüren paket.
class _Bundle extends AssetBundle {
  final Map<String, Uint8List> files;

  _Bundle(this.files);

  @override
  Future<ByteData> load(String key) async {
    if (key == 'AssetManifest.bin') {
      return const StandardMessageCodec().encodeMessage({
        for (final path in files.keys)
          path: [
            {'asset': path},
          ],
      })!;
    }

    final bytes = files[key];

    if (bytes == null) throw StateError('yok: $key');

    return ByteData.sublistView(bytes);
  }

  @override
  Future<T> loadStructuredData<T>(
    String key,
    Future<T> Function(String value) parser,
  ) async => parser(String.fromCharCodes(files[key]!));
}

Detection _det(String name, double confidence) => Detection(
  className: name,
  confidence: confidence,
  box: const BoundingBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.9),
);

void main() {
  // Ölçek MEKANİZMASINI sınamak için deneysel değerler (varsayılan ve JSON'da hepsi 1.0).
  const experimental = DetectionPolicy(
    confidenceScaleByModel: {
      'variants/yolo26n_int8': 1.15,
      'variants/yolo26s_int8': 1.08,
      'variants/yolo26n_w8a32': 1.0,
      'variants/yolo26s_w8a32': 1.0,
    },
  );

  group('DetectionPolicy: varyant yolu, ad ve güven ölçeği', () {
    const policy = DetectionPolicy.defaults;

    test(
      'varyant dosyası profilin modelinin yerine geçer; yoksa profil modeli',
      () {
        expect(
          policy.modelPathFor(ModelProfile.fast),
          'assets/models/variants/yolo26n_int8.tflite',
        );
        expect(
          policy.modelPathFor(
            ModelProfile.fast,
            variantFile: 'yolo26s_int8.tflite',
          ),
          'assets/models/variants/yolo26s_int8.tflite',
        );
        expect(
          policy.modelPathFor(ModelProfile.balanced, variantFile: ''),
          'assets/models/variants/yolo26n_w8a32.tflite',
          reason: 'boş ad = varyant yok',
        );
      },
    );

    test(
      'modelNameOf: assets/models/ altındaki yol, uzantısız (varsayılan ile varyant karışmaz)',
      () {
        expect(
          DetectionPolicy.modelNameOf(
            'assets/models/variants/yolo26s_int8.tflite',
          ),
          'variants/yolo26s_int8',
        );
        expect(
          DetectionPolicy.modelNameOf('assets/models/yolo26n_int8.tflite'),
          'yolo26n_int8',
        );
        expect(
          DetectionPolicy.modelNameOf(
            'assets/models/variants/yolo26n_int8.tflite',
          ),
          isNot(
            DetectionPolicy.modelNameOf('assets/models/yolo26n_int8.tflite'),
          ),
          reason: 'aynı dosya adı, farklı kalibrasyon',
        );
        expect(DetectionPolicy.modelNameOf('x.bin'), 'x.bin');
        expect(DetectionPolicy.modelNameOf('baska/yer/a.tflite'), 'a');
      },
    );

    test('ölçek varsayılan olarak KAPALI: her varyant için 1.0', () {
      expect(policy.confidenceScaleEnabled, isFalse);

      for (final name in policy.confidenceScaleByModel.keys) {
        expect(policy.confidenceScaleFor(name), 1.0, reason: name);
      }

      expect(policy.confidenceScaleFor('bilinmeyen'), 1.0);
    });

    test(
      'KARAR: anahtar açılsa bile varsayılan/JSON değerlerinin hepsi 1.0 (tek çarpan geçerli değil)',
      () {
        for (final name in policy.confidenceScaleByModel.keys) {
          expect(
            policy.confidenceScaleFor(name, enabled: true),
            1.0,
            reason: name,
          );
        }

        expect(
          policy.confidenceScaleFor('bilinmeyen', enabled: true),
          policy.defaultConfidenceScale,
        );
      },
    );

    test(
      'mekanizma: model anahtarına göre değer verilince uygulanır (deneysel politika)',
      () {
        expect(
          experimental.confidenceScaleFor(
            'variants/yolo26n_int8',
            enabled: true,
          ),
          1.15,
        );
        expect(
          experimental.confidenceScaleFor(
            'variants/yolo26s_int8',
            enabled: true,
          ),
          1.08,
        );
        expect(
          experimental.confidenceScaleFor(
            'variants/yolo26n_w8a32',
            enabled: true,
          ),
          1.0,
        );
        expect(
          experimental.confidenceScaleFor('variants/yolo26n_int8'),
          1.0,
          reason: 'kapalı',
        );
      },
    );

    test(
      'öneriler ölçülen oranlardan türetilir (1 / oran): n int8 0.87, s int8 0.93, w8a32 1.00',
      () {
        double fromRatio(double ratio) =>
            double.parse((1 / ratio).toStringAsFixed(2));

        expect(fromRatio(0.87), closeTo(1.15, 0.005));
        expect(fromRatio(0.93), closeTo(1.08, 0.005));
        expect(fromRatio(1.0), 1.0);
      },
    );

    test(
      'JSON dosyası: ölçek bölümü derlenmiş varsayılanlarla aynı ve kapalı',
      () {
        final fromFile = DetectionPolicy.fromJsonString(
          File('assets/config/detection_policy.json').readAsStringSync(),
        );

        expect(fromFile.confidenceScaleEnabled, isFalse);
        expect(fromFile.defaultConfidenceScale, policy.defaultConfidenceScale);
        expect(fromFile.confidenceScaleByModel, policy.confidenceScaleByModel);
      },
    );

    test('fromJson: enabled ve değerler okunur', () {
      final parsed = DetectionPolicy.fromJson({
        'confidenceScale': {
          'enabled': true,
          'default': 1.2,
          'variants': {'a': 1.5},
        },
      });

      expect(parsed.confidenceScaleEnabled, isTrue);
      expect(parsed.confidenceScaleFor('a'), 1.5);
      expect(parsed.confidenceScaleFor('b'), 1.2);
      expect(
        DetectionPolicy.fromJson(const {}).confidenceScaleByModel,
        policy.confidenceScaleByModel,
        reason: 'bölüm yoksa varsayılan',
      );
    });

    test('forProfile ölçek ayarlarını korur', () {
      final profile = DetectionPolicy.fromJson({
        'confidenceScale': {
          'enabled': true,
          'variants': {'x': 2.0},
        },
        'modelProfiles': {
          'balanced': {
            'modelPath': 'assets/models/variants/x.tflite',
            'overrides': {'highConfidence': 0.7},
          },
        },
      }).forProfile(ModelProfile.balanced);

      expect(profile.highConfidence, 0.7);
      expect(profile.confidenceScaleEnabled, isTrue);
      expect(profile.confidenceScaleFor('x'), 2.0);
    });
  });

  group('ScaledDetector', () {
    test(
      'skorları ölçekler, 1.0 ile sınırlar; kutu, sınıf, süre ve ad modu korunur',
      () async {
        final inner = _FixedDetector([
          _det('chair', 0.50),
          _det('person', 0.90).withNameMode(NameMode.hedged),
        ]);
        final result = (await ScaledDetector(
          inner,
          1.15,
        ).detect(Uint8List(1)))!;

        expect(result.detections[0].confidence, closeTo(0.575, 1e-9));
        expect(result.detections[1].confidence, 1.0, reason: '0.90 x 1.15 > 1');
        expect(result.detections[1].nameMode, NameMode.hedged);
        expect(result.detections[0].className, 'chair');
        expect(result.detections[0].box.right, 0.5);
        expect(result.timings.inference, const Duration(milliseconds: 40));
      },
    );

    test(
      'ölçek 1.0 skorları değiştirmez; meşgul (null) olduğu gibi geçer',
      () async {
        final same = (await ScaledDetector(
          _FixedDetector([_det('chair', 0.42)]),
          1.0,
        ).detect(Uint8List(1)))!;

        expect(same.detections.single.confidence, 0.42);

        final busy = _FixedDetector([]);
        final scaled = ScaledDetector(busy, 1.2);

        await scaled.dispose();

        expect(busy.disposed, isTrue);
        expect(scaled.name, 'fixed');
      },
    );

    test(
      'eşikler varyantlar arasında aynı anlama gelir: int8 0.52 x 1.15 = 0.60 (adlı sınır)',
      () async {
        final int8 = (await ScaledDetector(
          _FixedDetector([_det('chair', 0.52)]),
          1.15,
        ).detect(Uint8List(1)))!;
        final float = (await ScaledDetector(
          _FixedDetector([_det('chair', 0.60)]),
          1.0,
        ).detect(Uint8List(1)))!;

        expect(
          int8.detections.single.confidence,
          closeTo(float.detections.single.confidence, 0.005),
        );
      },
    );
  });

  group('sağlayıcılar', () {
    ProviderContainer make({
      UserSettings settings = const UserSettings(),
      DetectionPolicy? policy,
    }) {
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(settings),
          ),
          if (policy != null) detectionPolicyProvider.overrideWithValue(policy),
        ],
      );
      addTearDown(container.dispose);

      return container;
    }

    Future<ProviderContainer> loaded(
      UserSettings settings, {
      DetectionPolicy? policy,
    }) async {
      final container = make(settings: settings, policy: policy);

      await container.read(userSettingsControllerProvider.notifier).load();

      return container;
    }

    test('varsayılan: balanced = yolo26n w8a32, profil yolu, ölçek 1.0', () {
      final container = make();

      expect(
        container.read(activeModelPathProvider),
        'assets/models/variants/yolo26n_w8a32.tflite',
      );
      expect(container.read(activeModelNameProvider), 'variants/yolo26n_w8a32');
      expect(container.read(activeConfidenceScaleProvider), 1.0);
      expect(
        container.read(visionConfigProvider).modelPath,
        'assets/models/variants/yolo26n_w8a32.tflite',
      );
    });

    test('kayıtlı varyant model yolunu ve VisionConfig\'i belirler', () async {
      final container = await loaded(
        const UserSettings(modelVariant: 'yolo26s_int8.tflite'),
      );

      expect(
        container.read(activeModelPathProvider),
        'assets/models/variants/yolo26s_int8.tflite',
      );
      expect(container.read(activeModelNameProvider), 'variants/yolo26s_int8');
      expect(
        container.read(visionConfigProvider).modelPath,
        'assets/models/variants/yolo26s_int8.tflite',
      );
      expect(container.read(modelProfileProvider), ModelProfile.balanced);
    });

    test('ölçek yalnızca anahtar açıkken ve varyanta göre uygulanır', () async {
      final container = await loaded(
        const UserSettings(modelVariant: 'yolo26s_int8.tflite'),
        policy: experimental,
      );

      expect(container.read(activeConfidenceScaleProvider), 1.0);

      container.read(confidenceScaleEnabledProvider.notifier).state = true;

      expect(container.read(activeConfidenceScaleProvider), 1.08);
    });

    test('JSON\'da enabled=true ise anahtar başlangıçta açıktır', () {
      final container = make(
        policy: DetectionPolicy.fromJson({
          'confidenceScale': {
            'enabled': true,
            'variants': {'variants/yolo26n_w8a32': 1.3},
          },
        }),
      );

      expect(container.read(confidenceScaleEnabledProvider), isTrue);
      expect(
        container.read(activeConfidenceScaleProvider),
        1.3,
        reason: 'etkin model balanced = variants/yolo26n_w8a32',
      );
    });

    test('seçilen varyantın kendi ölçeği uygulanır', () async {
      final container = await loaded(
        const UserSettings(modelVariant: 'yolo26n_int8.tflite'),
        policy: experimental,
      );

      container.read(confidenceScaleEnabledProvider.notifier).state = true;

      expect(container.read(activeModelNameProvider), 'variants/yolo26n_int8');
      expect(container.read(activeConfidenceScaleProvider), 1.15);
    });

    test(
      'ayar kalıcıdır; setModelVariant(null) profil varsayılanına döner',
      () async {
        final repo = InMemorySettingsRepository();
        final container = ProviderContainer(
          overrides: [settingsRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);
        final controller = container.read(
          userSettingsControllerProvider.notifier,
        );

        await controller.setModelVariant('yolo26n_w8a32.tflite');

        expect((await repo.load()).modelVariant, 'yolo26n_w8a32.tflite');

        await controller.setModelVariant(null);

        expect((await repo.load()).modelVariant, isNull);
        expect(
          container.read(activeModelNameProvider),
          'variants/yolo26n_w8a32',
        );
      },
    );
  });

  group('profil seçimi varyantı temizler', () {
    const variant = 'yolo26s_int8.tflite';
    const policy = DetectionPolicy.defaults;

    Future<(ProviderContainer, InMemorySettingsRepository)> withVariant({
      bool auto = false,
    }) async {
      final repo = InMemorySettingsRepository(
        UserSettings(modelVariant: variant, modelProfileAuto: auto),
      );
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      await container.read(userSettingsControllerProvider.notifier).load();

      expect(
        container.read(activeModelPathProvider),
        'assets/models/variants/$variant',
      );

      return (container, repo);
    }

    for (final profile in ModelProfile.values) {
      test(
        'setModelProfile(${profile.name}) profilin dosyasını yükler',
        () async {
          final (container, repo) = await withVariant();

          await container
              .read(userSettingsControllerProvider.notifier)
              .setModelProfile(profile);

          final path = policy.modelPathFor(
            profile.resolvedFor(isIOS: container.read(isIosPlatformProvider)),
          );

          expect((await repo.load()).modelVariant, isNull);
          expect((await repo.load()).modelProfile, profile);
          expect(container.read(activeModelPathProvider), path);
          expect(container.read(visionConfigProvider).modelPath, path);
        },
      );
    }

    test('otomatiği açmak varyantı temizler', () async {
      final (container, repo) = await withVariant();

      await container
          .read(userSettingsControllerProvider.notifier)
          .setModelProfileAuto(true);

      expect((await repo.load()).modelVariant, isNull);
      expect(
        container.read(activeModelPathProvider),
        policy.modelPathFor(ModelProfile.balanced),
      );
    });

    test('otomatiği kapatmak profil seçimi değildir: varyant kalır', () async {
      final (container, repo) = await withVariant(auto: true);

      await container
          .read(userSettingsControllerProvider.notifier)
          .setModelProfileAuto(false);

      expect((await repo.load()).modelProfileAuto, isFalse);
      expect((await repo.load()).modelVariant, variant);
    });

    test('profilden sonra seçilen varyant yine geçerlidir', () async {
      final (container, repo) = await withVariant();
      final controller = container.read(
        userSettingsControllerProvider.notifier,
      );

      await controller.setModelProfile(ModelProfile.accurate);
      await controller.setModelVariant('yolo26n_int8.tflite');

      expect((await repo.load()).modelProfile, ModelProfile.accurate);
      expect((await repo.load()).modelVariant, 'yolo26n_int8.tflite');
      expect(
        container.read(activeModelPathProvider),
        'assets/models/variants/yolo26n_int8.tflite',
      );
    });
  });

  group('SQLite: model_variant (şema v3)', () {
    sqfliteFfiInit();
    final factory = databaseFactoryFfi;

    test('kaydedilir ve geri okunur; null korunur', () async {
      final db = await AppDatabase.open(
        factory: factory,
        path: inMemoryDatabasePath,
        singleInstance: false,
      );
      addTearDown(db.close);
      final repo = SqliteSettingsRepository(db);

      await repo.save(const UserSettings(modelVariant: 'yolo26s_int8.tflite'));

      expect((await repo.load()).modelVariant, 'yolo26s_int8.tflite');

      await repo.save(const UserSettings());

      expect((await repo.load()).modelVariant, isNull);
    });

    test('v2 -> v3: eski ayarlar korunur, varyant null olur', () async {
      final dir = await factory.getDatabasesPath();
      final path =
          '$dir/v2_variant_${DateTime.now().microsecondsSinceEpoch}.db';
      addTearDown(() => factory.deleteDatabase(path));

      final v2 = await AppDatabase.open(
        factory: factory,
        path: path,
        migrations: schemaMigrations.take(2).toList(),
      );
      await v2.insert('UserSettings', {
        'id': 1,
        'tts_rate': 0.7,
        'tts_volume': 1.0,
        'haptic_intensity': 80,
        'last_user_mode': OperatingMode.saver.index,
        'model_profile': 'balanced',
        'updated_at': 1,
      });
      await v2.close();

      final upgraded = await AppDatabase.open(factory: factory, path: path);
      addTearDown(upgraded.close);
      final loaded = await SqliteSettingsRepository(upgraded).load();

      expect(await upgraded.getVersion(), 10);
      expect(loaded.modelProfile, ModelProfile.balanced);
      expect(
        loaded.modelProfileAuto,
        isTrue,
        reason: 'mevcut satırlar otomatik profile geçer',
      );
      expect(loaded.lastUserMode, OperatingMode.saver);
      expect(loaded.modelVariant, isNull);
    });
  });

  group('[BENCH] çıktısı', () {
    BenchmarkResult run() => BenchmarkResult(
      label: 'kamera profil=fast çözünürlük=medium',
      modelName: 'yolo26n_int8',
      inputSize: '640x640',
      source: 'kamera medium',
      confidenceScale: 1.15,
      frames: 30,
      skipped: 0,
      inference: null,
      total: null,
      capture: null,
      meanTopConfidence: 0.69,
      meanDetections: 4,
      meanFrameKb: 85,
      frameSize: '480x640',
      rssBytes: 410 * 1048576,
      peakRssBytes: 450 * 1048576,
    );

    Future<BenchmarkResult> measured({
      double scale = 1.0,
      bool camera = true,
    }) async {
      var captured = 0;
      final lines = <String>[];
      final result =
          await ModelBenchmark(
            detector: _FixedDetector([_det('chair', 0.69)]),
            nextFrame: () async => BenchFrame(
              Uint8List(2048),
              capture: camera
                  ? Duration(milliseconds: 100 + 10 * captured++)
                  : Duration.zero,
              width: 480,
              height: 640,
            ),
            log: lines.add,
            rss: () => 410 * 1048576,
            peakRss: () => 450 * 1048576,
          ).run(
            label: 'deneme',
            modelName: 'yolo26n_int8',
            inputSize: '640x640',
            source: camera ? 'kamera medium' : 'model',
            confidenceScale: scale,
            frames: 10,
            warmup: 0,
          );

      expect(lines, result.lines());

      return result;
    }

    test(
      'satırlar: varyant, giriş, p50/p95, yakalama, güven, RSS; hepsi [BENCH]',
      () async {
        final lines = (await measured()).lines();
        final text = lines.join('\n');

        expect(lines.every((l) => l.startsWith('[BENCH]')), isTrue);
        expect(
          text,
          contains(
            'varyant=yolo26n_int8 giriş=640x640 kaynak=kamera medium güven-ölçeği=1.00 (kapalı)',
          ),
        );
        expect(text, contains('çıkarım p50=40 p95=40 ms'));
        expect(text, contains('yakalama p50='));
        expect(text, contains('ort. en yüksek güven=0.69'));
        expect(text, contains('rss=410 MB tepe=450 MB'));
      },
    );

    test('tek satırlık kopyalanabilir özet ve başlığı', () async {
      final result = await measured();

      expect(
        BenchmarkResult.summaryHeader,
        'varyant | sha256 | giriş | kaynak | sıra | çıkarım p50/p95 ms | yakalama p50/p95 ms | ort. en yüksek güven | rss MB',
      );
      expect(
        result.summaryRow,
        startsWith(
          'yolo26n_int8 | - | 640x640 | kamera medium | tek | 40/40 | ',
        ),
      );
      expect(result.summaryRow, endsWith(' | 0.69 | 410'));
      expect(result.summaryRow.split(' | '), hasLength(9));
      expect(result.lines().last, '[BENCH] özet: ${result.summaryRow}');
      expect(
        result.lines()[result.lines().length - 2],
        '[BENCH] özet-başlık: ${BenchmarkResult.summaryHeader}',
      );
      expect(result.lines().last.contains('\n'), isFalse);
    });

    test('sabit karede yakalama "-" yazılır', () async {
      final result = await measured(camera: false);

      expect(
        result.summaryRow,
        contains(' | model | tek | 40/40 | - | 0.69 | 410'),
      );
    });

    test('ölçek açıkken ölçekli güven ayrıca yazılır', () async {
      final text = (await measured(scale: 1.15)).lines().join('\n');

      expect(text, contains('güven-ölçeği=1.15'));
      expect(text, isNot(contains('(kapalı)')));
      expect(text, contains('ort. en yüksek güven=0.69 (ölçekli x1.15=0.79)'));
    });

    test('bellek bilinmiyorsa "-"', () {
      final text = BenchmarkResult(
        label: 'x',
        modelName: 'm',
        inputSize: '-',
        source: 'model',
        confidenceScale: 1.0,
        frames: 0,
        skipped: 0,
        inference: null,
        total: null,
        capture: null,
        meanTopConfidence: 0,
        meanDetections: 0,
        meanFrameKb: 0,
        frameSize: '-',
        rssBytes: null,
        peakRssBytes: null,
      ).lines().join('\n');

      expect(text, contains('rss=- tepe=-'));
      expect(run().lines().join('\n'), contains('rss=410 MB tepe=450 MB'));
    });
  });

  group('BenchmarkController: etkin varyant, giriş boyutu ve ölçek', () {
    late List<String> logs;

    ProviderContainer make({
      UserSettings settings = const UserSettings(),
      bool scaleOn = false,
      DetectionPolicy? policy,
    }) {
      final container = ProviderContainer(
        overrides: [
          if (policy != null) detectionPolicyProvider.overrideWithValue(policy),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(settings),
          ),
          metricsLogProvider.overrideWithValue(logs.add),
          benchDetectorFactoryProvider.overrideWithValue(
            () => _FixedDetector([_det('chair', 0.60)]),
          ),
          benchAssetFrameProvider.overrideWithValue(() async => Uint8List(64)),
          modelMetadataReaderProvider.overrideWithValue(
            (path) async => const TfliteMetadata(inputSize: 640, classes: 80),
          ),
          benchMemoryProvider.overrideWithValue((
            rss: () => 1048576,
            peak: () => 2097152,
          )),
        ],
      );
      addTearDown(container.dispose);

      if (scaleOn) {
        container.read(confidenceScaleEnabledProvider.notifier).state = true;
      }

      return container;
    }

    setUp(() => logs = []);

    test(
      'varsayılan: balanced = yolo26n w8a32, giriş 640x640 (metadata\'dan), ölçek kapalı',
      () async {
        final container = make();

        await container
            .read(benchmarkControllerProvider.notifier)
            .runModel(frames: 4);

        final text = logs.join('\n');

        expect(
          text,
          contains(
            '[BENCH] varyant=variants/yolo26n_w8a32 giriş=640x640 kaynak=model güven-ölçeği=1.00 (kapalı)',
          ),
        );
        expect(
          text,
          contains(
            '[BENCH] özet: variants/yolo26n_w8a32 | - | 640x640 | model | tek | ',
          ),
        );
      },
    );

    test('seçili varyant ve açık ölçek yansır', () async {
      final container = make(
        settings: const UserSettings(modelVariant: 'yolo26s_int8.tflite'),
        scaleOn: true,
        policy: experimental,
      );

      await container.read(userSettingsControllerProvider.notifier).load();
      await container
          .read(benchmarkControllerProvider.notifier)
          .runModel(frames: 4);

      final text = logs.join('\n');

      expect(text, contains('varyant=variants/yolo26s_int8 '));
      expect(text, contains('güven-ölçeği=1.08'));
      expect(text, contains('(ölçekli x1.08=0.65)'));
    });

    test('metadata okunamazsa giriş boyutu "bilinmiyor"', () async {
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          metricsLogProvider.overrideWithValue(logs.add),
          benchDetectorFactoryProvider.overrideWithValue(
            () => _FixedDetector([]),
          ),
          benchAssetFrameProvider.overrideWithValue(() async => Uint8List(64)),
          modelMetadataReaderProvider.overrideWithValue((_) async => null),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(benchmarkControllerProvider.notifier)
          .runModel(frames: 2);

      expect(logs.join('\n'), contains('giriş=bilinmiyor'));
    });
  });

  group('AssetModelVariantSource', () {
    final real = File(
      'assets/models/variants/yolo26n_int8.tflite',
    ).readAsBytesSync();

    test(
      'yalnızca variants/ altındaki .tflite dosyalarını ada göre sıralı, boyut ve metadata ile listeler',
      () async {
        final bundle = _Bundle({
          'assets/models/variants/yolo26s_int8.tflite': real,
          'assets/models/variants/yolo26n_w8a32.tflite': real,
          'assets/models/variants/.gitkeep': Uint8List(0),
          'assets/models/variants/notlar.txt': Uint8List.fromList([1, 2]),
          'assets/models/baska.tflite': real,
          'assets/config/detection_policy.json': Uint8List.fromList([1]),
        });

        final variants = await AssetModelVariantSource(bundle: bundle).list();

        expect(variants.map((v) => v.fileName), [
          'yolo26n_w8a32.tflite',
          'yolo26s_int8.tflite',
        ]);
        expect(variants.first.name, 'variants/yolo26n_w8a32');
        expect(variants.first.stem, 'yolo26n_w8a32');
        expect(variants.first.sizeBytes, real.length);
        expect(variants.first.inputSize, 640);
        expect(variants.first.summary, contains('int8'));
        expect(
          variants.first.label,
          'yolo26n_w8a32 · ${(real.length / 1e6).toStringAsFixed(1)} MB',
        );
      },
    );

    test(
      'klasör boşsa boş liste; metadata\'sı olmayan dosya yine listelenir',
      () async {
        expect(
          await AssetModelVariantSource(bundle: _Bundle({})).list(),
          isEmpty,
        );

        final variants = await AssetModelVariantSource(
          bundle: _Bundle({
            'assets/models/variants/x.tflite': Uint8List.fromList([1, 2, 3]),
          }),
        ).list();

        expect(variants.single.sizeBytes, 3);
        expect(variants.single.inputSize, isNull);
        expect(variants.single.summary, isNull);
      },
    );

    test('readModelMetadata yolu okur; yoksa null', () async {
      final bundle = _Bundle({'assets/models/a.tflite': real});

      expect(
        (await readModelMetadata(
          'assets/models/a.tflite',
          bundle: bundle,
        ))?.inputSize,
        640,
      );
      expect(
        await readModelMetadata('assets/models/yok.tflite', bundle: bundle),
        isNull,
      );
    });
  });
}
