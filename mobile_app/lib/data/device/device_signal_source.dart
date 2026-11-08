import 'dart:async';

import '../../application/device/paired_device_store.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/ports/device_network_port.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/signal_source_port.dart';
import 'websocket_client_link.dart';

/// Gözlük kurulumu tamamlanmadığı ya da kalıcı olarak engellendiği için
/// başlatma hatası. `toString` kullanıcıya gösterilecek mesajdır.
class DeviceSetupException implements Exception {
  final String message;

  const DeviceSetupException(this.message);

  @override
  String toString() => message;
}

/// Gerçek gözlük: kayıtlı SSID/parolayla gözlüğün SoftAP ağına katılır, ardından
/// WebSocket istemcisini (protokol v2) başlatır.
///
/// - Gözlük tanımlı değilse ya da ağ izni/desteği yoksa başlatma hata verir.
/// - Ağ geçici olarak bulunamazsa (`unavailable`, `timeout`) başlatma başarılı
///   sayılır ve arka planda artan beklemeyle yeniden denenir; asistan bu sırada
///   "bağlantı yok" durumunda çalışır, gözlük açılınca kendiliğinden bağlanır.
/// - Bağlanınca `Device` kaydına son bağlantı, yazılım ve protokol sürümü yazılır;
///   pil yüzdesi en çok `batteryRecordInterval`'de bir kaydedilir.
class DeviceSignalSource implements SignalSourcePort {
  final WebSocketClientLink _link;
  final DeviceNetworkPort _network;
  final PairedDeviceStore _store;
  final DateTime Function() _clock;

  final Duration batteryRecordInterval;
  final List<Duration> joinBackoff;

  /// Geliştirme (`EYECON_NET=none`): ağa katılma ve kayıtlı gözlük şartını atla,
  /// doğrudan bağlantı adresine bağlan.
  final bool skipNetwork;

  final Completer<void> _never = Completer<void>();

  StreamSubscription<DeviceConnectionState>? _connectionSubscription;
  StreamSubscription<DeviceStatus>? _statusSubscription;
  Timer? _joinTimer;

  bool _running = false;
  int _joinAttempt = 0;
  DateTime? _lastBatteryRecordAt;

  DeviceSignalSource({
    required WebSocketClientLink link,
    required DeviceNetworkPort network,
    required PairedDeviceStore store,
    DateTime Function()? clock,
    this.skipNetwork = false,
    this.batteryRecordInterval = const Duration(minutes: 5),
    this.joinBackoff = const [
      Duration(seconds: 3),
      Duration(seconds: 6),
      Duration(seconds: 12),
      Duration(seconds: 20),
    ],
  })  : _link = link,
        _network = network,
        _store = store,
        _clock = clock ?? DateTime.now;

  @override
  Future<void> get finished => _never.future;

  @override
  String get label => 'Gözlük (WebSocket)';

  @override
  Future<void> start() async {
    if (_running) return;

    if (skipNetwork) {
      _running = true;
      _connectionSubscription = _link.connectionStates.listen(_onConnection);
      _statusSubscription = _link.statuses.listen(_onStatus);
      _link.start();
      return;
    }

    final credentials = await _store.credentials();

    if (credentials == null) {
      throw const DeviceSetupException(
        'Gözlük tanımlı değil. Ayarlar > Gözlük bölümünden ağ adını ve '
        'parolayı girin.',
      );
    }

    _running = true;
    _joinAttempt = 0;

    _connectionSubscription = _link.connectionStates.listen(_onConnection);
    _statusSubscription = _link.statuses.listen(_onStatus);

    try {
      await _join(credentials);
    } catch (_) {
      await _teardown();
      rethrow;
    }
  }

  Future<void> _join(DeviceCredentials credentials) async {
    try {
      await _network.join(
        ssid: credentials.ssid,
        passphrase: credentials.passphrase,
      );
    } on NetworkJoinException catch (error) {
      if (error.reason == 'unavailable' || error.reason == 'timeout') {
        _scheduleJoinRetry(credentials);
        return;
      }

      throw DeviceSetupException(_messageFor(error));
    }

    _joinTimer?.cancel();
    _link.start();
  }

  void _scheduleJoinRetry(DeviceCredentials credentials) {
    if (!_running) return;

    final index =
        _joinAttempt < joinBackoff.length ? _joinAttempt : joinBackoff.length - 1;

    _joinAttempt++;
    _joinTimer?.cancel();
    _joinTimer = Timer(joinBackoff[index], () async {
      if (!_running) return;

      try {
        await _join(credentials);
      } catch (_) {
        // Kalıcı hata (izin geri alındı vb.): yeniden denemeyi bırak.
      }
    });
  }

  String _messageFor(NetworkJoinException error) {
    switch (error.reason) {
      case 'denied':
        return 'Gözlük ağına katılma izni verilmedi. Telefonun ağ iznini kontrol edin.';
      case 'unsupported':
        return 'Bu telefon gözlük ağına otomatik katılamıyor. Gözlüğün Wi-Fi '
            'ağına telefon ayarlarından bağlanın.';
      case 'invalid':
        return 'Gözlük ağ adı veya parolası geçersiz. Ayarlar > Gözlük bölümünü kontrol edin.';
      default:
        return error.message;
    }
  }

  void _onConnection(DeviceConnectionState state) {
    if (state != DeviceConnectionState.connected) return;

    final hello = _link.hello;

    unawaited(
      _store
          .markConnected(
            firmware: hello?.firmware,
            protoVersion: hello?.protocolVersion,
          )
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  void _onStatus(DeviceStatus status) {
    final percent = _link.lastStatus?.batteryPercent;

    if (percent == null) return;

    final now = _clock();
    final last = _lastBatteryRecordAt;

    if (last != null && now.difference(last) < batteryRecordInterval) return;

    _lastBatteryRecordAt = now;

    unawaited(
      _store.recordBattery(percent).then<void>((_) {}, onError: (Object _) {}),
    );
  }

  /// Bağlantıyı bırakır; ağ isteği kaldırılır (süreç bağlaması çözülür).
  @override
  Future<void> stop() async {
    _running = false;

    await _teardown();
    await _link.stop();
    if (!skipNetwork) await _network.leave();
  }

  Future<void> _teardown() async {
    _joinTimer?.cancel();
    _joinTimer = null;

    unawaited(_connectionSubscription?.cancel());
    unawaited(_statusSubscription?.cancel());
    _connectionSubscription = null;
    _statusSubscription = null;
    _running = false;
  }
}
