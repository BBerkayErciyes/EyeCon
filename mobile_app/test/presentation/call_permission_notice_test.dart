import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/background_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/background_ports.dart';
import 'package:mobile_app/presentation/pages/settings/contact_page.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

/// A2/A3: a verified contact without CALL_PHONE gets a persistent warning in
/// Settings and the permission is asked again when the screen is shown.
void main() {
  const warning = 'Acil durum araması için telefon izni gerekli.';

  final verified = UserSettings(
    emergencyName: 'Ayşe',
    emergencyNumber: '+905551112233',
    emergencyVerifiedAt: DateTime(2026, 1, 1),
  );

  late FakeEmergencyCall call;
  late FakePermissionSettings permissionSettings;

  Future<void> pump(WidgetTester tester, UserSettings settings) async {
    call = FakeEmergencyCall();
    permissionSettings = FakePermissionSettings();
    tester.view.physicalSize = const Size(900, 8000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> show(
    WidgetTester tester,
    UserSettings settings, {
    bool granted = false,
    bool permanent = false,
  }) async {
    await pump(tester, settings);
    call.permissionGranted = granted;
    if (permanent) permissionSettings.permanent.add(AppPermission.callPhone);

    await tester.pumpWidget(
      ProviderScope(
        overrides: withFakeTts([
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(settings),
          ),
          emergencyCallPortProvider.overrideWithValue(call),
          permissionSettingsProvider.overrideWithValue(permissionSettings),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ]),
        child: const MaterialApp(home: ContactPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('verified contact, no permission: warning, asked again once', (
    tester,
  ) async {
    await show(tester, verified);

    expect(find.text(warning), findsOneWidget);
    expect(find.bySemanticsLabel(warning), findsOneWidget);
    expect(call.prepareCount, 1);
    expect(find.text('İzin ver'), findsOneWidget);
  });

  testWidgets(
    'permanently denied: no new dialog, "Ayarları aç" opens settings',
    (tester) async {
      await show(tester, verified, permanent: true);

      expect(call.prepareCount, 0);
      expect(find.text(warning), findsOneWidget);

      await tester.tap(find.text('Ayarları aç'));
      await tester.pumpAndSettle();

      expect(permissionSettings.openCount, 1);
    },
  );

  testWidgets('permission granted: no warning, no extra ask', (tester) async {
    await show(tester, verified, granted: true);

    expect(find.text(warning), findsNothing);
    expect(call.prepareCount, 0);
  });

  testWidgets('no verified contact: no warning, no ask', (tester) async {
    await show(tester, const UserSettings());

    expect(find.text(warning), findsNothing);
    expect(call.prepareCount, 0);
  });
}
