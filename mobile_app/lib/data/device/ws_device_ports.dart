import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';
import 'device_link.dart';

class WsDeviceConnection implements DeviceConnectionPort {
  final DeviceLink _link;

  WsDeviceConnection(this._link);

  @override
  DeviceConnectionState get state => _link.connectionState;

  @override
  Stream<DeviceConnectionState> get states => _link.connectionStates;
}

class WsDistanceSensor implements DistanceSensorPort {
  final DeviceLink _link;

  WsDistanceSensor(this._link);

  @override
  Stream<DistanceReading> get readings => _link.readings;
}

class WsFrameSource implements FrameSourcePort {
  final DeviceLink _link;

  WsFrameSource(this._link);

  @override
  Stream<CameraFrame> get frames => _link.frames;

  // Bağlantı yoksa onay anlamsız; sessizce yok sayılır.
  @override
  Future<void> acknowledge(int sequence) async {
    _link.sendFrameDone(sequence);
  }

  @override
  Future<void> requestCapture(CaptureResolution resolution) async {
    if (!_link.sendCaptureRequest(resolution)) {
      throw StateError('Cihaz bağlı değil.');
    }
  }
}

class WsHapticDriver implements HapticPort {
  final DeviceLink _link;

  WsHapticDriver(this._link);

  @override
  Future<void> send(HapticCommand command) async {
    if (!_link.sendHaptic(command)) {
      throw StateError('Cihaz bağlı değil.');
    }
  }
}
