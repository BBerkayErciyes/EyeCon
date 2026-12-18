import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/bench_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/bench/benchmark_controller.dart';
import 'package:mobile_app/application/bench/model_benchmark.dart';
import 'package:mobile_app/application/bench/model_comparison.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/vision/tflite_metadata.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/entities/loaded_model.dart';
import 'package:mobile_app/domain/entities/model_variant.dart';
import 'package:mobile_app/domain/ports/object_detector_port.dart';

/// Yüklediği modelin kimliğini bildiren sahte dedektör; her çağrıda aynı tespitleri verir.
class _Detector implements ObjectDetectorPort, LoadedModelSource {
  final String assetPath;
  final List<Detection> detections;
  final int inferenceMs;
  final Object? failWith;
  final List<String> events;
  LoadedModel? _loaded;

  _Detector(
    this.assetPath,
    this.detections, {
    this.inferenceMs = 50,
    this.failWith,
    required this.events,
  });

  @override
  LoadedModel? get loadedModel => _loaded;

  @override
  String get name => 'fake';

  @override
  bool get isBusy => false;

  @override
  Future<void> initialize() async {
    events.add('init $assetPath');

    if (failWith != null) throw failWith!;

    _loaded = LoadedModel(
      name: assetPath
          .replaceFirst('assets/models/', '')
          .replaceAll('.tflite', ''),
      assetPath: assetPath,
      filePath:
          '/data/eyecon_models/${assetPath.hashCode.toRadixString(16)}_x.tflite',
      sizeBytes: 1000 + assetPath.length,
      sha256: (assetPath.hashCode.toRadixString(16) * 12).padRight(64, '0'),
      calibration: 'coco.yaml',
      exporterVersion: '8.4.183',
    );
  }

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async => DetectionResult(
    detections: detections,
    timings: StageTimings(inference: Duration(milliseconds: inferenceMs)),
  );

  @override
  Future<void> dispose() async => events.add('dispose $assetPath');
}

Detection det(String name, double confidence, [double left = 0.1]) => Detection(
  className: name,
  confidence: confidence,
  box: BoundingBox(left: left, top: 0.2, right: left + 0.3, bottom: 0.9),
);

const defaultPath = 'assets/models/yolo26n_int8.tflite';
const variantPath = 'assets/models/variants/yolo26n_int8.tflite';
const smallPath = 'assets/models/variants/yolo26s_int8.tflite';

void main() {
  group('ModelComparison', () {
    late List<String> events;
    late List<String> logs;

    setUp(() {
      events = [];
      logs = [];
    });

    ModelComparison comparison(Map<String, _Detector> byPath) =>
        ModelComparison(detectorFor: (path) => byPath[path]!, log: logs.add);

    final targets = const [
      BenchTarget('yolo26n_int8', defaultPath),
      BenchTarget('variants/yolo26n_int8', variantPath),
      BenchTarget('variants/yolo26s_int8', smallPath),
    ];

    test(
      'aynı kare her modelden sırayla geçer; model bitince kapatılır',
      () async {
        final report = await comparison({
          defaultPath: _Detector(defaultPath, [
            det('person', 0.69),
          ], events: events),
          variantPath: _Detector(variantPath, [
            det('person', 0.79),
          ], events: events),
          smallPath: _Detector(smallPath, [
            det('person', 0.85),
          ], events: events),
        }).run(jpeg: Uint8List(8), frameLabel: 'kare=test', targets: targets);

        expect(report.entries, hasLength(3));
        expect(events, [
          'init $defaultPath',
          'dispose $defaultPath',
          'init $variantPath',
          'dispose $variantPath',
          'init $smallPath',
          'dispose $smallPath',
        ], reason: 'aynı anda tek model bellekte');
      },
    );

    test(
      'yanlış pozitif farkı tabloda ve "yalnızca bazı modellerde" satırında görünür',
      () async {
        await comparison({
          defaultPath: _Detector(defaultPath, [
            det('person', 0.69),
            det('microwave', 0.31),
          ], events: events),
          variantPath: _Detector(variantPath, [
            det('person', 0.79),
          ], events: events),
          smallPath: _Detector(smallPath, [
            det('person', 0.85),
            det('chair', 0.5),
          ], events: events),
        }).run(jpeg: Uint8List(8), frameLabel: 'kare=test', targets: targets);

        expect(
          logs,
          contains(
            '[COMPARE] tablo-başlık: sınıf | yolo26n_int8 | variants/yolo26n_int8 | variants/yolo26s_int8',
          ),
        );
        expect(logs, contains('[COMPARE] tablo: person | 0.69 | 0.79 | 0.85'));
        expect(logs, contains('[COMPARE] tablo: microwave | 0.31 | - | -'));
        expect(logs, contains('[COMPARE] tablo: chair | - | - | 0.50'));
        expect(
          logs.last,
          '[COMPARE] yalnızca bazı modellerde: chair (variants/yolo26s_int8); microwave (yolo26n_int8)',
        );
      },
    );

    test(
      'sınıflar en yüksek güvene göre sıralanır; çok kutu (xN) yazılır',
      () async {
        final report =
            await comparison({
              defaultPath: _Detector(defaultPath, [
                det('chair', 0.4),
                det('chair', 0.6, 0.5),
              ], events: events),
              variantPath: _Detector(variantPath, [
                det('person', 0.9),
              ], events: events),
            }).run(
              jpeg: Uint8List(8),
              frameLabel: 'kare=test',
              targets: targets.take(2).toList(),
            );
        final rows = report
            .lines()
            .where((l) => l.startsWith('[COMPARE] tablo: '))
            .toList();

        expect(rows.first, '[COMPARE] tablo: person | - | 0.90');
        expect(rows[1], '[COMPARE] tablo: chair | 0.60 (x2) | -');
      },
    );

    test('model başına satır: sha, çıkarım süresi, sınıf+güven+kutu', () async {
      final report =
          await comparison({
            defaultPath: _Detector(
              defaultPath,
              [det('person', 0.69)],
              inferenceMs: 120,
              events: events,
            ),
          }).run(
            jpeg: Uint8List(8),
            frameLabel: 'kare=test',
            targets: targets.take(1).toList(),
          );
      final line = report.lines().firstWhere(
        (l) => l.startsWith('[COMPARE] 1/1 '),
      );

      expect(line, contains('yolo26n_int8 sha='));
      expect(line, contains('çıkarım=120 ms'));
      expect(line, contains('tespit=1: person 0.69 [0.10,0.20,0.40,0.90]'));
      expect(report.entries.single.loaded!.shortSha, hasLength(12));
      expect(logs, report.lines(), reason: 'ekrana ve günlüğe aynı satırlar');
      expect(logs.every((l) => l.startsWith('[COMPARE]')), isTrue);
    });

    test('bir model yüklenemezse o satır HATA olur, diğerleri sürer', () async {
      final report = await comparison({
        defaultPath: _Detector(defaultPath, [
          det('person', 0.69),
        ], events: events),
        variantPath: _Detector(
          variantPath,
          const [],
          failWith: StateError('yüklenemedi'),
          events: events,
        ),
        smallPath: _Detector(smallPath, [det('person', 0.85)], events: events),
      }).run(jpeg: Uint8List(8), frameLabel: 'kare=test', targets: targets);

      expect(report.entries[1].error, contains('yüklenemedi'));
      expect(report.entries[2].detections, hasLength(1));
      expect(
        logs.any(
          (l) => l.contains('2/3 variants/yolo26n_int8') && l.contains('HATA'),
        ),
        isTrue,
      );
      expect(logs, contains('[COMPARE] tablo: person | 0.69 | - | 0.85'));
      expect(
        events,
        contains('dispose $variantPath'),
        reason: 'hata olsa da kapatılır',
      );
    });

    test('tespit yoksa "yok" yazılır', () async {
      final report =
          await comparison({
            defaultPath: _Detector(defaultPath, const [], events: events),
          }).run(
            jpeg: Uint8List(8),
            frameLabel: 'kare=test',
            targets: targets.take(1).toList(),
          );

      expect(
        report.lines().firstWhere((l) => l.contains('1/1')),
        contains('tespit=0: yok'),
      );
    });
  });

  group('BenchmarkController: çoklu model + karşılaştırma', () {
    // Gerçek profil eşlemesi: fast, balanced, accurate, eyecon89, try6, try7 + yalnızca
    // seçicideki yolo26s_int8.
    const fast = 'assets/models/variants/yolo26n_int8.tflite';
    const balanced = 'assets/models/variants/yolo26n_w8a32.tflite';
    const accurate = 'assets/models/variants/yolo26s_w8a32.tflite';
    const eyecon89 =
        'assets/models/variants/yolo26n_eyecon89_w8a32_try4.tflite';
    const try6 = 'assets/models/variants/yolo26n_eyecon89_w8a32_try6.tflite';
    const try7 = 'assets/models/variants/yolo26n_eyecon89_w8a32_try7.tflite';
    const selectorOnly = 'assets/models/variants/yolo26s_int8.tflite';
    const all = [fast, balanced, accurate, eyecon89, try6, try7, selectorOnly];

    late List<String> logs;
    late List<String> events;
    late Map<String, _Detector> byPath;

    ProviderContainer make() {
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          metricsLogProvider.overrideWithValue(logs.add),
          benchDetectorForPathProvider.overrideWithValue(
            (path) => byPath[path]!,
          ),
          benchDetectorFactoryProvider.overrideWithValue(
            () => byPath[balanced]!,
          ),
          benchAssetFrameProvider.overrideWithValue(() async => Uint8List(64)),
          modelVariantSourceProvider.overrideWithValue(_Variants()),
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

      return container;
    }

    setUp(() {
      logs = [];
      events = [];
      byPath = {
        fast: _Detector(fast, [det('person', 0.79)], events: events),
        balanced: _Detector(balanced, [det('person', 0.91)], events: events),
        accurate: _Detector(accurate, [det('person', 0.93)], events: events),
        eyecon89: _Detector(eyecon89, [det('person', 0.88)], events: events),
        try6: _Detector(try6, [det('person', 0.87)], events: events),
        try7: _Detector(try7, [det('person', 0.86)], events: events),
        selectorOnly: _Detector(selectorOnly, [
          det('person', 0.85),
        ], events: events),
      };
    });

    List<String> initOrder() => events
        .where((e) => e.startsWith('init '))
        .map((e) => e.substring(5))
        .toList();

    test(
      'hedefler: altı profil modeli + seçicideki yolo26s_int8, yinelenenler yok',
      () async {
        final targets = await make()
            .read(benchmarkControllerProvider.notifier)
            .targets();

        expect(targets.map((t) => t.assetPath), [
          fast,
          balanced,
          accurate,
          eyecon89,
          try6,
          try7,
          selectorOnly,
        ]);
        expect(targets.map((t) => t.name), [
          'variants/yolo26n_int8',
          'variants/yolo26n_w8a32',
          'variants/yolo26s_w8a32',
          'variants/yolo26n_eyecon89_w8a32_try4',
          'variants/yolo26n_eyecon89_w8a32_try6',
          'variants/yolo26n_eyecon89_w8a32_try7',
          'variants/yolo26s_int8',
        ]);
      },
    );

    test(
      'ileri sıra: fast önce; sıra, kaynak ve süre [BENCH] satırlarında',
      () async {
        await make()
            .read(benchmarkControllerProvider.notifier)
            .runAllModels(frames: 3);

        expect(initOrder(), all);

        final text = logs.join('\n');

        expect(
          text,
          contains(
            '[BENCH] sıra: ileri | 7 model: variants/yolo26n_int8 -> variants/yolo26n_w8a32 -> variants/yolo26s_w8a32 -> variants/yolo26n_eyecon89_w8a32_try4 -> variants/yolo26n_eyecon89_w8a32_try6 -> variants/yolo26n_eyecon89_w8a32_try7 -> variants/yolo26s_int8',
          ),
        );
        expect(text, contains('sıra=ileri 1/7 t+'));
        expect(text, contains('sıra=ileri 5/7 t+'));
        expect(text, isNot(contains('sıra=ters')));
      },
    );

    test('ters sıra seçeneği: son dosyadan başlar ve "ters" yazılır', () async {
      final container = make();

      container.read(benchReversedProvider.notifier).state = true;

      await container
          .read(benchmarkControllerProvider.notifier)
          .runAllModels(frames: 3);

      expect(initOrder(), all.reversed.toList());

      final text = logs.join('\n');

      expect(
        text,
        contains(
          '[BENCH] sıra: ters | 7 model: variants/yolo26s_int8 -> variants/yolo26n_eyecon89_w8a32_try7 -> variants/yolo26n_eyecon89_w8a32_try6 -> variants/yolo26n_eyecon89_w8a32_try4 -> variants/yolo26s_w8a32 -> variants/yolo26n_w8a32 -> variants/yolo26n_int8',
        ),
      );
      expect(text, contains('sıra=ters 1/7 t+'));
      expect(text, contains('sıra=ters 5/7 t+'));
    });

    test('tek model ölçümü ters sıra anahtarından etkilenmez', () async {
      final container = make();

      container.read(benchReversedProvider.notifier).state = true;

      await container
          .read(benchmarkControllerProvider.notifier)
          .runModel(frames: 3);

      expect(logs.join('\n'), contains('sıra=tek'));
    });

    test(
      'her modelin [BENCH] model: satırı asset, boyut, sha256, kalibrasyon, exporter içerir',
      () async {
        await make()
            .read(benchmarkControllerProvider.notifier)
            .runAllModels(frames: 3);

        final modelLines = logs
            .where((l) => l.startsWith('[BENCH] model: '))
            .toList();

        expect(modelLines, hasLength(7));

        for (final path in all) {
          final line = modelLines.firstWhere((l) => l.contains('asset=$path '));

          expect(line, contains('boyut='));
          expect(line, contains('sha256='));
          expect(line, contains('kalibrasyon=coco.yaml'));
          expect(line, contains('exporter=8.4.183'));
        }

        final shas = modelLines
            .map((l) => RegExp(r'sha256=(\S+)').firstMatch(l)!.group(1))
            .toSet();

        expect(shas, hasLength(7));
      },
    );

    test(
      'dizi sonunda kopyalanabilir özet tablosu (başlık + her model, ölçülen sırada)',
      () async {
        final container = make();

        container.read(benchReversedProvider.notifier).state = true;

        await container
            .read(benchmarkControllerProvider.notifier)
            .runAllModels(frames: 3);

        final headerIndex = logs.indexWhere(
          (l) => l.startsWith('[BENCH] dizi-özet başlık: '),
        );
        final rows = logs
            .skip(headerIndex + 1)
            .where((l) => l.startsWith('[BENCH] dizi-özet: '))
            .toList();

        expect(
          logs[headerIndex],
          '[BENCH] dizi-özet başlık: ${BenchmarkResult.summaryHeader}',
        );
        expect(rows, hasLength(7));
        expect(rows.first, contains('variants/yolo26s_int8 | '));
        expect(rows.last, contains('variants/yolo26n_int8 | '));
        expect(rows.first, contains('| ters 1/7 t+'));
      },
    );

    test('bir model yüklenemezse HATA yazılır ve dizi sürer', () async {
      byPath[accurate] = _Detector(
        accurate,
        const [],
        failWith: StateError('bozuk'),
        events: events,
      );

      await make()
          .read(benchmarkControllerProvider.notifier)
          .runAllModels(frames: 3);

      final text = logs.join('\n');

      expect(text, contains('HATA'));
      expect(text, contains('bozuk'));
      expect(text, contains('sıra=ileri 5/7'));
    });

    test(
      'compareAll: sabit kare, [COMPARE] satırları state ve günlükte; kare saklanır',
      () async {
        final container = make();

        await container
            .read(benchmarkControllerProvider.notifier)
            .compareAll(useCamera: false);

        final state = container.read(benchmarkControllerProvider);

        expect(state.running, isFalse);
        expect(state.compareFrame, isNotNull);
        expect(state.lines.where((l) => l.startsWith('[COMPARE]')), isNotEmpty);
        expect(state.lines, logs);
        expect(logs.first, contains('kare=sabit'));
        expect(
          logs.where((l) => RegExp(r'\[COMPARE\] \d/7 ').hasMatch(l)),
          hasLength(7),
        );
        expect(
          logs,
          contains(
            '[COMPARE] tablo: person | 0.79 | 0.91 | 0.93 | 0.88 | 0.87 | 0.86 | 0.85',
          ),
        );
      },
    );
  });
}

class _Variants implements ModelVariantSource {
  @override
  Future<List<ModelVariant>> list() async => const [
    ModelVariant(
      fileName: 'yolo26n_int8.tflite',
      assetPath: 'assets/models/variants/yolo26n_int8.tflite',
      sizeBytes: 2931009,
    ),
    ModelVariant(
      fileName: 'yolo26s_int8.tflite',
      assetPath: 'assets/models/variants/yolo26s_int8.tflite',
      sizeBytes: 10241009,
    ),
  ];
}
