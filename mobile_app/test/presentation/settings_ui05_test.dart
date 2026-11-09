import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';

/// UI-05: wireframe row order first, the rest grouped below the footer.
void main() {
  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 8000);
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
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text).first).dy;

  testWidgets('sections follow the wireframe order, extras come last', (
    tester,
  ) async {
    await pump(tester);

    const order = [
      'Ses ve titreşim',
      'Görünüm',
      'Çalışma modu',
      'Gözlük',
      'Acil durum kişisi',
      'Bir kez ayarlanır; ekran okuyuculu kullanıcı ya da bir yardımcı tarafından.',
      'Ürün bilgisi',
      'Arka planda çalışma',
      'Kurulum',
    ];

    final tops = [for (final label in order) top(tester, label)];

    for (var i = 1; i < tops.length; i++) {
      expect(tops[i], greaterThan(tops[i - 1]), reason: order[i]);
    }
  });

  testWidgets('every earlier setting is still present', (tester) async {
    await pump(tester);

    expect(find.text('Yüksek karşıtlık'), findsOneWidget);
    expect(find.text('Örnek konuş'), findsOneWidget);
    expect(find.text('Arka planda çalışma'), findsOneWidget);
    expect(find.text('Kurulumu yeniden çalıştır'), findsOneWidget);
    // No data source for an audio output setting: not invented.
    expect(find.text('Ses çıkışı'), findsNothing);
  });
}
