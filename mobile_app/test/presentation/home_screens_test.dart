import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../fakes/fakes.dart';

/// Home "Ekranlar" section (phone/mock only): three buttons that open UI-03,
/// UI-04 and UI-02 by hand. Nothing real starts and the coordinator is not
/// touched.
void main() {
  late FakeEmergencyCall call;
  late InMemoryEventLogRepository eventLog;
  late FakeTts tts;

  setUp(() {
    call = FakeEmergencyCall();
    eventLog = InMemoryEventLogRepository();
    tts = FakeTts();
  });

  Future<ProviderContainer> pumpHome(
    WidgetTester tester,
    AppEnvironment env, {
    RecognitionRecord? last,
  }) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final recognitions = InMemoryRecognitionRepository();

    if (last != null) await recognitions.add(last);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(FakeFrameSource()),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          emergencyCallPortProvider.overrideWithValue(call),
          eventLogRepositoryProvider.overrideWithValue(eventLog),
          metricsLogProvider.overrideWithValue((_) {}),
          recognitionRepositoryProvider.overrideWithValue(recognitions),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pumpAndSettle();

    return ProviderScope.containerOf(tester.element(find.byType(HomePage)));
  }

  RecognitionRecord record(RecognitionKind kind, String summary) =>
      RecognitionRecord(
        at: DateTime.now(),
        kind: kind,
        trigger: RecognitionTrigger.ui,
        summary: summary,
        payload: kind == RecognitionKind.object
            ? {
                'detections': [
                  {'class': 'bottle', 'confidence': 0.8},
                ],
              }
            : const {},
      );

  Future<void> open(WidgetTester tester, String label) async {
    final button = find.widgetWithText(FilledButton, label);

    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  for (final env in [AppEnvironment.phone, AppEnvironment.mock]) {
    testWidgets('$env: Ekranlar section with three labelled buttons', (
      tester,
    ) async {
      await pumpHome(tester, env);

      expect(find.text('Ekranlar'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Nesne tanıma'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Metin ve barkod'),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'SOS'), findsOneWidget);
    });
  }

  testWidgets('device: no Ekranlar section', (tester) async {
    await pumpHome(tester, AppEnvironment.device);

    expect(find.text('Ekranlar'), findsNothing);
    expect(find.text('Nesne tanıma'), findsNothing);
    expect(find.text('Metin ve barkod'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'SOS'), findsNothing);
  });

  testWidgets('Nesne tanıma without a result: sample data and the label', (
    tester,
  ) async {
    await pumpHome(tester, AppEnvironment.phone);
    await open(tester, 'Nesne tanıma');

    expect(find.text('sandalye · %92'), findsOneWidget);
    expect(find.text('ÖNİZLEME · örnek veri'), findsOneWidget);

    await tester.tap(find.text('Kapat'));
    await tester.pumpAndSettle();

    expect(find.text('Ekranlar'), findsOneWidget);
  });

  testWidgets('Nesne tanıma with a real result: shows it, no label', (
    tester,
  ) async {
    await pumpHome(
      tester,
      AppEnvironment.phone,
      last: record(RecognitionKind.object, 'Görüntüde: şişe.'),
    );
    await open(tester, 'Nesne tanıma');

    expect(find.text('şişe · %80'), findsOneWidget);
    expect(find.text('sandalye · %92'), findsNothing);
    expect(find.textContaining('ÖNİZLEME'), findsNothing);
  });

  testWidgets('Metin ve barkod without a result: sample data and the label', (
    tester,
  ) async {
    await pumpHome(tester, AppEnvironment.phone);
    await open(tester, 'Metin ve barkod');

    expect(find.textContaining('Sütlü çikolata'), findsOneWidget);
    expect(find.text('ÖNİZLEME · örnek veri'), findsOneWidget);
  });

  testWidgets('Metin ve barkod with a real result: shows it, no label', (
    tester,
  ) async {
    await pumpHome(
      tester,
      AppEnvironment.phone,
      last: record(RecognitionKind.text, 'Gerçek okunan metin'),
    );
    await open(tester, 'Metin ve barkod');

    expect(find.textContaining('Gerçek okunan metin'), findsWidgets);
    expect(find.textContaining('Sütlü çikolata'), findsNothing);
    expect(find.textContaining('ÖNİZLEME'), findsNothing);
  });

  testWidgets('SOS is always a preview: no real dependency is called, back '
      'closes, coordinator untouched', (tester) async {
    // Even with a real "last result" around, SOS stays a preview.
    final container = await pumpHome(
      tester,
      AppEnvironment.phone,
      last: record(RecognitionKind.object, 'Görüntüde: şişe.'),
    );

    await open(tester, 'SOS');

    expect(find.text('SOS etkin'), findsOneWidget);
    expect(find.text('ÖNİZLEME · gerçek arama yapılmaz'), findsOneWidget);
    expect(find.text('Kapat'), findsOneWidget);

    expect(call.calls, isEmpty, reason: 'no call');
    expect(call.prepareCount, 0, reason: 'no permission prompt');
    expect(await eventLog.recent(), isEmpty, reason: 'no EventLog');
    expect(tts.spoken, isEmpty);
    expect(container.read(navigationCoordinatorProvider), AppScreen.home);

    // Unlike the real SOS flow, back closes the preview.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('SOS etkin'), findsNothing);
    expect(find.text('Ekranlar'), findsOneWidget);
  });

  testWidgets('Kapat closes the SOS preview', (tester) async {
    await pumpHome(tester, AppEnvironment.phone);
    await open(tester, 'SOS');
    await tester.tap(find.text('Kapat'));
    await tester.pumpAndSettle();

    expect(find.text('SOS etkin'), findsNothing);
  });

  testWidgets('opening a screen does not move the coordinator', (tester) async {
    final container = await pumpHome(tester, AppEnvironment.phone);

    for (final label in ['Nesne tanıma', 'Metin ve barkod']) {
      await open(tester, label);
      expect(container.read(navigationCoordinatorProvider), AppScreen.home);
      await tester.tap(find.text('Kapat'));
      await tester.pumpAndSettle();
    }
  });
}
