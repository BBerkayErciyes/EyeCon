import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../support/semantics_stops.dart';

class _PushAssistant extends AssistantController {
  void push(ObstacleReport report) =>
      state = state.copyWith(lastReport: report);
}

void main() {
  testWidgets(
    'Son analiz: güven yüzdesi ekranda görünür, ekran okuyucuya okunmaz',
    (tester) async {
      final handle = tester.ensureSemantics();

      tester.view.physicalSize = const Size(360, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
            assistantControllerProvider.overrideWith(_PushAssistant.new),
            metricsLogProvider.overrideWithValue((_) {}),
          ],
          child: const MaterialApp(home: HomePage()),
        ),
      );

      final assistant =
          ProviderScope.containerOf(
                tester.element(find.byType(HomePage)),
              ).read(assistantControllerProvider.notifier)
              as _PushAssistant;

      assistant.push(
        const ObstacleReport(
          kind: ReportKind.vision,
          frameSequence: 1,
          obstacles: [
            FusedObstacle(
              direction: Direction.left,
              level: ThreatLevel.warning,
              source: ObstacleSource.fused,
              distanceMm: 1500,
              className: 'sandalye',
              confidence: 0.92,
            ),
          ],
        ),
      );
      await tester.pump();

      expect(find.text('Güven %92'), findsOneWidget);

      final labels = screenReaderStops(
        tester,
      // Prompt 53: the analysis card shares one stop with "Son etkinlikler".
      ).where((l) => l.contains('Son analiz'));

      expect(labels, hasLength(1));
      // The merged stop starts with "Son etkinlikler", so the digits are checked on
      // the analysis part only.
      expect(labels.single, isNot(contains('92')));
      expect(labels.single, isNot(contains('Güven')));
      expect(labels.single, contains('sandalye'));

      handle.dispose();
    },
  );
}
