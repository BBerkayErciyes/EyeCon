import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/application/dev/dev_monitor.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/domain/entities/dev_feed.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/thermal_level.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/mode_ports.dart';
import 'package:mobile_app/presentation/widgets/device_status_card.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

class _Statuses implements DeviceStatusPort {
  final StreamController<DeviceStatus> controller =
      StreamController<DeviceStatus>.broadcast();

  @override
  Stream<DeviceStatus> get statuses => controller.stream;
}

const _hot = DeviceStatus(
  rssiDbm: -45,
  chipTempC: 67,
  thermalLevel: ThermalLevel.hot,
);

void main() {
  late _Statuses statuses;
  late FakeConnection connection;

  setUp(() {
    statuses = _Statuses();
    connection = FakeConnection();
  });

  List<Override> overrides() => [
    // The card is hidden in phone mode (no glasses).
    appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
    deviceConnectionProvider.overrideWithValue(connection),
    deviceStatusPortProvider.overrideWithValue(statuses),
  ];

  for (final how in ['the link is lost', 'the assistant stops']) {
    test('signal and temperature become unknown when $how', () async {
      final container = makeContainer(overrides: overrides());
      final controller = container.read(deviceStatusControllerProvider.notifier)
        ..start();
      DeviceStatusState state() =>
          container.read(deviceStatusControllerProvider);

      statuses.controller.add(_hot);
      await pumpEventQueue();
      expect(state().chipTempC, 67);
      expect(state().rssiDbm, -45);

      if (how == 'the link is lost') {
        connection.emit(DeviceConnectionState.listening);
        await pumpEventQueue();
      } else {
        await controller.stop();
      }

      expect(state().link, DeviceConnectionState.listening);
      expect(state().rssiDbm, isNull);
      expect(state().chipTempC, isNull);
      expect(state().thermalLevel, isNull);
    });
  }

  testWidgets('the developer card shows a dash, and says "bilinmiyor"', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      ProviderScope(
        overrides: withFakeTts(overrides()),
        child: const MaterialApp(
          home: Scaffold(body: DeviceStatusCard(developerView: true)),
        ),
      ),
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DeviceStatusCard)),
    );
    final controller = container.read(deviceStatusControllerProvider.notifier)
      ..start();

    statuses.controller.add(_hot);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('67 °C'), findsOneWidget);

    connection.emit(DeviceConnectionState.listening);
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('67'), findsNothing);
    expect(find.text('Gözlük sıcaklığı: —'), findsOneWidget);
    expect(find.textContaining('Sinyal —'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Sinyal bilinmiyor.*sıcaklığı: bilinmiyor')),
      findsOneWidget,
    );

    await controller.stop();
    handle.dispose();
  });

  test('developer telemetry forgets the STATUS with the link', () async {
    final links = StreamController<DeviceConnectionState>.broadcast();
    final monitor = DevMonitor(
      feed: DevFeed(
        label: 'Gözlük',
        isMock: false,
        statuses: statuses.controller.stream,
        connectionStates: links.stream,
      ),
    );

    statuses.controller.add(_hot);
    await pumpEventQueue();
    expect(monitor.snapshot().chipTempC, 67);

    links.add(DeviceConnectionState.listening);
    await pumpEventQueue();
    expect(monitor.snapshot().status, isNull);

    await monitor.dispose();
    await links.close();
  });
}
