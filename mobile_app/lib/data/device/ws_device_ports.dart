import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/mode_ports.dart';
import 'websocket_client_link.dart';

class WsDeviceConnection implements DeviceConnectionPort {
  final WebSocketClientLink _link;

  WsDeviceConnection(this._link);

  @override
  DeviceConnectionState get state => _link.connectionState;

  @override
  Stream<DeviceConnectionState> get states => _link.connectionStates;
}

class WsDistanceSensor implements DistanceSensorPort {
  final WebSocketClientLink _link;

  WsDistanceSensor(this._link);

  @override
  Stream<DistanceReading> get readings => _link.readings;
}

class WsFrameSource implements FrameSourcePort {
  final WebSocketClientLink _link;

  /// FRAME_DONE gönderilsin mi? Full modda gönderilmez (gönderen eski kareyi
  /// atar, onay beklenmez); Saver/Home ve istek karelerinde gönderilir.
  final bool Function() _ackEnabled;

  /// Per frame: was FRAME_DONE enabled when the frame ARRIVED? The decision is made on
  /// arrival, not when the analysis finishes, so a mode change in between cannot make the
  /// app acknowledge a streamed Full-mode frame (or skip a Saver one). Bounded.
  final Map<int, bool> _ackOnArrival = {};
  static const int _maxTracked = 64;

  WsFrameSource(this._link, {required bool Function() ackEnabled})
    : _ackEnabled = ackEnabled;

  @override
  Stream<CameraFrame> get frames => _link.frames.map((frame) {
    _ackOnArrival[frame.sequence] = _ackEnabled();

    if (_ackOnArrival.length > _maxTracked) {
      _ackOnArrival.remove(_ackOnArrival.keys.first);
    }

    return frame;
  });

  // Bağlantı yoksa ya da Full moddaysa onay anlamsız; sessizce yok sayılır.
  // Her bitirilen kare (işlenmiş ya da bilerek atılmış) için bir kez çağrılır.
  @override
  Future<void> acknowledge(int sequence) async {
    final decided = _ackOnArrival.remove(sequence);

    if (decided ?? _ackEnabled()) _link.sendFrameDone(sequence);
  }

  @override
  Future<int?> requestCapture(CaptureResolution resolution) async {
    final id = _link.sendCaptureRequest(resolution);

    if (id == null) throw StateError('Cihaz bağlı değil.');

    return id;
  }

  /// STREAM_CONTROL (Full mod): işlem yetişmiyorsa ya da uygulama arka plana
  /// geçince akışı kısmak için. Gönderildiyse true.
  ///
  /// Şimdilik çağıran yok, bilinçli (karar D10, docs/device_protocol_v2.md
  /// §7.8): Android'de ön plan servisi ve wake lock olduğundan arka plan
  /// kısması gerekmiyor; iOS ve işleme yetişememe ikinci dönemde ele alınacak.
  bool setStream({
    required bool paused,
    required int fpsMax,
    required int jpegQuality,
  }) {
    return _link.sendStreamControl(
      paused: paused,
      fpsMax: fpsMax,
      jpegQuality: jpegQuality,
    );
  }
}

class WsHapticDriver implements HapticPort {
  final WebSocketClientLink _link;

  WsHapticDriver(this._link);

  @override
  Future<void> send(HapticCommand command) async {
    if (!_link.sendHaptic(command)) {
      throw StateError('Cihaz bağlı değil.');
    }
  }
}

class WsDeviceEvents implements DeviceEventPort {
  final WebSocketClientLink _link;

  WsDeviceEvents(this._link);

  @override
  Stream<ButtonEvent> get buttons => _link.buttons;

  @override
  Stream<SosEvent> get sosEvents => _link.sosEvents;

  @override
  Future<void> ackSos(SosOutcome outcome) async => _link.ackSos(outcome);
}

class WsDeviceStatus implements DeviceStatusPort {
  final WebSocketClientLink _link;

  WsDeviceStatus(this._link);

  @override
  Stream<DeviceStatus> get statuses => _link.statuses;
}

class WsStreamState implements StreamStatePort {
  final WebSocketClientLink _link;

  WsStreamState(this._link);

  @override
  Stream<DeviceStreamState> get streamStates => _link.streamStates.map(
    (s) => DeviceStreamState(active: s.active, fpsMax: s.fpsMax),
  );
}

/// Phone camera and mock sources have no STREAM_STATE.
class NoStreamState implements StreamStatePort {
  const NoStreamState();

  @override
  Stream<DeviceStreamState> get streamStates => const Stream.empty();
}

class WsStreamControl implements StreamControlPort {
  final WebSocketClientLink _link;

  WsStreamControl(this._link);

  @override
  bool setStream({
    required bool paused,
    required int fpsMax,
    required int jpegQuality,
  }) {
    return _link.sendStreamControl(
      paused: paused,
      fpsMax: fpsMax,
      jpegQuality: jpegQuality,
    );
  }
}

/// Phone camera and mock sources have no STREAM_CONTROL: nothing is sent.
class NoStreamControl implements StreamControlPort {
  const NoStreamControl();

  @override
  bool setStream({
    required bool paused,
    required int fpsMax,
    required int jpegQuality,
  }) => false;
}
