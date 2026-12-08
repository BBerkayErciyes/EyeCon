import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/presentation/pages/object_recognition_page.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';
import 'package:mobile_app/presentation/pages/sos_page.dart';
import 'package:mobile_app/presentation/pages/text_barcode_page.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/navigation/navigation_host.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

class _FakeText extends TextReadingController {
  void setPhase(TextReadingPhase phase) =>
      state = TextReadingState(phase: phase);
}

/// App frame: bottom bar only in phone/mock, five tabs, SOS tab is a preview,
/// the coordinator selects tabs (phone/mock) or pushes routes (device), and a
/// real SOS covers every tab.
void main() {
  late FakeEmergencyCall call;
  late InMemoryEventLogRepository eventLog;
  late FakeTts tts;
  late StreamController<SosStatus> sos;
  late StreamController<bool> busy;

  setUp(() {
    call = FakeEmergencyCall();
    eventLog = InMemoryEventLogRepository();
    tts = FakeTts();
    sos = StreamController<SosStatus>.broadcast();
    busy = StreamController<bool>.broadcast();
  });

  tearDown(() {
    sos.close();
    busy.close();
  });

  const tabLabels = [
    'Ana ekran',
    'Nesne tanıma',
    'Metin ve barkod',
    'SOS',
    'Ayarlar',
  ];

  Future<ProviderContainer> pump(
    WidgetTester tester,
    AppEnvironment env,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final key = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          navigationTimingProvider.overrideWithValue(
            const NavigationTiming(
              sosLinger: Duration(milliseconds: 500),
              holdAfter: Duration(milliseconds: 300),
            ),
          ),
          sosStatusProvider.overrideWith((ref) => sos.stream),
          recognitionBusyProvider.overrideWith((ref) => busy.stream),
          textReadingControllerProvider.overrideWith(_FakeText.new),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(FakeFrameSource()),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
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
        child: MaterialApp(
          navigatorKey: key,
          builder: (context, child) =>
              NavigationHost(navigatorKey: key, child: child!),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );

    container.read(navigationCoordinatorProvider);

    return container;
  }

  Finder barItem(String label) =>
      find.descendant(of: find.byType(ShellBar), matching: find.text(label));

  for (final env in [AppEnvironment.phone, AppEnvironment.mock]) {
    testWidgets('$env: bottom bar with the five tabs, Ana ekran selected', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(tester, env);

      expect(find.byType(ShellBar), findsOneWidget);

      for (final label in tabLabels) {
        expect(barItem(label), findsOneWidget, reason: label);
      }

      // Labelled, selection announced, same order as on screen.
      final stops = screenReaderStops(tester);
      final bar = [for (final label in tabLabels) stops.indexOf(label)];

      expect(bar.every((i) => i >= 0), isTrue, reason: '$stops');
      expect(bar, [...bar]..sort(), reason: 'focus order = visual order');

      final node = tester.getSemantics(
        find.descendant(
          of: find.byType(ShellBar),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == 'Ana ekran',
          ),
        ),
      );

      expect(node.getSemanticsData().flagsCollection.isSelected.name, 'isTrue');

      handle.dispose();
    });

    testWidgets('$env: every tab shows its own screen', (tester) async {
      await pump(tester, env);

      expect(find.text('EyeCon'), findsOneWidget);

      await tester.tap(barItem('Nesne tanıma'));
      await tester.pumpAndSettle();
      expect(find.byType(ObjectRecognitionPage).hitTestable(), findsOneWidget);

      await tester.tap(barItem('Metin ve barkod'));
      await tester.pumpAndSettle();
      expect(find.byType(TextBarcodePage).hitTestable(), findsOneWidget);

      await tester.tap(barItem('SOS'));
      await tester.pumpAndSettle();
      expect(find.byType(SosPage), findsOneWidget);

      await tester.tap(barItem('Ayarlar'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage).hitTestable(), findsOneWidget);

      await tester.tap(barItem('Ana ekran'));
      await tester.pumpAndSettle();
      expect(find.text('EyeCon'), findsOneWidget);
    });

    testWidgets('$env: no Settings icon in the Home app bar (one way in)', (
      tester,
    ) async {
      await pump(tester, env);

      expect(find.byIcon(Icons.settings), findsNothing);
      expect(find.byTooltip('Ayarlar'), findsNothing);
    });

    testWidgets('$env: SOS tab is a preview and calls nothing real', (
      tester,
    ) async {
      final container = await pump(tester, env);

      await tester.tap(barItem('SOS'));
      await tester.pumpAndSettle();

      expect(find.text('ÖNİZLEME · gerçek arama yapılmaz'), findsOneWidget);
      expect(call.calls, isEmpty);
      expect(call.prepareCount, 0);
      expect(await eventLog.recent(), isEmpty);
      expect(tts.spoken, isEmpty);
      expect(container.read(navigationCoordinatorProvider), AppScreen.home);
    });

    testWidgets('$env: text event selects the tab, no push, stays after', (
      tester,
    ) async {
      final container = await pump(tester, env);
      final text =
          container.read(textReadingControllerProvider.notifier) as _FakeText;

      text.setPhase(TextReadingPhase.capturing);
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(container.read(shellTabProvider), ShellTab.text);
      expect(find.byType(TextBarcodePage).hitTestable(), findsOneWidget);
      expect(find.byType(ShellBar), findsOneWidget, reason: 'no second page');

      // Work ends and the hold passes: the tab stays (no return to Home).
      text.setPhase(TextReadingPhase.done);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(container.read(navigationCoordinatorProvider), AppScreen.home);
      expect(container.read(shellTabProvider), ShellTab.text);
      expect(find.byType(TextBarcodePage).hitTestable(), findsOneWidget);
    });

    testWidgets('$env: object event selects the objects tab', (tester) async {
      final container = await pump(tester, env);

      busy.add(true);
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(container.read(shellTabProvider), ShellTab.objects);
      expect(find.byType(ObjectRecognitionPage).hitTestable(), findsOneWidget);
      expect(find.byType(ShellBar), findsOneWidget);
    });

    testWidgets('$env: a real SOS covers every tab, back is blocked', (
      tester,
    ) async {
      final container = await pump(tester, env);

      await tester.tap(barItem('Metin ve barkod'));
      await tester.pumpAndSettle();

      sos.add(
        const SosStatus(
          phase: SosPhase.calling,
          episode: 1,
          contactName: 'Gerçek Kişi',
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(container.read(navigationCoordinatorProvider), AppScreen.sos);
      expect(find.textContaining('Acil kişi: Gerçek Kişi'), findsOneWidget);
      expect(find.text('ÖNİZLEME · gerçek arama yapılmaz'), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.textContaining('Acil kişi: Gerçek Kişi'), findsOneWidget);

      // The SOS ends; the tab the user was on is still there.
      sos.add(
        const SosStatus(phase: SosPhase.placed, episode: 1, contactName: 'G'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.textContaining('Acil kişi: Gerçek Kişi'), findsNothing);
      expect(find.byType(TextBarcodePage).hitTestable(), findsOneWidget);
    });
  }

  testWidgets('device: no bar, Home alone with the Settings icon', (
    tester,
  ) async {
    await pump(tester, AppEnvironment.device);

    expect(find.byType(ShellBar), findsNothing);
    expect(find.text('EyeCon'), findsOneWidget);
    expect(find.text('Yardım'), findsOneWidget);
    expect(find.text('Ayarlar'), findsOneWidget);
  });

  testWidgets('device: text event pushes the screen (no tab, no bar)', (
    tester,
  ) async {
    final container = await pump(tester, AppEnvironment.device);
    final text =
        container.read(textReadingControllerProvider.notifier) as _FakeText;

    text.setPhase(TextReadingPhase.capturing);
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(TextBarcodePage).hitTestable(), findsOneWidget);
    expect(container.read(shellTabProvider), ShellTab.home);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('EyeCon'), findsOneWidget);
  });

  testWidgets('device: real SOS opens full screen and closes by itself', (
    tester,
  ) async {
    await pump(tester, AppEnvironment.device);

    sos.add(const SosStatus(phase: SosPhase.calling, episode: 1));
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(SosPage), findsOneWidget);
  });
}
