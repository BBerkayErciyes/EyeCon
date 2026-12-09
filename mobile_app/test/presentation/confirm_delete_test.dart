import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/settings/contact_page.dart';

import '../fakes/fakes.dart';

void main() {
  late InMemorySettingsRepository repository;

  setUp(() => repository = InMemorySettingsRepository());

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await repository.save(
      UserSettings(
        emergencyName: 'Ayşe',
        emergencyNumber: '+905551112233',
        emergencyVerifiedAt: DateTime(2026, 1, 1),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          ttsProvider.overrideWithValue(FakeTts()),
          emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: const MaterialApp(home: ContactPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Kişiyi sil: Vazgeç silmez, odak Vazgeç\'te, düğmeler >= 48 dp', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Kişiyi sil'));
    await tester.pumpAndSettle();

    expect(find.text('Acil durum kişisi silinsin mi?'), findsOneWidget);
    expect(find.textContaining('SOS arama yapamaz'), findsOneWidget);

    for (final finder in [
      find.widgetWithText(TextButton, 'Vazgeç'),
      find.widgetWithText(FilledButton, 'Sil'),
    ]) {
      expect(tester.getSize(finder).height, greaterThanOrEqualTo(48));
    }

    final cancel = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Vazgeç'),
    );

    expect(cancel.autofocus, isTrue);

    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();

    expect((await repository.load()).emergencyNumber, '+905551112233');
  });

  testWidgets('Kişiyi sil: Sil silir', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Kişiyi sil'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sil'));
    await tester.pumpAndSettle();

    expect((await repository.load()).emergencyNumber, isEmpty);
  });
}
