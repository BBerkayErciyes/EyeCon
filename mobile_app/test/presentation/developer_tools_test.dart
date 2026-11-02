import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/bench_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/bench/benchmark_controller.dart';
import 'package:mobile_app/application/bench/model_benchmark.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/model_variant.dart';
import 'package:mobile_app/domain/ports/object_detector_port.dart';
import 'package:mobile_app/presentation/widgets/developer_tools.dart';

class _Detector implements ObjectDetectorPort {
  @override
  String get name => 'd';

  @override
  bool get isBusy => false;

  @override
  Future<void> initialize() async {}

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async => DetectionResult(
        detections: const [
          Detection(
            className: 'chair',
            confidence: 0.7,
            box: BoundingBox(left: 0, top: 0, right: 1, bottom: 1),
          ),
        ],
        timings: const StageTimings(inference: Duration(milliseconds: 40)),
      );

  @override
  Future<void> dispose() async {}
}

class _FakeVariants implements ModelVariantSource {
  final List<ModelVariant> files;

  _FakeVariants(this.files);

  @override
  Future<List<ModelVariant>> list() async => files;
}

class _Camera implements BenchCamera {
  bool opened = false;
  bool closed = false;

  @override
  Future<void> open() async => opened = true;

  @override
  Future<BenchFrame> next() async =>
      BenchFrame(Uint8List(64), capture: const Duration(milliseconds: 30), width: 640, height: 480);

  @override
  Future<void> close() async => closed = true;
}

class _Assistant extends AssistantController {
  void setPhase(AssistantPhase phase) => state = state.copyWith(phase: phase);
}

void main() {
  late InMemorySettingsRepository repo;
  late List<String> logs;
  late _Camera camera;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    List<ModelVariant> variants = const [],
    UserSettings? settings,
  }) async {
    repo = InMemorySettingsRepository(settings ?? const UserSettings());
    logs = [];
    camera = _Camera();

    // Panel uzundur; tüm düğmeler görünsün.
    tester.view.physicalSize = const Size(900, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repo),
          modelVariantSourceProvider.overrideWithValue(_FakeVariants(variants)),
          modelMetadataReaderProvider.overrideWithValue((_) async => null),
          metricsLogProvider.overrideWithValue(logs.add),
          assistantControllerProvider.overrideWith(_Assistant.new),
          benchDetectorFactoryProvider.overrideWithValue(_Detector.new),
          benchDetectorForPathProvider.overrideWithValue((_) => _Detector()),
          benchCameraFactoryProvider.overrideWithValue(() => camera),
          benchAssetFrameProvider.overrideWithValue(() async => Uint8List(64)),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: DeveloperTools())),
        ),
      ),
    );
    await tester.tap(find.text('Geliştirici: model ve ölçüm'));
    await tester.pumpAndSettle();

    return ProviderScope.containerOf(tester.element(find.byType(DeveloperTools)));
  }

  testWidgets('profil seçimi kaydedilir; varsayılan hızlı (yolo26n)', (tester) async {
    await pump(tester);

    expect(
      find.text('Profil dosyası: assets/models/yolo26n_int8.tflite'),
      findsOneWidget,
    );

    await tester.tap(find.text('Dengeli (yolo26s)'));
    await tester.pumpAndSettle();

    expect((await repo.load()).modelProfile, ModelProfile.balanced);
    expect(
      find.text('Profil dosyası: assets/models/variants/yolo26s_int8.tflite'),
      findsOneWidget,
    );
  });

  testWidgets('çözünürlük seçimi kaydedilir', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Yüksek'));
    await tester.pumpAndSettle();

    expect((await repo.load()).capturePreset, CapturePreset.high);
  });

  testWidgets('model benchmark: [BENCH] çıktısı ekranda ve günlükte', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Benchmark: model (30 kare)'));
    await tester.pumpAndSettle();

    expect(find.textContaining('[BENCH]'), findsWidgets);
    expect(logs.any((l) => l.contains('çıkarım p50=40')), isTrue);
  });

  testWidgets('asistan çalışırken ayarlar ve ölçüm kapalı', (tester) async {
    final container = await pump(tester);

    (container.read(assistantControllerProvider.notifier) as _Assistant)
        .setPhase(AssistantPhase.running);
    await tester.pump();

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Benchmark: model (30 kare)'),
    );

    expect(button.onPressed, isNull);
    expect(find.text('Ölçüm için asistanı durdurun.'), findsOneWidget);
  });

  testWidgets('"Tüm tespitleri göster": varsayılan kapalı, açılır, kalıcı değil',
      (tester) async {
    final container = await pump(tester);

    expect(container.read(showAllDetectionsProvider), isFalse);

    final tile = find.widgetWithText(SwitchListTile, 'Tüm tespitleri göster');

    expect(tester.widget<SwitchListTile>(tile).value, isFalse);

    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(container.read(showAllDetectionsProvider), isTrue);
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);

    // Ayarlara yazılmaz: depo değişmedi, yeni bir kapsayıcıda yine kapalıdır.
    expect(await repo.load(), const UserSettings());
    expect(ProviderContainer().read(showAllDetectionsProvider), isFalse);
  });

  testWidgets('asistan çalışırken de açılıp kapanabilir (yalnızca gösterim)',
      (tester) async {
    final container = await pump(tester);

    (container.read(assistantControllerProvider.notifier) as _Assistant)
        .setPhase(AssistantPhase.running);
    await tester.pump();

    final tile = find.widgetWithText(SwitchListTile, 'Tüm tespitleri göster');

    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(container.read(showAllDetectionsProvider), isTrue);
  });

  const files = [
    ModelVariant(
      fileName: 'yolo26n_int8.tflite',
      assetPath: 'assets/models/variants/yolo26n_int8.tflite',
      sizeBytes: 2931009,
      inputSize: 640,
      summary: 'int8 · kalibrasyon calib.yaml · v8.4.183',
    ),
    ModelVariant(
      fileName: 'yolo26s_w8a32.tflite',
      assetPath: 'assets/models/variants/yolo26s_w8a32.tflite',
      sizeBytes: 10086793,
      inputSize: 640,
      summary: 'w8a32 · v8.4.183',
    ),
  ];

  group('model varyantı seçici', () {
    testWidgets('yalnızca pakette bulunan dosyalar ad + boyutla listelenir',
        (tester) async {
      await pump(tester, variants: files);

      await tester.tap(find.byType(DropdownButton<String?>));
      await tester.pumpAndSettle();

      expect(find.text('Profil varsayılanı (yolo26n_int8)'), findsWidgets);
      expect(find.text('yolo26n_int8 · 2.9 MB'), findsWidgets);
      expect(find.text('yolo26s_w8a32 · 10.1 MB'), findsWidgets);
      expect(find.textContaining('yolo26s_int8'), findsNothing, reason: 'pakette yok');
      expect(
        find.text('yolo26n_int8: 640 px · int8 · kalibrasyon calib.yaml · v8.4.183'),
        findsOneWidget,
      );
    });

    testWidgets(
        'seçim kaydedilir, etkin model ve yol değişir; varsayılan model/profil değişmez',
        (tester) async {
      final container = await pump(tester, variants: files);

      expect(container.read(activeModelNameProvider), 'yolo26n_int8');
      expect(
        container.read(activeModelPathProvider),
        'assets/models/yolo26n_int8.tflite',
        reason: 'varsayılan model değişmedi',
      );

      await tester.tap(find.byType(DropdownButton<String?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('yolo26s_w8a32 · 10.1 MB').last);
      await tester.pumpAndSettle();

      expect((await repo.load()).modelVariant, 'yolo26s_w8a32.tflite');
      expect(container.read(activeModelNameProvider), 'variants/yolo26s_w8a32');
      expect(
        container.read(activeModelPathProvider),
        'assets/models/variants/yolo26s_w8a32.tflite',
      );
      expect(container.read(modelProfileProvider), ModelProfile.fast);
      expect(find.textContaining('Etkin model: variants/yolo26s_w8a32'), findsOneWidget);

      await tester.tap(find.byType(DropdownButton<String?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Profil varsayılanı (yolo26n_int8)').last);
      await tester.pumpAndSettle();

      expect((await repo.load()).modelVariant, isNull);
      expect(container.read(activeModelNameProvider), 'yolo26n_int8');
    });

    testWidgets('kayıtlı varyant pakette yoksa uyarılır', (tester) async {
      await pump(
        tester,
        variants: files,
        settings: const UserSettings(modelVariant: 'yolo26s_float16.tflite'),
      );

      expect(find.textContaining('pakette YOK'), findsWidgets);
      expect(find.textContaining('Seçili dosya pakette yok'), findsOneWidget);
    });

    testWidgets('variants/ boşsa açıklama gösterilir', (tester) async {
      await pump(tester);

      expect(find.textContaining('içinde .tflite yok'), findsOneWidget);
    });

    testWidgets('asistan çalışırken seçici kapalıdır', (tester) async {
      final container = await pump(tester, variants: files);

      (container.read(assistantControllerProvider.notifier) as _Assistant)
          .setPhase(AssistantPhase.running);
      await tester.pump();

      final dropdown = tester.widget<DropdownButton<String?>>(
        find.byType(DropdownButton<String?>),
      );

      expect(dropdown.onChanged, isNull);
    });

    testWidgets('benchmark seçili varyantın adını [BENCH] satırlarına yazar',
        (tester) async {
      await pump(
        tester,
        variants: files,
        settings: const UserSettings(modelVariant: 'yolo26s_w8a32.tflite'),
      );

      await tester.tap(find.text('Benchmark: model (30 kare)'));
      await tester.pumpAndSettle();

      expect(logs.any((l) => l.startsWith('[BENCH] varyant=variants/yolo26s_w8a32 ')), isTrue);
      expect(logs.any((l) => l.startsWith('[BENCH] özet: variants/yolo26s_w8a32 | ')), isTrue);
    });
  });

  group('çoklu model ölçümü ve karşılaştırma', () {
    final files = [
      const ModelVariant(
        fileName: 'yolo26n_int8.tflite',
        assetPath: 'assets/models/variants/yolo26n_int8.tflite',
        sizeBytes: 2931009,
      ),
    ];

    testWidgets('"Aynı kareyi tüm modellerle karşılaştır": kamera karesi, [COMPARE] tablosu, küçük resim',
        (tester) async {
      final container = await pump(tester, variants: files);

      await tester.tap(find.text('Aynı kareyi tüm modellerle karşılaştır'));
      await tester.pumpAndSettle();

      expect(camera.opened, isTrue);
      expect(camera.closed, isTrue);
      expect(logs.any((l) => l.startsWith('[COMPARE] kare=kamera medium 640x480')), isTrue);
      expect(logs.where((l) => RegExp(r'\[COMPARE\] \d/3 ').hasMatch(l)), hasLength(3),
          reason: 'fast + balanced varsayılanı + variants/yolo26n_int8');
      expect(logs.any((l) => l.startsWith('[COMPARE] tablo: chair | 0.70 | 0.70 | 0.70')), isTrue);
      expect(find.byType(Image), findsOneWidget);
      expect(container.read(benchmarkControllerProvider).compareFrame, isNotNull);
      expect(find.textContaining('[COMPARE] tablo-başlık'), findsOneWidget);
    });

    testWidgets('"Karşılaştır: sabit kare" kamerayı açmaz', (tester) async {
      await pump(tester, variants: files);

      await tester.tap(find.text('Karşılaştır: sabit kare'));
      await tester.pumpAndSettle();

      expect(camera.opened, isFalse);
      expect(logs.first, contains('kare=sabit'));
    });

    testWidgets('"Ters sıra" anahtarı varsayılan kapalı; açıkken tüm modeller ters ölçülür',
        (tester) async {
      final container = await pump(tester, variants: files);
      final tile = find.widgetWithText(SwitchListTile, 'Ters sıra');

      expect(tester.widget<SwitchListTile>(tile).value, isFalse);

      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(container.read(benchReversedProvider), isTrue);

      await tester.tap(find.text('Benchmark: tüm modeller (model)'));
      await tester.pumpAndSettle();

      expect(logs.any((l) => l.startsWith('[BENCH] sıra: ters | 3 model: variants/yolo26n_int8')), isTrue);
      expect(logs.any((l) => l.contains('sıra=ters 1/3')), isTrue);
    });

    testWidgets('varsayılan: ileri sıra', (tester) async {
      await pump(tester, variants: files);

      await tester.tap(find.text('Benchmark: tüm modeller (model)'));
      await tester.pumpAndSettle();

      expect(logs.any((l) => l.startsWith('[BENCH] sıra: ileri | 3 model: yolo26n_int8')), isTrue);
    });

    testWidgets('asistan çalışırken yeni düğmeler kapalıdır', (tester) async {
      final container = await pump(tester, variants: files);

      (container.read(assistantControllerProvider.notifier) as _Assistant)
          .setPhase(AssistantPhase.running);
      await tester.pump();

      for (final label in [
        'Aynı kareyi tüm modellerle karşılaştır',
        'Karşılaştır: sabit kare',
        'Benchmark: tüm modeller (model)',
        'Benchmark: tüm modeller (kamera)',
      ]) {
        final button = find.ancestor(
          of: find.text(label),
          matching: find.bySubtype<ButtonStyleButton>(),
        );

        expect(tester.widget<ButtonStyleButton>(button).onPressed, isNull, reason: label);
      }

      expect(
        tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Ters sıra')).onChanged,
        isNull,
      );
    });
  });

  group('güven ölçeği anahtarı', () {
    testWidgets('varsayılan kapalı: ölçek 1.00; açılınca önerilen değer uygulanır',
        (tester) async {
      final container = await pump(tester, variants: files);

      expect(container.read(confidenceScaleEnabledProvider), isFalse);
      expect(container.read(activeConfidenceScaleProvider), 1.0);

      final tile = find.widgetWithText(SwitchListTile, 'Güven ölçeğini uygula');

      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(container.read(confidenceScaleEnabledProvider), isTrue);
      expect(container.read(activeConfidenceScaleProvider), 1.27, reason: 'varsayılan yolo26n_int8');
      expect(find.textContaining('güven ölçeği x1.27'), findsOneWidget);
      expect(await repo.load(), const UserSettings(), reason: 'kaydedilmez');
    });

    testWidgets('w8a32 varyantında açık olsa bile ölçek 1.00', (tester) async {
      final container = await pump(
        tester,
        variants: files,
        settings: const UserSettings(modelVariant: 'yolo26s_w8a32.tflite'),
      );

      container.read(confidenceScaleEnabledProvider.notifier).state = true;
      await tester.pump();

      expect(container.read(activeConfidenceScaleProvider), 1.0);
    });

    testWidgets('asistan çalışırken anahtar kapalıdır', (tester) async {
      final container = await pump(tester, variants: files);

      (container.read(assistantControllerProvider.notifier) as _Assistant)
          .setPhase(AssistantPhase.running);
      await tester.pump();

      final tile = find.widgetWithText(SwitchListTile, 'Güven ölçeğini uygula');

      expect(tester.widget<SwitchListTile>(tile).onChanged, isNull);
    });
  });
}
