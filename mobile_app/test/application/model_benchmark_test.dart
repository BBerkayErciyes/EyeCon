import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/bench_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/bench/benchmark_controller.dart';
import 'package:mobile_app/application/bench/model_benchmark.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/phone/phone_camera_adapter.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/object_detector_port.dart';
import 'package:camera/camera.dart' show ResolutionPreset;


/// Her çağrıda sıradaki çıkarım süresini ve güveni döner; `null` = meşgul.
class _TimedDetector implements ObjectDetectorPort {
  final List<int?> inferenceMs;
  final double confidence = 0.8;
  int calls = 0;
  int initialized = 0;
  bool disposed = false;

  _TimedDetector(this.inferenceMs);

  @override
  String get name => 'timed';

  @override
  bool get isBusy => false;

  @override
  Future<void> initialize() async => initialized++;

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async {
    final ms = inferenceMs[calls++ % inferenceMs.length];

    if (ms == null) return null;

    return DetectionResult(
      detections: [
        Detection(
          className: 'chair',
          confidence: confidence,
          box: const BoundingBox(left: 0, top: 0, right: 1, bottom: 1),
        ),
      ],
      timings: StageTimings(inference: Duration(milliseconds: ms)),
    );
  }

  @override
  Future<void> dispose() async => disposed = true;
}

class _FakeCamera implements BenchCamera {
  bool opened = false;
  bool closed = false;
  Object? failOpen;
  int captured = 0;

  @override
  Future<void> open() async {
    final error = failOpen;

    if (error != null) throw error;

    opened = true;
  }

  @override
  Future<BenchFrame> next() async => BenchFrame(
        Uint8List(2048),
        capture: Duration(milliseconds: 100 + 10 * captured++),
        width: 480,
        height: 640,
      );

  @override
  Future<void> close() async => closed = true;
}

void main() {
  group('ModelBenchmark', () {
    test('ısınma kareleri ölçüme girmez; p50/p95 ve kalite hesaplanır', () async {
      // 3 ısınma (999 ms) + 10 ölçülen: 10,20,...,100
      final detector = _TimedDetector([
        999, 999, 999, //
        for (var i = 1; i <= 10; i++) i * 10,
      ]);
      final lines = <String>[];
      final result = await ModelBenchmark(
        detector: detector,
        nextFrame: () async => BenchFrame(Uint8List(1024)),
        log: lines.add,
        rss: () => 300 * 1048576,
        peakRss: () => 400 * 1048576,
      ).run(label: 'test', frames: 10);

      expect(detector.initialized, 1);
      expect(result.frames, 10);
      expect(result.inference!.p50, const Duration(milliseconds: 50));
      expect(result.inference!.p95, const Duration(milliseconds: 100));
      expect(result.meanTopConfidence, closeTo(0.8, 1e-9));
      expect(result.meanDetections, 1);
      expect(result.capture, isNull, reason: 'sabit karede yakalama yok');
      expect(lines.every((l) => l.startsWith('[BENCH]')), isTrue);
      expect(lines.join('\n'), contains('p50=50 p95=100 ms'));
      expect(lines.join('\n'), contains('rss=300 MB tepe=400 MB'));
    });

    test('meşgul (null) sonuçlar atlananlar olarak sayılır', () async {
      final detector = _TimedDetector([null, 20]);
      final result = await ModelBenchmark(
        detector: detector,
        nextFrame: () async => BenchFrame(Uint8List(10)),
        log: (_) {},
      ).run(label: 'x', frames: 4, warmup: 0);

      expect(result.skipped, 2);
      expect(result.frames, 2);
    });

    test('kamera kareleri: yakalama süresi ve çözünürlük raporlanır', () async {
      final camera = _FakeCamera();
      final lines = <String>[];
      final result = await ModelBenchmark(
        detector: _TimedDetector([30]),
        nextFrame: camera.next,
        log: lines.add,
      ).run(label: 'kamera', frames: 5, warmup: 0);

      expect(result.capture, isNotNull);
      expect(result.frameSize, '480x640');
      expect(lines.join('\n'), contains('yakalama p50='));
      expect(lines.join('\n'), contains('kare=480x640'));
    });

    test('bellek ölçülemezse "-" yazılır; kare sayısı 1\'den azsa hata', () async {
      final lines = <String>[];

      await ModelBenchmark(
        detector: _TimedDetector([10]),
        nextFrame: () async => BenchFrame(Uint8List(1)),
        log: lines.add,
      ).run(label: 'x', frames: 2, warmup: 0);

      expect(lines.join('\n'), contains('rss=- tepe=-'));
      expect(
        () => ModelBenchmark(
          detector: _TimedDetector([10]),
          nextFrame: () async => BenchFrame(Uint8List(1)),
          log: (_) {},
        ).run(label: 'x', frames: 0),
        throwsArgumentError,
      );
    });
  });

  group('BenchmarkController', () {
    late ProviderContainer container;
    late _TimedDetector detector;
    late _FakeCamera camera;
    late List<String> logs;
    late InMemorySettingsRepository settings;

    setUp(() {
      detector = _TimedDetector([10, 20, 30]);
      camera = _FakeCamera();
      logs = [];
      settings = InMemorySettingsRepository();
      container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          metricsLogProvider.overrideWithValue(logs.add),
          benchDetectorFactoryProvider.overrideWithValue(() => detector),
          benchAssetFrameProvider.overrideWithValue(() async => Uint8List(100)),
          benchCameraFactoryProvider.overrideWithValue(() => camera),
          benchMemoryProvider.overrideWithValue((rss: () => 1048576, peak: () => 2097152)),
        ],
      );
    });

    tearDown(() => container.dispose());

    test('model: [BENCH] satırları günlüğe ve duruma yazılır; model kapatılır',
        () async {
      final controller = container.read(benchmarkControllerProvider.notifier);

      await controller.runModel(frames: 6);

      final state = container.read(benchmarkControllerProvider);

      expect(state.running, isFalse);
      expect(state.lines.first, contains('profil=fast'));
      expect(logs.where((l) => l.startsWith('[BENCH]')), isNotEmpty);
      expect(detector.disposed, isTrue);
      expect(camera.opened, isFalse);
    });

    test('kamera: açılır, çözünürlük etiketlenir ve kapatılır', () async {
      await container.read(userSettingsControllerProvider.notifier).setCapturePreset(CapturePreset.high);

      await container.read(benchmarkControllerProvider.notifier).runCamera(frames: 5);

      final lines = container.read(benchmarkControllerProvider).lines.join('\n');

      expect(camera.opened, isTrue);
      expect(camera.closed, isTrue);
      expect(lines, contains('çözünürlük=high'));
      expect(lines, contains('yakalama p50='));
    });

    test('kamera açılamazsa hata [BENCH] satırı olur ve kaynaklar kapatılır',
        () async {
      camera.failOpen = StateError('izin yok');

      await container.read(benchmarkControllerProvider.notifier).runCamera(frames: 3);

      expect(logs.any((l) => l.startsWith('[BENCH] HATA') && l.contains('izin yok')), isTrue);
      expect(camera.closed, isTrue);
      expect(detector.initialized, 0, reason: 'kamera açılamadı: model yüklenmeye başlanmadı');
      expect(container.read(benchmarkControllerProvider).running, isFalse);
    });

    test('çalışırken ikinci çağrı yok sayılır', () async {
      final controller = container.read(benchmarkControllerProvider.notifier);
      final first = controller.runModel(frames: 3);
      final second = controller.runModel(frames: 3);

      await Future.wait([first, second]);

      expect(detector.initialized, 1);
    });
  });

  group('model profili ve çözünürlük ayarı', () {
    test('varsayılan profil fast = yolo26n; balanced = yolo26s yolu', () {
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(InMemorySettingsRepository()),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(modelProfileProvider), ModelProfile.fast);
      expect(
        container.read(visionConfigProvider).modelPath,
        'assets/models/yolo26n_int8.tflite',
      );
    });

    test('profil seçimi kalıcıdır ve model yolunu değiştirir', () async {
      final repo = InMemorySettingsRepository();
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      await container
          .read(userSettingsControllerProvider.notifier)
          .setModelProfile(ModelProfile.balanced);

      expect((await repo.load()).modelProfile, ModelProfile.balanced);
      expect(container.read(modelProfileProvider), ModelProfile.balanced);
      expect(
        container.read(visionConfigProvider).modelPath,
        'assets/models/variants/yolo26s_int8.tflite',
      );
    });

    test('çözünürlük ayarı camera ön ayarına eşlenir', () {
      expect(resolutionFor(CapturePreset.medium), ResolutionPreset.medium);
      expect(resolutionFor(CapturePreset.high), ResolutionPreset.high);
    });

    test('kayıtlı profil asistan başlamadan yüklenir', () async {
      final repo = InMemorySettingsRepository(
        const UserSettings(modelProfile: ModelProfile.balanced),
      );
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      await container.read(userSettingsControllerProvider.notifier).load();

      expect(container.read(modelProfileProvider), ModelProfile.balanced);
    });
  });
}
