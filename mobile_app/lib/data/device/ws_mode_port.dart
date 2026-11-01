import 'dart:async';

import '../../domain/entities/operating_mode.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/mode_ports.dart';
import 'device_protocol_v2.dart';
import 'websocket_client_link.dart';

/// Gerçek gözlükte mod yetkisi firmware'dedir: bu port yalnızca `MODE_STATE`'i
/// yansıtır, kendi başına mod hesaplamaz. Arayüz de iyimser güncelleme yapmaz;
/// `setMode` cevabı firmware'in bir sonraki `MODE_STATE`'inden alınır.
class WsModePort implements ModePort {
  final WebSocketClientLink _link;

  /// MODE_SET'e firmware'in MODE_STATE ile yanıtlaması için beklenen süre.
  final Duration setTimeout;

  final StreamController<ModeState> _states =
      StreamController<ModeState>.broadcast();

  ModeState _state = const ModeState(power: PowerState.grace);

  StreamSubscription<V2ModeState>? _modeSubscription;
  StreamSubscription<DeviceConnectionState>? _connectionSubscription;

  WsModePort(this._link, {this.setTimeout = const Duration(seconds: 2)});

  @override
  ModeState get state => _state;

  @override
  Stream<ModeState> get states => _states.stream;

  @override
  void start() {
    if (_modeSubscription != null) return;

    _modeSubscription = _link.modeStates.listen(_onModeState);
    _connectionSubscription = _link.connectionStates.listen(_onConnection);
  }

  @override
  Future<void> stop() async {
    unawaited(_modeSubscription?.cancel());
    unawaited(_connectionSubscription?.cancel());
    _modeSubscription = null;
    _connectionSubscription = null;
  }

  void _onModeState(V2ModeState message) {
    // Kritik pilde gözlük yalnızca SOS penceresi için bağlanır.
    final power = message.overrideKind == ModeOverride.critical
        ? PowerState.sosWindow
        : PowerState.active;

    _publish(
      ModeState(
        userMode: message.userMode,
        overrideKind: message.overrideKind,
        power: power,
        effective: message.effective,
        cause: message.cause,
      ),
    );
  }

  void _onConnection(DeviceConnectionState connection) {
    if (connection == DeviceConnectionState.connected) return;

    // Bağlantı yokken kamera kullanılamaz; kullanıcı modu (son bilinen) korunur.
    // Gözlük tarafındaki asıl durum yeniden bağlanınca MODE_STATE ile gelir.
    _publish(
      ModeState(
        userMode: _state.userMode,
        power: PowerState.grace,
        cause: ModeCause.sync,
      ),
    );
  }

  @override
  Future<bool> setMode(OperatingMode mode) async {
    final reply = _link.modeStates.first.timeout(setTimeout);

    if (!_link.sendModeSet(mode)) {
      unawaited(reply.then<void>((_) {}, onError: (Object _) {}));
      return false;
    }

    try {
      return (await reply).userMode == mode;
    } on TimeoutException {
      return false;
    }
  }

  /// Üçlü basış döngüsünü firmware kendisi yürütür; burada bir etki yoktur.
  @override
  Future<OperatingMode?> cycle() async => _state.userMode;

  /// Uyandıran basış telefona hiç raporlanmaz (erişim noktası kapalıdır).
  @override
  Future<bool> wakeFromButton() async => false;

  @override
  Future<void> sosAcknowledged() async {}

  void _publish(ModeState next) {
    if (next == _state) return;

    _state = next;

    if (!_states.isClosed) _states.add(next);
  }
}
