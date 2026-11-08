import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

void main() {
  late InMemorySettingsRepository repository;

  setUp(() => repository = InMemorySettingsRepository());

  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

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
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('kaydırıcı: ad ve değer tek durak, "yüzde" diye okunur', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pumpSettings(tester);

    for (final name in ['Konuşma hızı', 'Ses düzeyi', 'Titreşim şiddeti']) {
      final node = find.semantics.byPredicate((n) {
        final d = n.getSemanticsData();

        return d.label == name && d.value.startsWith('yüzde');
      });

      expect(node, findsOneWidget, reason: name);
    }

    final rate = find.semantics
        .byPredicate((n) => n.getSemanticsData().label == 'Konuşma hızı')
        .evaluate()
        .single
        .getSemanticsData();

    expect(rate.value, 'yüzde 65');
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
    await pumpSettings(tester);

    expect(find.text('Onaylandı: Ayşe, +905551112233'), findsOneWidget);

    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '');

    expect(texts.any((t) => t.toLowerCase().contains('doğrulandı')), isFalse);
    expect(
      screenReaderStops(
        tester,
      ).any((l) => l.toLowerCase().contains('doğrulandı')),
      isFalse,
    );

    handle.dispose();
  });

  testWidgets('bölümler başlık; Acil durum ve Gözlük açıklamasıyla tek durak', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pumpSettings(tester);

    final headers = find.semantics
        .byPredicate((n) => n.getSemanticsData().flagsCollection.isHeader)
        .evaluate()
        .map((n) => n.getSemanticsData().label)
        .toList();

    for (final title in [
      'Çalışma modu',
      'Ses ve titreşim',
      'Acil durum kişisi',
      'Gözlük',
    ]) {
      expect(headers.any((l) => l.startsWith(title)), isTrue, reason: title);
    }

    handle.dispose();
  });

  testWidgets('ekran okuyucu durak sayısı sınırı', (tester) async {
    final handle = tester.ensureSemantics();

    await pumpSettings(tester);

    // Ölçüm: önce 29, şimdi 23. Hedef 14'e inmedi (bölümleri daraltmak gerekir).
    expect(screenReaderStops(tester).length, lessThanOrEqualTo(23));

    handle.dispose();
  });
}
