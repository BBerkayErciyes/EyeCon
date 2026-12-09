import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/services/allergen_labels.dart';
import 'package:mobile_app/presentation/pages/settings/product_page.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

void main() {
  late InMemorySettingsRepository repository;

  setUp(() => repository = InMemorySettingsRepository());

  Future<void> pump(
    WidgetTester tester, {
    bool configured = true,
    double scale = 1.0,
  }) async {
    tester.view.physicalSize = const Size(360, 6000);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          debugOrProfileBuildProvider.overrideWithValue(false),
          productLookupConfiguredProvider.overrideWithValue(configured),
          settingsRepositoryProvider.overrideWithValue(repository),
          ttsProvider.overrideWithValue(FakeTts()),
          emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: const MaterialApp(home: ProductPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder lookupSwitch() =>
      find.widgetWithText(SwitchListTile, 'Ürün bilgisi sorgusu');

  testWidgets('section: header, default off, attribution, one merged stop', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(tester);

    final headers = find.semantics
        .byPredicate((n) => n.getSemanticsData().flagsCollection.isHeader)
        .evaluate()
        .map((n) => n.getSemanticsData().label)
        .toList();

    expect(headers.any((l) => l.startsWith('Ürün bilgisi')), isTrue);
    expect(tester.widget<SwitchListTile>(lookupSwitch()).value, isFalse);
    expect(
      find.textContaining('Open Food Facts (openfoodfacts.org)'),
      findsOneWidget,
    );
    expect(find.textContaining('CC BY-SA'), findsOneWidget);

    final stops = screenReaderStops(tester);

    expect(
      stops.where((l) => l.contains('Ürün bilgisi sorgusu')),
      hasLength(1),
      reason: 'switch + explanation merged',
    );
    expect(stops.length, lessThanOrEqualTo(6));

    handle.dispose();
  });

  testWidgets('turning on asks first; Vazgeç has the focus and keeps it off', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(lookupSwitch());
    await tester.pumpAndSettle();

    expect(find.textContaining('Kişisel veri gönderilmez'), findsOneWidget);

    final cancel = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Vazgeç'),
    );
    final accept = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Aç'),
    );

    expect(cancel.autofocus, isTrue);
    expect(accept.autofocus, isFalse);

    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();

    expect((await repository.load()).productLookupEnabled, isFalse);
    expect(tester.widget<SwitchListTile>(lookupSwitch()).value, isFalse);
  });

  testWidgets('only "Aç" turns it on; turning off needs no question', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(lookupSwitch());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aç'));
    await tester.pumpAndSettle();

    expect((await repository.load()).productLookupEnabled, isTrue);
    expect(tester.widget<SwitchListTile>(lookupSwitch()).value, isTrue);

    await tester.tap(lookupSwitch());
    await tester.pumpAndSettle();

    expect(find.text('Vazgeç'), findsNothing);
    expect((await repository.load()).productLookupEnabled, isFalse);
  });

  testWidgets('not configured: switch disabled with the reason', (
    tester,
  ) async {
    await pump(tester, configured: false);

    expect(tester.widget<SwitchListTile>(lookupSwitch()).onChanged, isNull);
    expect(
      find.textContaining('İletişim adresi yapılandırılmadı'),
      findsOneWidget,
    );

    await tester.tap(lookupSwitch(), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.text('Vazgeç'), findsNothing);
    expect((await repository.load()).productLookupEnabled, isFalse);
  });

  testWidgets('allergen page: 14 labelled rows, selection persists', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(tester);
    await tester.tap(find.text('Alerjenlerim'));
    await tester.pumpAndSettle();

    expect(
      find.byType(CheckboxListTile),
      findsNWidgets(kAllergenLabelsTr.length),
    );

    for (final box in tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    )) {
      expect(
        tester.getSize(find.byWidget(box)).height,
        greaterThanOrEqualTo(48),
      );
    }

    await tester.tap(find.text('süt'));
    await tester.tap(find.text('yumurta'));
    await tester.pumpAndSettle();

    expect((await repository.load()).allergenProfile, ['en:eggs', 'en:milk']);
    expect(
      screenReaderStops(tester).where((l) => l.contains('süt')),
      isNotEmpty,
    );

    await tester.tap(find.text('süt'));
    await tester.pumpAndSettle();

    expect((await repository.load()).allergenProfile, ['en:eggs']);

    handle.dispose();
  });

  testWidgets('2.0x scale: no overflow in the section or the allergen page', (
    tester,
  ) async {
    await pump(tester, scale: 2.0);
    // At this scale the row is below the fold of the lazy list.
    await tester.scrollUntilVisible(
      find.text('Alerjenlerim'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alerjenlerim'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('allergen row subtitle shows the count', (tester) async {
    await pump(tester);

    expect(find.text('Seçili alerjen yok'), findsOneWidget);

    await tester.tap(find.text('Alerjenlerim'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('susam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Geri'));
    await tester.pumpAndSettle();

    expect(find.text('1 alerjen seçili'), findsOneWidget);
  });
}
