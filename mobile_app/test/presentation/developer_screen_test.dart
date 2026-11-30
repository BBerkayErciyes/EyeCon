import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_version.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/diagnostics/scan_observers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/diagnostics_page.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

void main() {
  late InMemorySettingsRepository repository;

  setUp(() => repository = InMemorySettingsRepository());

  List<Override> overrides({bool release = true}) => [
    appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
    debugOrProfileBuildProvider.overrideWithValue(!release),
    settingsRepositoryProvider.overrideWithValue(repository),
    ttsProvider.overrideWithValue(FakeTts()),
    hapticProvider.overrideWithValue(FakeHaptic()),
    emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
    deviceRepositoryProvider.overrideWithValue(InMemoryDeviceRepository()),
    secretStoreProvider.overrideWithValue(InMemorySecretStore()),
    metricsLogProvider.overrideWithValue((_) {}),
  ];

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    bool release = true,
    double scale = 1.0,
  }) async {
    tester.view.physicalSize = const Size(360, 4000);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(release: release),
        child: MaterialApp(home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('appVersion pubspec.yaml ile aynı', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    expect(pubspec, contains('version: $appVersion+'));
  });

  group('erişim', () {
    testWidgets('release: giriş gizli, sürüm satırı ekran okuyucuda yok', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(tester, const SettingsPage());

      expect(find.text('Geliştirici seçenekleri'), findsNothing);
      expect(
        screenReaderStops(tester).where((l) => l.contains('Sürüm')),
        isEmpty,
      );
      expect(find.text('Sürüm $appVersion'), findsOneWidget);

      handle.dispose();
    });

    testWidgets('debug/profile: giriş görünür', (tester) async {
      await pump(tester, const SettingsPage(), release: false);

      expect(find.text('Geliştirici seçenekleri'), findsOneWidget);
    });

    testWidgets('7 ardışık dokunuş geliştirici modunu açar ve kalıcıdır', (
      tester,
    ) async {
      await pump(tester, const SettingsPage());

      for (var i = 0; i < 6; i++) {
        await tester.tap(find.text('Sürüm $appVersion'));
      }
      await tester.pump();

      expect(find.text('Geliştirici seçenekleri'), findsNothing);

      await tester.tap(find.text('Sürüm $appVersion'));
      await tester.pumpAndSettle();

      expect(find.text('Geliştirici seçenekleri'), findsOneWidget);
      expect((await repository.load()).developerMode, isTrue);
    });

    testWidgets('dokunuşlar arası 2 sn geçerse sayaç sıfırlanır', (
      tester,
    ) async {
      await pump(tester, const SettingsPage());

      for (var i = 0; i < 4; i++) {
        await tester.tap(find.text('Sürüm $appVersion'));
      }
      await tester.pump(const Duration(seconds: 3));

      for (var i = 0; i < 4; i++) {
        await tester.tap(find.text('Sürüm $appVersion'));
      }
      await tester.pumpAndSettle();

      expect(find.text('Geliştirici seçenekleri'), findsNothing);
    });

    testWidgets('kayıtlı geliştirici modu release ortamında girişi gösterir', (
      tester,
    ) async {
      await repository.save(const UserSettings(developerMode: true));
      await pump(tester, const SettingsPage());

      expect(find.text('Geliştirici seçenekleri'), findsOneWidget);
    });
  });

  group('ekran', () {
    testWidgets('bölüm başlıkları, veri yok ve 2.0x ölçekte taşma yok', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(tester, const DiagnosticsPage(), scale: 2.0);

      final headers = find.semantics
          .byPredicate((n) => n.getSemanticsData().flagsCollection.isHeader)
          .evaluate()
          .map((n) => n.getSemanticsData().label)
          .toList();

      for (final h in [
        'Bağlantı',
        'Protokol',
        'Sayaçlar',
        'Olay günlüğü',
        'Model ve performans',
      ]) {
        expect(headers, contains(h));
      }

      await tester.scrollUntilVisible(
        find.textContaining('Son çıkarım'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Son çıkarım: veri yok'), findsOneWidget);
      expect(tester.takeException(), isNull);

      handle.dispose();
    });

    testWidgets('Kopyala: panoya redakte edilmiş metin gider', (tester) async {
      String? clipboard;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }

        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await pump(tester, const DiagnosticsPage());

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DiagnosticsPage)),
      );

      container
          .read(diagnosticsLogProvider)
          .add('SOS', 'aranıyor +90 555 111 22 33, parola: abc12345');

      await tester.tap(find.text('Kopyala'));
      await tester.pumpAndSettle();

      expect(clipboard, isNotNull);
      expect(clipboard, contains('[numara]'));
      expect(clipboard, isNot(contains('555')));
      expect(clipboard, isNot(contains('abc12345')));
      expect(find.text('Kopyalandı'), findsOneWidget);
    });

    testWidgets('istatistikler görünür, sıfırla yalnız sayaçları temizler', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(tester, const DiagnosticsPage(), scale: 2.0);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DiagnosticsPage)),
      );
      final log = container.read(diagnosticsLogProvider);
      final collector = container.read(diagnosticsCollectorProvider);

      log.add('x', 'eski olay');
      captureObserver!(const Duration(milliseconds: 2500), false);
      captureObserver!(const Duration(milliseconds: 4000), true);
      collector.recordInference(100);

      await tester.pump(const Duration(seconds: 2));
      await tester.scrollUntilVisible(
        find.textContaining('Yakalama zaman aşımı oranı'),
        300,
        scrollable: find.byType(Scrollable).first,
      );

      expect(
        find.text('Yakalama zaman aşımı oranı: %50.0 (2 yakalama)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Yakalama 2 sn üstü (SRS hedefi): 2'),
        findsOneWidget,
      );
      expect(find.textContaining('Yakalama 4 sn ve üstü'), findsOneWidget);
      expect(
        find.textContaining('Burst başına kare: veri yok'),
        findsOneWidget,
      );
      expect(find.textContaining('Çıkarım süresi (ms): n=1'), findsOneWidget);

      // Her satır tek durak: birleştirilmiş etiket başına bir kez.
      final stops = screenReaderStops(tester);

      expect(
        stops.where((l) => l.startsWith('Yakalama zaman aşımı oranı')),
        hasLength(1),
      );

      await tester.tap(find.text('Sayaçları sıfırla'));
      await tester.pump(const Duration(seconds: 2));

      expect(collector.captureStats.total, 0);
      expect(collector.inferenceStats.isEmpty, isTrue);
      expect(
        find.text('Yakalama zaman aşımı oranı: veri yok (0 yakalama)'),
        findsOneWidget,
      );
      expect(log.export(), contains('eski olay'));
      expect(log.export(), contains('sayaçlar sıfırlandı'));
      expect(tester.takeException(), isNull);

      handle.dispose();
    });

    testWidgets('Kopyala çıktısında istatistik özeti var', (tester) async {
      String? clipboard;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }

        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await pump(tester, const DiagnosticsPage());

      captureObserver!(const Duration(milliseconds: 1200), false);
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('Kopyala'));
      await tester.pumpAndSettle();

      expect(clipboard, contains('Yakalama istatistiği: 1 yakalama'));
      expect(clipboard, contains('Yakalama süresi (ms): n=1 min=1200'));
      expect(clipboard, contains('Çıkarım süresi (ms): veri yok'));
    });

    testWidgets('barkod tarama süresi ve ürün sorgusu sayaçları görünür', (
      tester,
    ) async {
      await pump(tester, const DiagnosticsPage(), scale: 2.0);

      barcodeScanObserver!(const Duration(milliseconds: 90), true);
      productLookupObserver!(ProductLookupOutcome.found);
      productCacheHitObserver!();

      await tester.pump(const Duration(seconds: 2));
      await tester.scrollUntilVisible(
        find.textContaining('Ürün sorgusu:'),
        300,
        scrollable: find.byType(Scrollable).first,
      );

      expect(
        find.textContaining('Barkod tarama (ms): n=1 min=90'),
        findsOneWidget,
      );
      expect(find.textContaining('Ürün sorgusu: bulundu 1'), findsOneWidget);
      expect(find.textContaining('önbellek isabeti 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mock ortamında yeniden dene düğmesi yok', (tester) async {
      await pump(tester, const DiagnosticsPage());

      expect(find.text('Bağlantıyı yeniden dene'), findsNothing);
    });
  });
}
