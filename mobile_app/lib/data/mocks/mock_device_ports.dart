import 'dart:async';

import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/mode_ports.dart';
import 'scenario_engine.dart';

class MockDistanceSensor implements DistanceSensorPort {
  final ScenarioEngine _engine;

  MockDistanceSensor(this._engine);

  @override
  Stream<DistanceReading> get readings => _engine.readings;
}

class MockFrameSource implements FrameSourcePort {
  final ScenarioEngine _engine;

  MockFrameSource(this._engine);

  @override
  Stream<CameraFrame> get frames => _engine.frames;

  @override
  Future<void> acknowledge(int sequence) async =>
      _engine.acknowledge(sequence);

  @override
  Future<int?> requestCapture(CaptureResolution resolution) async {
    _engine.captureNow();

    return null;
  }
}

/// Gönderilen titreşimleri kaydeder (ekranda gösterim ve testler için).
class MockHapticDriver implements HapticPort {
  static const int _historyLimit = 50;

  final List<HapticCommand> commands = [];
  final StreamController<HapticCommand> _stream =
      StreamController<HapticCommand>.broadcast();

  bool connected = true;

  Stream<HapticCommand> get sent => _stream.stream;

  @override
  Future<void> send(HapticCommand command) async {
    if (!connected) throw StateError('Cihaz bağlı değil.');

    commands.add(command);

    if (commands.length > _historyLimit) commands.removeAt(0);

    _stream.add(command);
  }

  Future<void> dispose() => _stream.close();
}

class MockDeviceConnection implements DeviceConnectionPort {
  final StreamController<DeviceConnectionState> _states =
      StreamController<DeviceConnectionState>.broadcast();

  DeviceConnectionState _state = DeviceConnectionState.connected;

  @override
  DeviceConnectionState get state => _state;

  @override
  Stream<DeviceConnectionState> get states => _states.stream;

  /// Bağlantı kopması senaryolarını denemek için.
  void simulate(DeviceConnectionState state) {
    if (_state == state) return;

    _state = state;
    _states.add(state);
  }

  Future<void> dispose() => _states.close();
}

/// Senaryo motorundan gelen düğme ve SOS olayları; SOS_ACK'ler kaydedilir.
class MockDeviceEvents implements DeviceEventPort {
  final ScenarioEngine _engine;

  /// Telefonun gönderdiği SOS_ACK sonuçları (testler ve ekran için).
  final List<SosOutcome> acks = [];

  MockDeviceEvents(this._engine);

  @override
  Stream<ButtonEvent> get buttons => _engine.buttons;

  @override
  Stream<SosEvent> get sosEvents => _engine.sosEvents;

  @override
  Future<void> ackSos(SosOutcome outcome) async => acks.add(outcome);
}

class MockDeviceStatus implements DeviceStatusPort {
  final ScenarioEngine _engine;

  MockDeviceStatus(this._engine);

  @override
  Stream<DeviceStatus> get statuses => _engine.statuses;
}
