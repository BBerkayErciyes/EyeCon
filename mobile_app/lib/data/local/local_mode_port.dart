import 'dart:async';

import '../../domain/entities/operating_mode.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/mode_ports.dart';
import '../../domain/services/mode_controller.dart';

/// `ModePort`'un yerel uygulaması: `ModeController` firmware'in yerine geçer.
/// `phone` ve `mock` ortamlarında kullanılır; pil durumu ve bağlantı olayları
/// kendisine bağlı portlardan akar. Gerçek gözlükte yerini `MODE_STATE`'i
/// yansıtan bir WebSocket adaptörü alır.
class LocalModePort implements ModePort {
  final ModeController _controller;
  final DeviceStatusPort? _status;
  final DeviceConnectionPort? _connection;
  final Duration tickInterval;

  StreamSubscription<Object?>? _statusSubscription;
  StreamSubscription<DeviceConnectionState>? _connectionSubscription;
  Timer? _timer;

  LocalModePort(
    this._controller, {
    DeviceStatusPort? status,
    DeviceConnectionPort? connection,
    this.tickInterval = const Duration(seconds: 1),
  })  : _status = status,
        _connection = connection;

  /// Tekrar çağrılması zararsızdır.
  void start({bool autoTick = true}) {
    if (_statusSubscription != null || _connectionSubscription != null) return;

    final connection = _connection;

    if (connection != null) {
      _apply(connection.state);
      _connectionSubscription = connection.states.listen(_apply);
    }

    _statusSubscription = _status?.statuses.listen((status) {
      final battery = status.batteryPercent;

      if (battery != null) _controller.onBattery(battery);
    });

    if (autoTick) _timer ??= Timer.periodic(tickInterval, (_) => tick());
  }

  /// Zamanlayıcıları ilerletir (testlerde elle çağrılır).
  void tick() => _controller.tick();

  void _apply(DeviceConnectionState state) {
    if (state == DeviceConnectionState.connected) {
      _controller.onClientConnected();
    } else {
      _controller.onClientLost();
    }
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;

    await _statusSubscription?.cancel();
    await _connectionSubscription?.cancel();

    _statusSubscription = null;
    _connectionSubscription = null;
  }

  @override
  ModeState get state => _controller.state;

  @override
  Stream<ModeState> get states => _controller.changes;

  @override
  Future<bool> setMode(OperatingMode mode) async =>
      _controller.setUserMode(mode);

  @override
  Future<OperatingMode?> cycle() async => _controller.cycle();

  @override
  Future<bool> wakeFromButton() async => _controller.onButtonPress();

  @override
  Future<void> sosAcknowledged() async => _controller.onSosAcked();
}
