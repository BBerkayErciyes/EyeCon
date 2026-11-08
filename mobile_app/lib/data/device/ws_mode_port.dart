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

  /// MODE_SET'in yanıtı sayılan MODE_STATE nedenleri (docs/device_protocol_v2.md
  /// §2.1 `cause`, §2.2 MODE_SET, §7 Q1): `phone` geçerli bir MODE_SET'in
  /// sonucudur, `sync` geçersiz bir MODE_SET'in yanıtıdır. `boot` (el sıkışma),
  /// `button` (üçlü basış) ve `override` (pil, Q20) yanıt değildir; bunlar
  /// yalnızca durum güncellemesi olarak işlenir (`_onModeState`).
  static const Set<ModeCause> replyCauses = {ModeCause.phone, ModeCause.sync};

  /// Yanıt gelir ve istenen kullanıcı moduysa true. Bağlı değilse, yanıt
  /// [setTimeout] içinde gelmezse (ör. Kritik pencerede MODE_SET yok sayılır)
  /// ya da beklerken bağlantı koparsa false.
  @override
  Future<bool> setMode(OperatingMode mode) async {
    final reply = Completer<bool>();

    // Gönderimden önce dinlenir: yanıt hemen gelebilir.
    final modeSubscription = _link.modeStates.listen((message) {
      if (reply.isCompleted || !replyCauses.contains(message.cause)) return;

      reply.complete(message.userMode == mode);
    });
    final connectionSubscription = _link.connectionStates.listen((state) {
      if (reply.isCompleted || state == DeviceConnectionState.connected) {
        return;
      }

      // Kopunca yeni bağlantının el sıkışma MODE_STATE'i yanıt sanılmasın.
      reply.complete(false);
    });

    try {
      if (!_link.sendModeSet(mode)) return false;

      return await reply.future.timeout(setTimeout, onTimeout: () => false);
    } finally {
      unawaited(modeSubscription.cancel());
      unawaited(connectionSubscription.cancel());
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
