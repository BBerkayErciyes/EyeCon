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
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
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

class _Assistant extends AssistantController {
  void setPhase(AssistantPhase phase) => state = state.copyWith(phase: phase);
}

void main() {
  late InMemorySettingsRepository repo;
  late List<String> logs;

  Future<ProviderContainer> pump(WidgetTester tester) async {
    repo = InMemorySettingsRepository();
    logs = [];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repo),
          metricsLogProvider.overrideWithValue(logs.add),
          assistantControllerProvider.overrideWith(_Assistant.new),
          benchDetectorFactoryProvider.overrideWithValue(_Detector.new),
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

    expect(find.text('assets/models/yolo26n_int8.tflite'), findsOneWidget);

    await tester.tap(find.text('Dengeli (yolo26s)'));
    await tester.pumpAndSettle();

    expect((await repo.load()).modelProfile, ModelProfile.balanced);
    expect(find.text('assets/models/variants/yolo26s_int8.tflite'), findsOneWidget);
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
}
