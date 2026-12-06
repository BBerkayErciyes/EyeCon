import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/navigation/navigation_host.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/sos_page.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

/// The SOS screen's close button and back key. Closing only HIDES the screen: the SOS
/// controller, its ports and the ACK logic are never touched.
void main() {
  const closeLabel = 'SOS ekranını kapat';

  group('close button (page level)', () {
    Future<void> pumpPage(
      WidgetTester tester,
      SosStatus status, {
      double scale = 1.0,
      ThemeData? theme,
      VoidCallback? onClose,
    }) async {
      final statuses = StreamController<SosStatus>.broadcast();

      addTearDown(statuses.close);
      tester.view.physicalSize = const Size(411, 891);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sosStatusProvider.overrideWith((ref) => statuses.stream)],
          child: MediaQuery(
            data: MediaQueryData(
              size: const Size(411, 891),
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: MaterialApp(
              theme: theme,
              home: SosPage(onClose: onClose ?? () {}),
            ),
          ),
        ),
      );
      statuses.add(status);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('tap calls onClose; label and tooltip exist; target >= 48 dp', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      var closed = 0;

      await pumpPage(
        tester,
        const SosStatus(phase: SosPhase.calling, episode: 1),
        onClose: () => closed++,
      );

      expect(find.bySemanticsLabel(closeLabel), findsOneWidget);
      expect(find.byTooltip(closeLabel), findsOneWidget);

      final size = tester.getSize(find.byType(IconButton));

      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));

      // Top right corner of the screen.
      final topRight = tester.getTopRight(find.byType(IconButton));

      expect(topRight.dx, greaterThan(411 - 24));
      expect(topRight.dy, lessThan(80));

      await tester.tap(find.byType(IconButton));
      expect(closed, 1);
      handle.dispose();
    });

    testWidgets('no close button without onClose (the SOS tab preview)', (
      tester,
    ) async {
      final statuses = StreamController<SosStatus>.broadcast();

      addTearDown(statuses.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sosStatusProvider.overrideWith((ref) => statuses.stream)],
          child: const MaterialApp(home: SosPage()),
        ),
      );

      expect(find.byType(IconButton), findsNothing);
    });

    final phases = {
      'in progress': const SosStatus(phase: SosPhase.calling, episode: 1),
      'failed (no contact)': const SosStatus(
        phase: SosPhase.failed,
        episode: 1,
        failure: SosFailure.noContact,
      ),
      'failed (dry-run)': const SosStatus(
        phase: SosPhase.failed,
        episode: 1,
        failure: SosFailure.dryRun,
        dryRun: true,
      ),
      'succeeded': const SosStatus(
        phase: SosPhase.placed,
        episode: 1,
        contactName: 'Ayşe',
      ),
      'dry-run placed': const SosStatus(
        phase: SosPhase.placed,
        episode: 1,
        dryRun: true,
      ),
      'awaiting user': const SosStatus(
        phase: SosPhase.awaitingUser,
        episode: 1,
      ),
    };
    final themes = AppThemes.resolve(null);

    for (final entry in phases.entries) {
      for (final scale in [1.0, 2.0, 3.0]) {
        for (final high in [false, true]) {
          testWidgets(
            '${entry.key}, text x$scale, ${high ? 'high contrast' : 'light'}: '
            'close button visible, no overflow',
            (tester) async {
              await pumpPage(
                tester,
                entry.value,
                scale: scale,
                theme: high ? themes.highContrastLight : themes.light,
              );

              expect(find.byTooltip(closeLabel), findsOneWidget);
              expect(tester.takeException(), isNull);
              expect(
                tester.getSize(find.byType(IconButton)).shortestSide,
                greaterThanOrEqualTo(48),
              );
            },
          );
        }
      }
    }
  });

  group('host: button and back close the screen, never the SOS', () {
    late FakeDeviceEvents device;
    late FakeEmergencyCall call;
    late AnnouncementQueue queue;
    late DateTime now;
    late SosController controller;
    late ProviderContainer container;
    final key = GlobalKey<NavigatorState>();

    final confirmed = UserSettings(
      emergencyName: 'Ayşe',
      emergencyNumber: '+905551112233',
      emergencyVerifiedAt: DateTime(2026, 1, 1),
    );

    setUp(() {
      device = FakeDeviceEvents();
      call = FakeEmergencyCall();
      queue = AnnouncementQueue(tts: FakeTts());
      now = DateTime(2026, 12, 6, 12);
      controller = SosController(
        events: device.sosEvents,
        device: device,
        call: call,
        settings: InMemorySettingsRepository(confirmed),
        announcements: queue,
        clock: () => now,
        devDryRun: () => true, // dry-run: no call, ACK failed
      )..start();
      container = makeContainer(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
          sosStatusProvider.overrideWith((ref) => controller.statuses),
          recognitionBusyProvider.overrideWith(
            (ref) => const Stream<bool>.empty(),
          ),
        ],
      );
      // Keep the coordinator alive.
      container.listen(navigationCoordinatorProvider, (_, _) {});
    });

    tearDown(() async {
      await controller.stop();
      queue.dispose();
    });

    Future<void> pumpHost(WidgetTester tester) => tester.pumpWidget(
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

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();
    }

    Future<void> triggerSos(WidgetTester tester) async {
      await tester.runAsync(() async {
        device.sos();
        await pumpEventQueue();
      });
      await settle(tester);
    }

    testWidgets('tap on the close button closes; SOS logic is not touched', (
      tester,
    ) async {
      await pumpHost(tester);
      await triggerSos(tester);

      expect(find.text('SOS etkin'), findsOneWidget);

      final acksBefore = device.acks.length;
      final statusBefore = controller.status;
      final statsBefore = controller.stats;

      await tester.tap(find.byTooltip(closeLabel));
      await settle(tester);

      expect(find.text('SOS etkin'), findsNothing);
      expect(find.text('ana'), findsOneWidget);
      // Nothing happened to the SOS: no extra ACK, no call, same state and counters.
      expect(device.acks.length, acksBefore);
      expect(call.calls, isEmpty);
      expect(controller.status, same(statusBefore));
      expect(controller.stats.eventsReceived, statsBefore.eventsReceived);
      expect(controller.stats.acksSent, statsBefore.acksSent);
    });

    testWidgets('back press closes; SOS logic is not touched', (tester) async {
      await pumpHost(tester);
      await triggerSos(tester);

      expect(find.text('SOS etkin'), findsOneWidget);

      final acksBefore = device.acks.length;

      await tester.binding.handlePopRoute();
      await settle(tester);

      expect(find.text('SOS etkin'), findsNothing);
      expect(find.text('ana'), findsOneWidget);
      expect(device.acks.length, acksBefore);
      expect(call.calls, isEmpty);
    });

    testWidgets('a new SOS_EVENT after closing shows the screen again', (
      tester,
    ) async {
      await pumpHost(tester);
      await triggerSos(tester);
      await tester.tap(find.byTooltip(closeLabel));
      await settle(tester);

      expect(find.text('SOS etkin'), findsNothing);

      now = now.add(const Duration(seconds: 10)); // a new SOS, not a duplicate
      await triggerSos(tester);

      expect(find.text('SOS etkin'), findsOneWidget);
      expect(controller.stats.eventsReceived, 2);
    });
  });
}
