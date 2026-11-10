import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/navigation/navigation_host.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../fakes/fakes.dart';

/// Real flow, phone environment: the Home "Elle başlat" buttons start the REAL
/// controllers (fake camera / detector / OCR underneath); the real
/// NavigationHost + NavigationCoordinator open UI-03 / UI-04 by themselves and
/// return to Home when the work ends.
///
/// What this proves: the wiring Home button -> controller -> coordinator ->
/// host route -> Home. What it cannot prove: the phone's real camera, real
/// timing (the hold is shortened here) or on-device rendering.
void main() {
  late FakeFrameSource frames;
  late FakeTextReader reader;
  late FakeTts tts;
  late FakeDetector detector;

  setUp(() {
    detector = FakeDetector()..autoResult = [];
    frames = FakeFrameSource();
    reader = FakeTextReader();
    tts = FakeTts();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final key = GlobalKey<NavigatorState>();

    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.phone),
          navigationTimingProvider.overrideWithValue(
            const NavigationTiming(holdAfter: Duration(seconds: 1)),
          ),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(frames),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(detector),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(reader),
          barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
          metricsLogProvider.overrideWithValue((_) {}),
        ],
        child: MaterialApp(
          navigatorKey: key,
          builder: (context, child) =>
              NavigationHost(navigatorKey: key, child: child!),
          home: const HomePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The coordinator is created by the app shell in production; reading it here
    // starts its listeners exactly as the shell does.
    ProviderScope.containerOf(
      tester.element(find.byType(HomePage)),
    ).read(navigationCoordinatorProvider);

    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();
  }

  Future<void> tapManual(WidgetTester tester, String label) async {
    final button = find.widgetWithText(FilledButton, label);

    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
  }

  testWidgets('Metin Oku opens UI-04 by itself and returns to Home', (
    tester,
  ) async {
    reader.result = 'Merhaba dünya';
    await pumpApp(tester);

    expect(find.text('Metin ve barkod'), findsNWidgets(1)); // Home button only

    await tapManual(tester, 'Metin Oku');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    // UI-04 is up: its app bar title and the reading result.
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Metin ve barkod'),
      ),
      findsOneWidget,
    );
    expect(find.text('Basılı metin bulundu'), findsOneWidget);

    // Reading ended; after the hold the coordinator sends the app back Home.
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Metin ve barkod'),
      ),
      findsNothing,
    );
    expect(find.text('EyeCon'), findsOneWidget);
    expect(find.text('Çalışıyor'), findsOneWidget);
  });

  testWidgets('Nesne tanı opens UI-03 by itself and returns to Home', (
    tester,
  ) async {
    await pumpApp(tester);

    await tapManual(tester, 'Nesne tanı');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Nesne tanıma'),
      ),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Nesne tanıma'),
      ),
      findsNothing,
    );
    expect(find.text('EyeCon'), findsOneWidget);
  });
}
