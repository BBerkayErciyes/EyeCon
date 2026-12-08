import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/presentation/pages/sos_page.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/navigation/navigation_host.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';

import '../support/test_container.dart';

class _FakeText extends TextReadingController {
  void setPhase(TextReadingPhase phase) =>
      state = TextReadingState(phase: phase);
}

const _fast = NavigationTiming(
  sosLinger: Duration(milliseconds: 60),
  holdAfter: Duration(milliseconds: 40),
);

void main() {
  late StreamController<SosStatus> sos;
  late StreamController<bool> busy;
  late ProviderContainer container;
  late List<AppScreen> seen;

  Future<void> settle([int ms = 0]) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    await pumpEventQueue();
  }

  AppScreen screen() => container.read(navigationCoordinatorProvider);

  _FakeText text() =>
      container.read(textReadingControllerProvider.notifier) as _FakeText;

  setUp(() {
    sos = StreamController<SosStatus>.broadcast();
    busy = StreamController<bool>.broadcast();
    seen = [];
    container = makeContainer(
      overrides: [
        // Pushed routes are the device-environment behaviour.
        appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
        navigationTimingProvider.overrideWithValue(_fast),
        sosStatusProvider.overrideWith((ref) => sos.stream),
        recognitionBusyProvider.overrideWith((ref) => busy.stream),
        textReadingControllerProvider.overrideWith(_FakeText.new),
      ],
    );
    container.listen(
      navigationCoordinatorProvider,
      (_, next) => seen.add(next),
      fireImmediately: false,
    );
    // Instantiate the coordinator (it starts listening in build).
    container.read(navigationCoordinatorProvider);
  });

  tearDown(() {
    sos.close();
    busy.close();
  });

  test('starts on home', () {
    expect(screen(), AppScreen.home);
  });

  test(
    'object recognition -> objects screen, which stays until dismissed',
    () async {
      busy.add(true);
      await settle();

      expect(screen(), AppScreen.objects);

      busy.add(false);
      await settle();

      expect(
        screen(),
        AppScreen.objects,
        reason: 'the result does not disappear by itself',
      );

      await settle(120);

      expect(screen(), AppScreen.objects);

      container.read(navigationCoordinatorProvider.notifier).dismiss();

      expect(screen(), AppScreen.home);
    },
  );

  test(
    'text/barcode reading -> text screen, which stays until dismissed',
    () async {
      text().setPhase(TextReadingPhase.capturing);
      await settle();

      expect(screen(), AppScreen.text);

      text().setPhase(TextReadingPhase.done);
      await settle(120);

      expect(screen(), AppScreen.text);

      container.read(navigationCoordinatorProvider.notifier).dismiss();

      expect(screen(), AppScreen.home);
    },
  );

  test('a new recognition replaces a finished reading', () async {
    text().setPhase(TextReadingPhase.capturing);
    await settle();
    text().setPhase(TextReadingPhase.done);
    busy.add(true);
    await settle();

    expect(screen(), AppScreen.objects);
  });

  test('SOS goes above everything and returns when it ended', () async {
    busy.add(true);
    text().setPhase(TextReadingPhase.recognizing);
    await settle();

    expect(screen(), AppScreen.text);

    sos.add(const SosStatus(phase: SosPhase.calling, episode: 1));
    await settle();

    expect(screen(), AppScreen.sos);

    // Other activity ending does not remove SOS.
    busy.add(false);
    text().setPhase(TextReadingPhase.done);
    await settle(120);

    expect(screen(), AppScreen.sos);

    sos.add(const SosStatus(phase: SosPhase.placed, episode: 1));
    await settle();

    expect(screen(), AppScreen.sos, reason: 'stays during the linger');

    await settle(150);

    expect(screen(), AppScreen.text, reason: 'back to the last result');
  });

  test('SOS shows again for a new episode', () async {
    sos.add(const SosStatus(phase: SosPhase.failed, episode: 1));
    await settle(150);

    expect(screen(), AppScreen.home);

    sos.add(const SosStatus(phase: SosPhase.calling, episode: 2));
    await settle();

    expect(screen(), AppScreen.sos);
  });

  test('dismiss closes object/text screens but never SOS', () async {
    busy.add(true);
    await settle();
    container.read(navigationCoordinatorProvider.notifier).dismiss();

    expect(screen(), AppScreen.home);

    sos.add(const SosStatus(phase: SosPhase.calling, episode: 1));
    await settle();
    container.read(navigationCoordinatorProvider.notifier).dismiss();

    expect(screen(), AppScreen.sos);
  });

  test(
    'dismissSos hides the current SOS only; a new episode shows it again',
    () async {
      sos.add(const SosStatus(phase: SosPhase.calling, episode: 1));
      await settle();
      expect(screen(), AppScreen.sos);

      container.read(navigationCoordinatorProvider.notifier).dismissSos();
      expect(screen(), AppScreen.home);

      sos.add(const SosStatus(phase: SosPhase.failed, episode: 1));
      await settle();
      expect(screen(), AppScreen.home, reason: 'same episode stays hidden');

      sos.add(const SosStatus(phase: SosPhase.calling, episode: 2));
      await settle();
      expect(screen(), AppScreen.sos);
    },
  );

  test('idle SOS status does not open the SOS screen', () async {
    sos.add(const SosStatus());
    await settle();

    expect(screen(), AppScreen.home);
  });

  testWidgets(
    'host: SOS route opens, back closes it, the same SOS stays hidden',
    (tester) async {
      final key = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            navigatorKey: key,
            builder: (context, child) =>
                NavigationHost(navigatorKey: key, child: child!),
            home: const Scaffold(body: Text('ana')),
          ),
        ),
      );

      sos.add(const SosStatus(phase: SosPhase.calling, episode: 1));
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byType(SosPage), findsOneWidget);

      // Back only HIDES the screen (UI only; the SOS itself is untouched).
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.byType(SosPage), findsNothing);
      expect(find.text('ana'), findsOneWidget);

      // Later phases of the SAME SOS do not bring it back ...
      sos.add(const SosStatus(phase: SosPhase.placed, episode: 1));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byType(SosPage), findsNothing);

      // ... a NEW SOS does.
      sos.add(const SosStatus(phase: SosPhase.calling, episode: 2));
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byType(SosPage), findsOneWidget);

      // The SOS ends: the route is removed by the auto-close timer.
      sos.add(const SosStatus(phase: SosPhase.placed, episode: 2));
      await tester.pump();
      // The coordinator's timer runs in the real zone (container built in setUp).
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byType(SosPage), findsNothing);
      expect(find.text('ana'), findsOneWidget);
    },
  );

  testWidgets('host: text route closes with back and does not come back', (
    tester,
  ) async {
    final key = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: key,
          builder: (context, child) =>
              NavigationHost(navigatorKey: key, child: child!),
          home: const Scaffold(body: Text('ana')),
        ),
      ),
    );

    text().setPhase(TextReadingPhase.capturing);
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('Metin ve barkod'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Metin ve barkod'), findsNothing);
    expect(screen(), AppScreen.home);
  });
}
