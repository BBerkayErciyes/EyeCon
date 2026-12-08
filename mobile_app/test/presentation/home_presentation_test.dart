import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/services/activity_text.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/pages/object_recognition_page.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

RecognitionRecord _record(RecognitionTrigger trigger) => RecognitionRecord(
  at: DateTime(2026, 5, 1, 14, 5),
  kind: RecognitionKind.object,
  trigger: trigger,
  summary: 'Muhtemelen sandalye.',
);

void main() {
  Future<void> pumpHome(
    WidgetTester tester,
    AppEnvironment env, {
    RecognitionRecord? last,
    Widget home = const HomePage(),
  }) async {
    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final recognitions = InMemoryRecognitionRepository();

    if (last != null) await recognitions.add(last);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          ttsProvider.overrideWithValue(FakeTts()),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(FakeFrameSource()),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          metricsLogProvider.overrideWithValue((_) {}),
          recognitionRepositoryProvider.overrideWithValue(recognitions),
        ],
        child: MaterialApp(home: home),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  group('activity text', () {
    EventLogEntry obstacle(Map<String, Object?> payload) => EventLogEntry(
      at: DateTime(2026, 5, 1, 14, 5),
      type: EventType.obstacle,
      severity: EventSeverity.info,
      payload: payload,
    );

    test('engel satırında mevcut mesafe yazılır', () {
      expect(
        describeEvent(
          obstacle({
            'direction': 'left',
            'class': 'sandalye',
            'distanceMm': 1400,
          }),
        ),
        'Engel: solda sandalye, 1,5 metre',
      );
      expect(
        describeEvent(obstacle({'direction': 'center', 'distanceMm': 600})),
        'Engel: önde, 60 santim',
      );
      expect(describeEvent(obstacle({'direction': 'center'})), 'Engel: önde');
    });
  });

  group('ana ekran', () {
    testWidgets('Son sonuç: kaynak etiketi gözlük', (tester) async {
      await pumpHome(
        tester,
        AppEnvironment.device,
        last: _record(RecognitionTrigger.buttonSingle),
      );

      expect(find.textContaining('Nesne, gözlükten, '), findsOneWidget);
    });

    testWidgets('Son sonuç: kaynak etiketi telefon', (tester) async {
      await pumpHome(
        tester,
        AppEnvironment.phone,
        last: _record(RecognitionTrigger.ui),
      );

      expect(find.textContaining('Nesne, telefondan, '), findsOneWidget);
    });

    testWidgets('Tekrar oku >= 56 dp (moved to the Nesne tanıma screen)', (
      tester,
    ) async {
      await pumpHome(
        tester,
        AppEnvironment.device,
        last: _record(RecognitionTrigger.buttonSingle),
        home: const ObjectRecognitionPage(),
      );

      final button = find.ancestor(
        of: find.text('Tekrar oku'),
        matching: find.bySubtype<ButtonStyleButton>(),
      );

      expect(button, findsOneWidget);
      expect(tester.getSize(button).height, greaterThanOrEqualTo(56));
    });

    testWidgets('bölümler başlık', (tester) async {
      final handle = tester.ensureSemantics();

      await pumpHome(
        tester,
        AppEnvironment.device,
        last: _record(RecognitionTrigger.buttonSingle),
      );

      final labels = find.semantics
          .byPredicate((n) => n.getSemanticsData().flagsCollection.isHeader)
          .evaluate()
          .map((n) => n.getSemanticsData().label)
          .toList();

      expect(labels, ['EyeCon', 'Son sonuç', 'Son etkinlikler']);

      handle.dispose();
    });

    for (final env in [AppEnvironment.device, AppEnvironment.phone]) {
      testWidgets('ekran okuyucu durak sayısı sınırı ($env)', (tester) async {
        final handle = tester.ensureSemantics();

        await pumpHome(tester, env);

        expect(screenReaderStops(tester).length, lessThanOrEqualTo(11));

        handle.dispose();
      });
    }
  });
}
