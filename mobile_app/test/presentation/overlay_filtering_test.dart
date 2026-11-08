import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';
import 'package:mobile_app/presentation/widgets/detection_overlay.dart';
import 'package:mobile_app/presentation/widgets/live_vision_panel.dart';

Detection _det(String name, double confidence) => Detection(
  className: name,
  confidence: confidence,
  box: const BoundingBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.9),
);

ObstacleReport _report(List<Detection> detections) => ObstacleReport(
  kind: ReportKind.vision,
  obstacles: const [],
  frameSequence: 1,
  detections: detections,
);

class _Assistant extends AssistantController {
  final AssistantState initial;

  _Assistant(this.initial);

  @override
  AssistantState build() => initial;
}

void main() {
  final raw = [_det('chair', 0.25), _det('person', 0.45), _det('couch', 0.80)];

  group('buildOverlayBoxes: eşik ve yüzde', () {
    test(
      'eşik altı kutular çizilmez, eşik ve üstünde yüzde yazılır (>= dahil)',
      () {
        final boxes = buildOverlayBoxes(
          detections: [
            _det('chair', 0.39),
            _det('person', 0.40),
            _det('couch', 0.80),
          ],
          distanceOf: (_) => null,
          minConfidence: 0.40,
        );

        expect(boxes.map((b) => b.label), ['insan · 40%', 'koltuk · 80%']);
        expect(boxes.every((b) => !b.faint), isTrue);
      },
    );

    test('showAll: eşik altı da çizilir ama soluk ve yüzdesizdir', () {
      final boxes = buildOverlayBoxes(
        detections: raw,
        distanceOf: (_) => null,
        minConfidence: 0.40,
        showAll: true,
      );

      expect(boxes.map((b) => b.label), [
        'sandalye',
        'insan · 45%',
        'koltuk · 80%',
      ]);
      expect(boxes.map((b) => b.faint), [true, false, false]);
    });

    test('eşik verilmezse eski davranış: hepsi yüzdeyle', () {
      final boxes = buildOverlayBoxes(detections: raw, distanceOf: (_) => null);

      expect(boxes.map((b) => b.label), [
        'sandalye · 25%',
        'insan · 45%',
        'koltuk · 80%',
      ]);
    });

    test('mesafe etikete yüzdesiz kutuda da eklenir', () {
      final boxes = buildOverlayBoxes(
        detections: [_det('chair', 0.25)],
        distanceOf: (_) => 1500,
        minConfidence: 0.40,
        showAll: true,
      );

      expect(boxes.single.label, 'sandalye · 1,5 m');
    });
  });

  group('OverlayLayer (gerçek sağlayıcılarla)', () {
    Future<ProviderContainer> pump(
      WidgetTester tester, {
      bool running = true,
      DetectionPolicy? policy,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            assistantControllerProvider.overrideWith(
              () => _Assistant(
                AssistantState(
                  phase: running
                      ? AssistantPhase.running
                      : AssistantPhase.stopped,
                  lastReport: _report(raw),
                ),
              ),
            ),
            if (policy != null)
              detectionPolicyProvider.overrideWithValue(policy),
          ],
          child: const MaterialApp(
            home: SizedBox(width: 300, height: 400, child: OverlayLayer()),
          ),
        ),
      );
      await tester.pump();

      return ProviderScope.containerOf(
        tester.element(find.byType(OverlayLayer)),
      );
    }

    List<OverlayBox> drawn(WidgetTester tester) =>
        tester.widget<DetectionOverlay>(find.byType(DetectionOverlay)).boxes;

    testWidgets(
      'varsayılan: yalnızca overlayMinConfidence (0.40) üstü çizilir',
      (tester) async {
        await pump(tester);

        expect(drawn(tester).map((b) => b.label), [
          startsWith('insan · 45%'),
          startsWith('koltuk · 80%'),
        ]);
      },
    );

    testWidgets(
      '"Tüm tespitleri göster" açılınca ham adaylar da çizilir; kapanınca geri döner',
      (tester) async {
        final container = await pump(tester);

        expect(container.read(showAllDetectionsProvider), isFalse);

        container.read(showAllDetectionsProvider.notifier).state = true;
        await tester.pump();

        expect(drawn(tester), hasLength(3));
        expect(drawn(tester).first.faint, isTrue);
        expect(drawn(tester).first.label, startsWith('sandalye'));
        expect(drawn(tester).first.label, isNot(contains('%')));

        container.read(showAllDetectionsProvider.notifier).state = false;
        await tester.pump();

        expect(drawn(tester), hasLength(2));
      },
    );

    testWidgets('eşik yapılandırmadan gelir (0.50 -> yalnızca 0.80)', (
      tester,
    ) async {
      await pump(
        tester,
        policy: const DetectionPolicy(
          overlayMinConfidence: 0.50,
          mediumConfidence: 0.50,
        ),
      );

      expect(drawn(tester).map((b) => b.label), [startsWith('koltuk')]);
    });

    testWidgets('asistan çalışmıyorken kutu yok', (tester) async {
      await pump(tester, running: false);

      expect(drawn(tester), isEmpty);
    });

    testWidgets(
      'overlay eşiği raporu değiştirmez: ham adaylar rapor içinde kalır',
      (tester) async {
        final container = await pump(tester);

        expect(
          container.read(assistantControllerProvider).lastReport!.detections,
          hasLength(3),
          reason: 'füzyon / eşya arama ham adayları görmeye devam eder',
        );
      },
    );
  });
}
