import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/domain/services/activity_text.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../fakes/fakes.dart';

/// UI-01: in the device environment every action starts from the glasses, so
/// the manual read/search sections are hidden; phone/mock keep them.
void main() {
  Future<void> pumpHome(
    WidgetTester tester,
    AppEnvironment environment, {
    Widget home = const HomePage(),
  }) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(environment),
          ttsProvider.overrideWithValue(FakeTts()),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(FakeFrameSource()),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
          metricsLogProvider.overrideWithValue((_) {}),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp(home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('device: note shown, manual sections hidden, session kept', (
    tester,
  ) async {
    await pumpHome(tester, AppEnvironment.device);

    expect(find.text('Tüm işlemler gözlükten başlar'), findsOneWidget);
    expect(find.text('Metin Oku'), findsNothing);
    expect(find.text('Eşya Bul'), findsNothing);
    expect(find.text('Başlat'), findsOneWidget, reason: 'session control');
    expect(find.text('Son etkinlikler'), findsOneWidget);
  });

  for (final env in [AppEnvironment.phone, AppEnvironment.mock]) {
    testWidgets('${env.name}: no glasses note; the read action is on its tab', (
      tester,
    ) async {
      await pumpHome(tester, env, home: const AppShell());

      expect(find.text('Tüm işlemler gözlükten başlar'), findsNothing);
      expect(find.text('Metin Oku'), findsNothing, reason: 'not on Home');
      expect(find.text('Başlat'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(ShellBar),
          matching: find.text('Metin ve barkod'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Metin Oku'), findsOneWidget);
    });
  }

  test('relativeTimeText', () {
    final now = DateTime(2026, 11, 9, 12);

    expect(
      relativeTimeText(now, now.subtract(const Duration(seconds: 20))),
      'az önce',
    );
    expect(
      relativeTimeText(now, now.subtract(const Duration(minutes: 2))),
      '2 dk önce',
    );
    expect(
      relativeTimeText(now, now.subtract(const Duration(hours: 3))),
      '3 sa önce',
    );
    expect(
      relativeTimeText(now, now.subtract(const Duration(days: 2))),
      '2 gün önce',
    );
  });
}
