import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/background_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/ports/background_ports.dart';
import 'package:mobile_app/presentation/pages/settings/glasses_page.dart';

import '../fakes/fakes.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    FakeBatteryOptimization battery,
  ) async {
    tester.view.physicalSize = const Size(360, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          ttsProvider.overrideWithValue(FakeTts()),
          emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          batteryOptimizationProvider.overrideWithValue(battery),
        ],
        child: const MaterialApp(home: GlassesPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('kısıtlıysa başlık, açıklama ve >= 48 dp düğme görünür', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(tester, FakeBatteryOptimization());

    expect(find.text('Arka planda çalışma'), findsOneWidget);
    expect(find.textContaining('Pil kısıtlaması açık'), findsOneWidget);

    final button = find.widgetWithText(OutlinedButton, 'Pil ayarını aç');

    expect(button, findsOneWidget);
    expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    expect(
      tester.getSemantics(button),
      matchesSemantics(
        label: 'Pil ayarını aç',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        isEnabled: true,
        hasEnabledState: true,
        isFocusable: true,
      ),
    );

    handle.dispose();
  });

  testWidgets('düğme yalnızca basılınca muafiyet penceresini açar', (
    tester,
  ) async {
    final battery = FakeBatteryOptimization();

    await pump(tester, battery);

    expect(battery.requests, 0, reason: 'otomatik istenmemeli');

    await tester.tap(find.text('Pil ayarını aç'));
    await tester.pumpAndSettle();

    expect(battery.requests, 1);
    expect(find.textContaining('Pil kısıtlaması kapalı'), findsOneWidget);
    expect(find.text('Pil ayarını aç'), findsNothing);
  });

  testWidgets('kısıtlama yoksa düğme gösterilmez', (tester) async {
    await pump(
      tester,
      FakeBatteryOptimization()..current = BatteryOptimization.notRequired,
    );

    expect(find.text('Arka planda çalışma'), findsOneWidget);
    expect(find.text('Pil ayarını aç'), findsNothing);
  });
}
