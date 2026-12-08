import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/settings/appearance_page.dart';
import 'package:mobile_app/presentation/pages/settings/contact_page.dart';
import 'package:mobile_app/presentation/pages/settings/sound_page.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

void main() {
  late InMemorySettingsRepository repository;

  setUp(() => repository = InMemorySettingsRepository());

  Future<void> pumpSettings(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(360, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // Release gibi: geliştirici girişi ve sürüm satırı durak eklemez.
          debugOrProfileBuildProvider.overrideWithValue(false),
          settingsRepositoryProvider.overrideWithValue(repository),
          ttsProvider.overrideWithValue(FakeTts()),
          emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp(home: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('kaydırıcı: ad ve değer tek durak, birimiyle okunur', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pumpSettings(tester, const SoundPage());

    for (final name in ['Konuşma hızı', 'Ses düzeyi', 'Titreşim şiddeti']) {
      final node = find.semantics.byPredicate((n) {
        final d = n.getSemanticsData();

        return d.label == name &&
            (d.value.startsWith('yüzde') || d.value == '1,3 kat');
      });

      expect(node, findsOneWidget, reason: name);
    }

    final rate = find.semantics
        .byPredicate((n) => n.getSemanticsData().label == 'Konuşma hızı')
        .evaluate()
        .single
        .getSemanticsData();

    expect(rate.value, '1,3 kat');
    expect(rate.hasAction(SemanticsAction.increase), isTrue);
    expect(rate.hasAction(SemanticsAction.decrease), isTrue);

    handle.dispose();
  });

  testWidgets('acil kişi "Onaylandı"; hiçbir yerde "doğrulandı" yok', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await repository.save(
      UserSettings(
        emergencyName: 'Ayşe',
        emergencyNumber: '+905551112233',
        emergencyVerifiedAt: DateTime(2026, 1, 1),
      ),
    );
    await pumpSettings(tester, const ContactPage());

    expect(find.text('Onaylandı: Ayşe, +905551112233'), findsOneWidget);

    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '');

    expect(texts.any((t) => t.toLowerCase().contains('doğrula')), isFalse);
    expect(
      screenReaderStops(tester).any((l) => l.toLowerCase().contains('doğrula')),
      isFalse,
    );

    handle.dispose();
  });

  testWidgets('ekran okuyucu durak sayısı: başlık, uyarı, altı satır', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pumpSettings(tester, const SettingsPage());

    expect(screenReaderStops(tester).length, lessThanOrEqualTo(9));

    handle.dispose();
  });

  group('görünüm seçimi', _appearanceGroup);
}

void _appearanceGroup() {
  late InMemorySettingsRepository repository;

  setUp(() => repository = InMemorySettingsRepository());

  Future<void> pump(
    WidgetTester tester, {
    bool systemHighContrast = false,
  }) async {
    tester.view.physicalSize = const Size(360, 4000);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(highContrast: systemHighContrast);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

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
        child: const MaterialApp(home: AppearancePage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool selected(WidgetTester tester, String label) {
    final group = tester.widget<RadioGroup<AppAppearance>>(
      find.byType(RadioGroup<AppAppearance>),
    );
    final value = label == 'Koyu' ? AppAppearance.dark : AppAppearance.light;

    return group.groupValue == value;
  }

  testWidgets('Görünüm: varsayılan Koyu; Açık seçilince kaydedilir', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('Görünüm'), findsOneWidget);
    expect(find.text('Yüksek karşıtlık'), findsNothing);
    expect(selected(tester, 'Koyu'), isTrue);
    expect(selected(tester, 'Açık'), isFalse);

    await tester.tap(find.text('Açık'));
    await tester.pumpAndSettle();

    expect(selected(tester, 'Açık'), isTrue);
    expect((await repository.load()).appearance, AppAppearance.light);
  });

  testWidgets('sistem yüksek karşıtlık bayrağı seçimi değiştirmez', (
    tester,
  ) async {
    await pump(tester, systemHighContrast: true);

    expect(selected(tester, 'Koyu'), isTrue);
  });
}
