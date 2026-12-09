import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/presentation/pages/sos_page.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/presentation/pages/diagnostics_page.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';

/// Developer "Ekran önizleme": sample data only, no side effects, developer
/// screen only.
void main() {
  late FakeEmergencyCall call;
  late InMemoryEventLogRepository eventLog;
  late FakeTts tts;

  setUp(() {
    call = FakeEmergencyCall();
    eventLog = InMemoryEventLogRepository();
    tts = FakeTts();
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget home, {
    bool release = false,
  }) async {
    tester.view.physicalSize = const Size(900, 8000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.phone),
          debugOrProfileBuildProvider.overrideWithValue(!release),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          emergencyCallPortProvider.overrideWithValue(call),
          eventLogRepositoryProvider.overrideWithValue(eventLog),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          metricsLogProvider.overrideWithValue((_) {}),
        ],
        child: MaterialApp(home: home),
      ),
    );
    await tester.pumpAndSettle();

    return ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
  }

  testWidgets('developer screen lists the preview buttons', (tester) async {
    await pump(tester, const DiagnosticsPage());

    expect(find.text('Ekran önizleme'), findsOneWidget);

    for (final label in [
      'SOS (UI-02)',
      'Nesne tanıma (UI-03)',
      'Metin ve barkod (UI-04): örnek metin',
      'Metin ve barkod (UI-04): barkod bulundu',
      'Metin ve barkod (UI-04): barkod yok',
    ]) {
      await tester.ensureVisible(find.text(label));
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('SOS preview: label, sample data, no side effects, back closes', (
    tester,
  ) async {
    final container = await pump(tester, const DiagnosticsPage());

    await tester.ensureVisible(find.text('SOS (UI-02)'));
    await tester.tap(find.text('SOS (UI-02)'));
    await tester.pumpAndSettle();

    expect(find.byType(SosPage), findsOneWidget);
    expect(find.textContaining('ÖNİZLEME'), findsOneWidget);
    expect(find.text('Acil kişi: Örnek Kişi (onaylandı)'), findsOneWidget);

    // No real call, no event log entry, nothing spoken, coordinator untouched.
    expect(call.calls, isEmpty);
    expect(call.prepareCount, 0);
    expect(await eventLog.recent(), isEmpty);
    expect(tts.spoken, isEmpty);
    expect(container.read(navigationCoordinatorProvider), AppScreen.home);

    // Unlike the real SOS flow, the preview closes with back.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(SosPage), findsNothing);
    expect(find.text('Ekran önizleme'), findsOneWidget);
  });

  testWidgets('object preview shows the sample row', (tester) async {
    await pump(tester, const DiagnosticsPage());

    await tester.ensureVisible(find.text('Nesne tanıma (UI-03)'));
    await tester.tap(find.text('Nesne tanıma (UI-03)'));
    await tester.pumpAndSettle();

    expect(find.text('Sandalye, solda, yaklaşık 1,5 metre'), findsOneWidget);
    expect(find.textContaining('ÖNİZLEME'), findsOneWidget);

    await tester.tap(find.text('Kapat'));
    await tester.pumpAndSettle();

    expect(find.text('Nesne tanıma'), findsNothing);
  });

  testWidgets('text previews: sample text, barcode found, no barcode', (
    tester,
  ) async {
    await pump(tester, const DiagnosticsPage());

    Future<void> open(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    Future<void> close() async {
      await tester.tap(find.text('Kapat'));
      await tester.pumpAndSettle();
    }

    await open('Metin ve barkod (UI-04): örnek metin');
    expect(find.textContaining('Okunan metin, '), findsOneWidget);
    expect(find.textContaining('Sütlü çikolata'), findsOneWidget);
    await close();

    await open('Metin ve barkod (UI-04): barkod bulundu');
    expect(find.textContaining('Okunan barkod, '), findsOneWidget);
    await close();

    await open('Metin ve barkod (UI-04): barkod yok');
    expect(find.text('Metin bulunamadı.'), findsOneWidget);
    await close();

    expect(await eventLog.recent(), isEmpty);
  });

  testWidgets('normal user path: settings in release has no preview', (
    tester,
  ) async {
    await pump(tester, const SettingsPage(), release: true);

    expect(find.text('Ekran önizleme'), findsNothing);
    expect(find.text('Geliştirici seçenekleri'), findsNothing);
  });
}
