import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/navigation/navigation_host.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/presentation/pages/settings/contact_page.dart';
import 'package:mobile_app/presentation/pages/sos_page.dart';

import '../fakes/fakes.dart';

const _calling = SosStatus(
  phase: SosPhase.calling,
  episode: 1,
  contactName: 'Ayşe',
);
const _placed = SosStatus(
  phase: SosPhase.placed,
  episode: 1,
  contactName: 'Ayşe',
);
const _noContact = SosStatus(
  phase: SosPhase.failed,
  episode: 1,
  failure: SosFailure.noContact,
);
const _noPermission = SosStatus(
  phase: SosPhase.failed,
  episode: 1,
  failure: SosFailure.noCallPermission,
  contactName: 'Ayşe',
);

/// E4 SOS screen.
void main() {
  late StreamController<SosStatus> statuses;
  late FakeEmergencyCall call;

  setUp(() {
    statuses = StreamController<SosStatus>.broadcast();
    call = FakeEmergencyCall();
  });
  tearDown(() => statuses.close());

  List<Override> overrides(AppEnvironment env) => [
    appEnvironmentProvider.overrideWithValue(env),
    sosStatusProvider.overrideWith((ref) => statuses.stream),
    recognitionBusyProvider.overrideWith((ref) => const Stream<bool>.empty()),
    ttsProvider.overrideWithValue(FakeTts()),
    hapticProvider.overrideWithValue(FakeHaptic()),
    emergencyCallPortProvider.overrideWithValue(call),
    settingsRepositoryProvider.overrideWithValue(InMemorySettingsRepository()),
    deviceRepositoryProvider.overrideWithValue(InMemoryDeviceRepository()),
    secretStoreProvider.overrideWithValue(InMemorySecretStore()),
  ];

  Future<void> emit(WidgetTester tester, SosStatus status) async {
    statuses.add(status);
    await tester.pump();
    await tester.pump();
    // Not pumpAndSettle: the duration counter keeps ticking.
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
  }

  Future<void> pump(
    WidgetTester tester, {
    SosStatus? first,
    ThemeData? theme,
    Size size = const Size(411, 891),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(AppEnvironment.device),
        child: MaterialApp(
          theme: theme ?? AppThemes.dark,
          home: const SosPage(),
        ),
      ),
    );

    if (first != null) await emit(tester, first);
  }

  /// The real flow: coordinator, host and a page under the SOS screen.
  Future<ProviderContainer> pumpHost(
    WidgetTester tester,
    AppEnvironment env,
  ) async {
    final key = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(env),
        child: MaterialApp(
          theme: AppThemes.dark,
          navigatorKey: key,
          builder: (context, child) =>
              NavigationHost(navigatorKey: key, child: child!),
          home: const Scaffold(body: Text('ana')),
        ),
      ),
    );

    return ProviderScope.containerOf(tester.element(find.text('ana')));
  }

  List<String> order(WidgetTester tester) => [
    for (final n in tester.semantics.simulatedAccessibilityTraversal())
      n.getSemanticsData().label,
  ];

  testWidgets('no data yet: only SOS, no invented lines', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester);
    expect(order(tester), ['SOS']);
    handle.dispose();
  });

  testWidgets('reading order while calling: no button at all', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester, first: _calling);

    final labels = order(tester);

    expect(labels, hasLength(4));
    expect(labels[0], 'SOS. Aranıyor: Ayşe');
    expect(labels[1], 'Acil kişi: Ayşe (onaylandı)');
    expect(labels[2], matches(r'^Gözlükten başlatıldı, \d\d:\d\d$'));
    expect(labels[3], 'Aramayı telefonun arama ekranından kapatabilirsiniz.');
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    handle.dispose();
  });

  testWidgets('placed: duration counts, then Kapat; nothing is live', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(tester, first: _placed);
    await tester.pump(const Duration(seconds: 12));

    expect(find.text('Arama başlatıldı: Ayşe'), findsOneWidget);
    expect(find.text('Süre yaklaşık 12 saniye'), findsOneWidget);
    expect(order(tester).last, 'Kapat');
    expect(
      find.semantics.byPredicate(
        (n) => n.getSemanticsData().flagsCollection.isLiveRegion,
      ),
      findsNothing,
    );
    handle.dispose();
  });

  testWidgets('no contact: reason, Acil kişi ekle before Kapat', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(tester, first: _noContact);

    final labels = order(tester);

    expect(labels.take(2), ['SOS. Arama yapılamadı', 'Kayıtlı acil kişi yok.']);
    expect(labels.sublist(labels.length - 2), ['Acil kişi ekle', 'Kapat']);
    expect(find.textContaining('onaylandı'), findsNothing);
    handle.dispose();
  });

  testWidgets('no permission: reason, no contact button', (tester) async {
    await pump(tester, first: _noPermission);
    expect(find.textContaining('Arama izni yok'), findsOneWidget);
    expect(find.text('Acil kişi ekle'), findsNothing);
  });

  testWidgets('dry run never claims a call', (tester) async {
    await pump(
      tester,
      first: const SosStatus(
        phase: SosPhase.placed,
        episode: 1,
        contactName: 'Ayşe',
        dryRun: true,
      ),
    );
    expect(find.text('Deneme modu, arama yapılmaz'), findsOneWidget);
    expect(find.textContaining('Süre'), findsNothing);
    expect(find.textContaining('Ayşe'), findsNothing);
  });

  testWidgets(
    'back hides the screen while calling; the outcome keeps it hidden',
    (tester) async {
      await pumpHost(tester, AppEnvironment.device);
      await emit(tester, _calling);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SosPage), findsNothing);

      await emit(tester, _noPermission);
      expect(find.byType(SosPage), findsNothing);
      expect(find.text('ana'), findsOneWidget);
    },
  );

  testWidgets(
    'Kapat closes; a new SOS opens again and Kapat is there at once',
    (tester) async {
      await pumpHost(tester, AppEnvironment.device);
      await emit(tester, _noPermission);
      await tester.tap(find.text('Kapat'));
      await tester.pumpAndSettle();
      expect(find.byType(SosPage), findsNothing);

      await emit(tester, const SosStatus(phase: SosPhase.calling, episode: 2));
      expect(find.byType(SosPage), findsOneWidget);
      await tester.tap(find.text('Kapat'));
      await tester.pumpAndSettle();
      expect(find.byType(SosPage), findsNothing);
      expect(call.calls, isEmpty);
    },
  );

  testWidgets('closes by itself 60 s after the outcome', (tester) async {
    await pumpHost(tester, AppEnvironment.device);
    await emit(tester, _noPermission);
    await tester.pump(const Duration(seconds: 58));
    expect(find.byType(SosPage), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(SosPage), findsNothing);
  });

  testWidgets('Acil kişi ekle: device opens Settings in place of SOS', (
    tester,
  ) async {
    await pumpHost(tester, AppEnvironment.device);
    await emit(tester, _noContact);
    await tester.tap(find.text('Acil kişi ekle'));
    await tester.pumpAndSettle();
    expect(find.byType(ContactPage), findsOneWidget);
    expect(find.byType(SosPage, skipOffstage: false), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('ana'), findsOneWidget);
  });

  testWidgets('Acil kişi ekle: mock opens the contact page', (tester) async {
    await pumpHost(tester, AppEnvironment.mock);

    await emit(tester, _noContact);
    await tester.tap(find.text('Acil kişi ekle'));
    await tester.pumpAndSettle();
    expect(find.byType(ContactPage), findsOneWidget);
    expect(find.byType(SosPage, skipOffstage: false), findsNothing);
    expect(find.byType(SosPage), findsNothing);
    expect(call.calls, isEmpty);
  });

  for (final (name, theme) in [
    ('dark', AppThemes.dark),
    ('light', AppThemes.light),
  ]) {
    for (final (label, status) in [
      ('calling', _calling),
      ('placed', _placed),
      ('no contact', _noContact),
    ]) {
      testWidgets('guidelines: $label, $name', (tester) async {
        final handle = tester.ensureSemantics();

        await pump(tester, first: status, theme: theme);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });

      for (final scale in [2.0, 3.0]) {
        testWidgets('no overflow: $label, $name, x$scale, 320x568', (
          tester,
        ) async {
          await pump(
            tester,
            first: status,
            theme: theme,
            size: const Size(320, 568),
            scale: scale,
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
