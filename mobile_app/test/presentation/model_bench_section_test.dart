import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/bench_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/bench/benchmark_controller.dart';
import 'package:mobile_app/application/bench/model_bench_controller.dart';
import 'package:mobile_app/application/bench/model_benchmark.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/entities/model_variant.dart';
import 'package:mobile_app/domain/ports/object_detector_port.dart';
import 'package:mobile_app/presentation/widgets/model_bench_section.dart';

import '../support/test_container.dart';

class _Detector implements ObjectDetectorPort {
  final void Function()? onDetect;

  _Detector({this.onDetect});

  @override
  String get name => 'd';

  @override
  bool get isBusy => false;

  @override
  Future<void> initialize() async {}

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async {
    onDetect?.call();

    return DetectionResult(
      detections: const [
        Detection(
          className: 'chair',
          confidence: 0.7,
          box: BoundingBox(left: 0, top: 0, right: 1, bottom: 1),
        ),
      ],
      timings: const StageTimings(inference: Duration(milliseconds: 40)),
    );
  }

  @override
  Future<void> dispose() async {}
}

class _Variants implements ModelVariantSource {
  @override
  Future<List<ModelVariant>> list() async => const [
    ModelVariant(
      fileName: 'yolo26n_int8.tflite',
      assetPath: 'assets/models/variants/yolo26n_int8.tflite',
      sizeBytes: 3000000,
    ),
    ModelVariant(
      fileName: 'yolo26s_int8.tflite',
      assetPath: 'assets/models/variants/yolo26s_int8.tflite',
      sizeBytes: 10000000,
    ),
  ];
}

class _Camera implements BenchCamera {
  int opened = 0;
  int closed = 0;
  bool fail = false;

  @override
  Future<void> open() async {
    opened++;
    if (fail) throw StateError('kamera yok');
  }

  @override
  Future<BenchFrame> next() async => BenchFrame(
    Uint8List(2048),
    capture: const Duration(milliseconds: 30),
    width: 640,
    height: 480,
  );

  @override
  Future<void> close() async => closed++;
}

class _Assistant extends AssistantController {
  void setPhase(AssistantPhase phase) => state = state.copyWith(phase: phase);
}

void main() {
  late _Camera camera;
  late List<String> logs;
  late void Function() onDetect;

  Future<ProviderContainer> pump(WidgetTester tester) async {
    camera = _Camera();
    logs = [];
    onDetect = () {};

    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fakeTtsOverrides(),
          modelVariantSourceProvider.overrideWithValue(_Variants()),
          metricsLogProvider.overrideWithValue(logs.add),
          assistantControllerProvider.overrideWith(_Assistant.new),
          benchDetectorForPathProvider.overrideWithValue(
            (_) => _Detector(onDetect: () => onDetect()),
          ),
          benchCameraFactoryProvider.overrideWithValue(() => camera),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ModelBenchSection()),
          ),
        ),
      ),
    );

    return ProviderScope.containerOf(
      tester.element(find.byType(ModelBenchSection)),
    );
  }

  FilledButton filled(WidgetTester tester, String text) =>
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, text));

  testWidgets('başlangıç: Ölç ve Panoya kopyala kapalı, Kare yakala açık', (
    tester,
  ) async {
    await pump(tester);

    expect(filled(tester, 'Kare yakala').onPressed, isNotNull);
    expect(filled(tester, 'Ölç').onPressed, isNull);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Panoya kopyala'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets(
    'kare yakala: yalnız çözünürlük özeti görünür; kamera kapanır; kare bellekte',
    (tester) async {
      final container = await pump(tester);

      await tester.tap(find.text('Kare yakala'));
      await tester.pumpAndSettle();

      expect(find.text('Kare: 640x480, 2 KB'), findsOneWidget);
      expect(camera.opened, 1);
      expect(camera.closed, 1);
      expect(container.read(modelBenchControllerProvider).frame, isNotNull);
      expect(find.byType(Image), findsNothing);
      expect(filled(tester, 'Ölç').onPressed, isNotNull);
    },
  );

  testWidgets(
    'kamera hatası: Türkçe mesaj, kamera kapatılır, Ölç kapalı kalır',
    (tester) async {
      await pump(tester);
      camera.fail = true;

      await tester.tap(find.text('Kare yakala'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Kare yakalanamadı'), findsOneWidget);
      expect(camera.closed, 1);
      expect(filled(tester, 'Ölç').onPressed, isNull);
    },
  );

  testWidgets('ölç: iki varyant x iki tur = 4 satır, sınıflar görünür', (
    tester,
  ) async {
    final container = await pump(tester);

    await tester.tap(find.text('Kare yakala'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ölç'));
    await tester.pumpAndSettle();

    final rows = container.read(modelBenchControllerProvider).rows;

    expect(rows.map((r) => '${r.variant}/${r.round}').toList(), [
      'yolo26n_int8/ileri',
      'yolo26s_int8/ileri',
      'yolo26s_int8/ters',
      'yolo26n_int8/ters',
    ]);
    expect(find.textContaining('medyan 40 ms'), findsNWidgets(4));
    expect(find.text('Sınıflar: chair 0.70'), findsNWidgets(4));
    expect(logs.where((l) => l.startsWith('[MODEL-BENCH]')), isNotEmpty);
    expect(logs.join('\n'), isNot(contains('chair')));
  });

  testWidgets('iptal: ölçüm durur, tamamlanan satırlar kalır', (tester) async {
    final container = await pump(tester);

    await tester.tap(find.text('Kare yakala'));
    await tester.pumpAndSettle();

    var calls = 0;

    // Cancel during the second variant (18 inferences per variant).
    onDetect = () {
      if (++calls == 20) {
        container.read(modelBenchControllerProvider.notifier).cancel();
      }
    };

    await tester.tap(find.text('Ölç'));
    await tester.pumpAndSettle();

    final state = container.read(modelBenchControllerProvider);

    expect(state.running, isFalse);
    expect(state.rows, hasLength(1));
    expect(find.textContaining('iptal edildi'), findsOneWidget);
  });

  testWidgets('Panoya kopyala: Markdown tablosu panoya gider', (tester) async {
    String? copied;

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }

        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await pump(tester);
    await tester.tap(find.text('Kare yakala'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ölç'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Panoya kopyala'));
    await tester.pumpAndSettle();

    expect(copied, isNotNull);
    expect(copied, contains('Kare: 640x480, 2 KB'));
    expect(
      copied,
      contains(
        '| varyant | tur | medyan ms | p95 ms | tespit | ort. güven | sınıflar |',
      ),
    );
    expect(
      copied,
      contains('| yolo26n_int8 | ileri | 40 | 40 | 1 | 0.70 | chair 0.70 |'),
    );
  });

  testWidgets(
    'asistan çalışırken Kare yakala ve Ölç kapalı, ipucu gösterilir',
    (tester) async {
      final container = await pump(tester);

      await tester.tap(find.text('Kare yakala'));
      await tester.pumpAndSettle();

      (container.read(assistantControllerProvider.notifier) as _Assistant)
          .setPhase(AssistantPhase.running);
      await tester.pump();

      expect(filled(tester, 'Kare yakala').onPressed, isNull);
      expect(filled(tester, 'Ölç').onPressed, isNull);
      expect(find.text('Model ölçümü için asistanı durdurun.'), findsOneWidget);
    },
  );
}
