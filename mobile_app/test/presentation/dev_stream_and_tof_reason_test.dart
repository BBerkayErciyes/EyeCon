import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/application/dev/tof_tracker.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/data/local/no_device_events.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/thermal_level.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/presentation/widgets/dev/dev_tof_panel.dart';
import 'package:mobile_app/presentation/widgets/device_status_card.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

class _Streams implements StreamStatePort {
  final StreamController<DeviceStreamState> controller =
      StreamController<DeviceStreamState>.broadcast();

  @override
  Stream<DeviceStreamState> get streamStates => controller.stream;
}

DeviceStatusState _state({
  bool? active,
  ThermalLevel? level,
  DeviceConnectionState link = DeviceConnectionState.connected,
}) => DeviceStatusState(
  link: link,
  thermalLevel: level,
  stream: active == null ? null : DeviceStreamState(active: active, fpsMax: 10),
);

String _line(DeviceStatusState s, [OperatingMode mode = OperatingMode.full]) =>
    describeGlassesStream(s, mode: mode);

ToFView _view(RangeStatus status, {Duration age = Duration.zero}) {
  final start = DateTime(2026);
  final tracker = ToFTracker(TofSide.left)
    ..update(
      DistanceReading(
        side: TofSide.left,
        status: status,
        distanceMm: null,
        timestamp: start,
      ),
    );

  return tracker.view(start.add(age));
}

void main() {
  test('stream line says what is known, nothing more', () {
    expect(_line(_state(active: true)), 'Akış: çalışıyor');
    expect(
      _line(_state(active: true, level: ThermalLevel.warming)),
      'Akış: çalışıyor (ısınma: en çok 5 fps)',
    );
    expect(
      _line(_state(active: false, level: ThermalLevel.hot)),
      'Akış: kapalı (koruma modu, kamera kapalı)',
    );
    expect(
      _line(_state(active: false, level: ThermalLevel.critical)),
      'Akış: kapalı (koruma modu, kamera kapalı)',
    );
    expect(
      _line(
        _state(active: false, level: ThermalLevel.normal),
        OperatingMode.home,
      ),
      'Akış: kapalı (Tam mod değil)',
    );
    expect(
      _line(_state(active: false, level: ThermalLevel.normal)),
      'Akış: durdu (neden bildirilmedi)',
    );
    expect(_line(_state()), 'Akış: bilinmiyor');
    expect(
      _line(_state(active: true, link: DeviceConnectionState.listening)),
      'Akış: bilinmiyor',
    );
  });

  test(
    'STREAM_STATE reaches the status and is dropped with the link',
    () async {
      final streams = _Streams();
      final connection = FakeConnection();
      final container = makeContainer(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          deviceConnectionProvider.overrideWithValue(connection),
          deviceStatusPortProvider.overrideWithValue(const NoDeviceStatus()),
          streamStatePortProvider.overrideWithValue(streams),
        ],
      );
      final controller = container.read(deviceStatusControllerProvider.notifier)
        ..start();

      streams.controller.add(
        const DeviceStreamState(active: false, fpsMax: 10),
      );
      await pumpEventQueue();

      expect(
        container.read(deviceStatusControllerProvider).stream?.active,
        isFalse,
      );

      connection.emit(DeviceConnectionState.listening);
      await pumpEventQueue();

      expect(container.read(deviceStatusControllerProvider).stream, isNull);
      await controller.stop();
    },
  );

  test('ToF reason follows the STATUS flag and only for invalid readings', () {
    final invalid = _view(RangeStatus.invalid);

    expect(
      tofInvalidReason(invalid, sensorOk: false),
      contains('yanıt vermediğini'),
    );
    expect(
      tofInvalidReason(invalid, sensorOk: true),
      contains('sensör yanıt veriyor'),
    );
    expect(
      tofInvalidReason(invalid, sensorOk: null),
      contains('neden bildirmiyor'),
    );
    expect(
      tofInvalidReason(_view(RangeStatus.outOfRange), sensorOk: false),
      isNull,
    );
    expect(
      tofInvalidReason(
        _view(RangeStatus.invalid, age: const Duration(minutes: 1)),
        sensorOk: false,
      ),
      isNull,
    );
  });
}
