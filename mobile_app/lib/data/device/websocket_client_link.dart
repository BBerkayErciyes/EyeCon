import 'dart:async';
import 'dart:typed_data';

import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/distance_reading.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/ports/device_ports.dart';
import 'device_protocol_v2.dart';
import 'handshake_policy.dart';
import 'ws_channel.dart';

/// Protokol v2 istemcisi (docs/device_protocol_v2.md): telefon, gözlüğün
/// SoftAP'ındaki WebSocket sunucusuna bağlanır.
///
/// - **El sıkışma:** gözlük HELLO gönderir; sürüm gerçekten denetlenir ve
///   HELLO_ACK ile yanıtlanır. Uyumsuzsa bağlantı 4001 `protocol_mismatch` ile
///   kapanır ve yeniden bağlanma denenmez (`retry()` ile açılır). El sıkışma
///   bitmeden gelen diğer mesajlar atılır.
/// - **Canlılık:** `dart:io` her 5 sn'de WebSocket ping'i atar (bkz.
///   `connectDartIoWebSocket`); ayrıca `livenessTimeout` boyunca hiç mesaj
///   gelmezse bağlantı kopmuş sayılır (gözlük 5 sn'de bir STATUS, saniyede
///   onlarca TOF gönderir).
/// - **Yeniden bağlanma:** kopunca ya da bağlanılamayınca artan bekleme ile
///   (`backoff`, son değerde sabit); başarılı el sıkışma sayacı sıfırlar.
/// - **SOS_ACK** bağlantı yokken verilirse saklanır ve (60 sn içinde) yeniden
///   bağlanınca iletilir. Gözlük SOS_EVENT'i onay gelene kadar yeniden gönderir;
///   mükerrer olayları `SosController` ayıklar.
class WebSocketClientLink {
  static final Uri defaultUri = Uri.parse('ws://192.168.4.1:8765/ws');

  static const int mismatchCloseCode = 4001;
  static const String mismatchCloseReason = 'protocol_mismatch';

  final WsConnector _connector;
  final Uri uri;
  final HandshakePolicy _policy;
  final DateTime Function() _clock;

  final Duration connectTimeout;
  final Duration handshakeTimeout;
  final Duration livenessTimeout;
  final List<Duration> backoff;

  /// Bağlantı yokken verilen SOS_ACK'in iletilebileceği en uzun süre.
  final Duration sosAckLifetime;

  /// Critical battery (decision 2026-11-08): the glasses switch the AP off
  /// ~300 ms after the last MODE_STATE(override=2) and reopen it as an SOS-only
  /// window. While the last MODE_STATE seen had override=2, a lost connection is
  /// retried every [criticalReconnectInterval] for up to [criticalReconnectWindow]
  /// (counted from the loss), then the normal [backoff] applies.
  final Duration criticalReconnectInterval;
  final Duration criticalReconnectWindow;

  final StreamController<DistanceReading> _readings =
      StreamController<DistanceReading>.broadcast();
  final StreamController<CameraFrame> _frames =
      StreamController<CameraFrame>.broadcast();
  final StreamController<DeviceStatus> _statuses =
      StreamController<DeviceStatus>.broadcast();
  final StreamController<V2ModeState> _modeStates =
      StreamController<V2ModeState>.broadcast();
  final StreamController<ButtonEvent> _buttons =
      StreamController<ButtonEvent>.broadcast();
  final StreamController<SosEvent> _sosEvents =
      StreamController<SosEvent>.broadcast();
  final StreamController<V2StreamState> _streamStates =
      StreamController<V2StreamState>.broadcast();
  final StreamController<FormatException> _protocolErrors =
      StreamController<FormatException>.broadcast();
  final StreamController<DeviceConnectionState> _connectionStates =
      StreamController<DeviceConnectionState>.broadcast();

  DeviceConnectionState _state = DeviceConnectionState.listening;

  WsChannel? _channel;
  StreamSubscription<Uint8List>? _subscription;
  Timer? _handshakeTimer;
  Timer? _livenessTimer;
  Timer? _reconnectTimer;

  /// Her bağlantı denemesinde artar; eski bağlantının geç gelen olayları yok sayılır.
  int _generation = 0;
  int _attempt = 0;
  bool _running = false;
  bool _blocked = false;
  bool _handshaken = false;

  int _nextRequestId = 1;

  /// Last MODE_STATE seen had override=2 (critical).
  bool _lastOverrideCritical = false;

  /// End of the fast-reconnect window; null outside one.
  DateTime? _fastReconnectUntil;

  SosOutcome? _pendingSosAck;
  DateTime? _pendingSosAckAt;

  V2Hello? hello;
  V2Status? lastStatus;

  /// Yok sayılan bilinmeyen mesaj sayısı.
  int unknownMessages = 0;

  /// Gönderilen FRAME_DONE sayısı (salt gözlem: geliştirici ekranı).
  int frameDoneSent = 0;

  int? _lastCloseCode;

  /// Reconnect attempts since the last successful HELLO (read-only, developer screen).
  int get reconnectAttempts => _attempt;

  /// WebSocket close code of the last closed channel, `null` = none seen (read-only).
  int? get lastCloseCode => _lastCloseCode;

  WebSocketClientLink({
    required WsConnector connector,
    Uri? uri,
    HandshakePolicy policy = const HandshakePolicy(),
    DateTime Function()? clock,
    this.connectTimeout = const Duration(seconds: 5),
    this.handshakeTimeout = const Duration(seconds: 3),
    this.livenessTimeout = const Duration(seconds: 12),
    this.sosAckLifetime = const Duration(seconds: 60),
    this.criticalReconnectInterval = const Duration(seconds: 2),
    this.criticalReconnectWindow = const Duration(seconds: 60),
    this.backoff = const [
      Duration(milliseconds: 500),
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
    ],
  }) : _connector = connector,
       uri = uri ?? defaultUri,
       _policy = policy,
       _clock = clock ?? DateTime.now;

  // --- Akışlar ---

  Stream<DistanceReading> get readings => _readings.stream;

  Stream<CameraFrame> get frames => _frames.stream;

  Stream<DeviceStatus> get statuses => _statuses.stream;

  Stream<V2ModeState> get modeStates => _modeStates.stream;

  Stream<ButtonEvent> get buttons => _buttons.stream;

  Stream<SosEvent> get sosEvents => _sosEvents.stream;

  Stream<V2StreamState> get streamStates => _streamStates.stream;

  /// Çözülemeyen mesajlar; bağlantı açık kalır.
  Stream<FormatException> get protocolErrors => _protocolErrors.stream;

  Stream<DeviceConnectionState> get connectionStates =>
      _connectionStates.stream;

  DeviceConnectionState get connectionState => _state;

  bool get isConnected => _handshaken;

  /// `start()` çağrıldı ve `stop()` çağrılmadı.
  bool get isRunning => _running;

  // --- Yaşam döngüsü ---

  /// Bağlanmayı (ve kopunca yeniden denemeyi) başlatır. Tekrar çağrılması zararsızdır.
  void start() {
    if (_running) return;

    _running = true;
    _blocked = false;
    _attempt = 0;
    _lastOverrideCritical = false;
    _fastReconnectUntil = null;

    if (_state == DeviceConnectionState.networkFailed) {
      _setState(DeviceConnectionState.listening);
    }

    unawaited(_connect());
  }

  /// Gözlüğün ağına katılınamadı (`DeviceSignalSource`): bağlantı denemeleri
  /// durur ve durum `networkFailed` olur. `clearNetworkHold()` / `retry()` /
  /// `start()` ile çıkılır. Çalışmıyorken de çağrılabilir.
  void holdForNetwork() {
    _blocked = true;
    _generation++;
    _fastReconnectUntil = null;

    _cancelTimers();
    _dropChannel(closeCode: 1001, closeReason: 'network unavailable');
    _setState(DeviceConnectionState.networkFailed);
  }

  /// `holdForNetwork()` durumundan çıkar (`listening`), ama bağlanmaz: çağıran
  /// ağa katılınca `retry()` ya da `start()` çağırır. Başka durumlarda etkisizdir.
  void clearNetworkHold() {
    if (_state != DeviceConnectionState.networkFailed) return;

    _blocked = false;
    _setState(DeviceConnectionState.listening);
  }

  Future<void> stop() async {
    _running = false;
    _generation++;

    _cancelTimers();
    _dropChannel(closeCode: 1000, closeReason: 'client stopped');

    _setState(DeviceConnectionState.listening);
  }

  /// Yeniden dener: uyumsuzluk nedeniyle durmuş bağlantıyı (ör. güncelleme sonrası)
  /// açar; bağlı değilken de bekleyen geri çekilme süresini atlayıp hemen bağlanır.
  /// Bağlıyken bir şey yapmaz.
  void retry() {
    if (!_running || _handshaken || _channel != null) return;

    _blocked = false;
    _attempt = 0;
    _reconnectTimer?.cancel();

    if (_state != DeviceConnectionState.listening) {
      _setState(DeviceConnectionState.listening);
    }

    unawaited(_connect());
  }

  Future<void> dispose() async {
    await stop();

    await Future.wait([
      _readings.close(),
      _frames.close(),
      _statuses.close(),
      _modeStates.close(),
      _buttons.close(),
      _sosEvents.close(),
      _streamStates.close(),
      _protocolErrors.close(),
      _connectionStates.close(),
    ]);
  }

  // --- Bağlanma ---

  Future<void> _connect() async {
    if (!_running || _blocked) return;

    final generation = ++_generation;

    _reconnectTimer?.cancel();

    final WsChannel channel;

    try {
      channel = await _connector(uri).timeout(connectTimeout);
    } catch (_) {
      if (generation == _generation) _scheduleReconnect();
      return;
    }

    if (!_running || generation != _generation) {
      unawaited(channel.close(1000, 'stale'));
      return;
    }

    _channel = channel;
    _subscription = channel.messages.listen(
      (data) => _onData(generation, data),
      onDone: () => _onClosed(generation, channel),
      onError: (Object _) => _onClosed(generation, channel),
      cancelOnError: true,
    );

    _handshakeTimer = Timer(
      handshakeTimeout,
      () => _onHandshakeTimeout(generation),
    );
  }

  void _scheduleReconnect() {
    if (!_running || _blocked) return;

    final fastUntil = _fastReconnectUntil;

    if (fastUntil != null) {
      if (_clock().isBefore(fastUntil)) {
        // SOS window after Critical: short fixed interval, back-off unchanged.
        _reconnectTimer?.cancel();
        _reconnectTimer = Timer(
          criticalReconnectInterval,
          () => unawaited(_connect()),
        );
        return;
      }

      _fastReconnectUntil = null;
    }

    final index = _attempt < backoff.length ? _attempt : backoff.length - 1;

    _attempt++;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(backoff[index], () => unawaited(_connect()));
  }

  void _onHandshakeTimeout(int generation) {
    if (generation != _generation || _handshaken) return;

    _loseConnection(generation);
  }

  void _onClosed(int generation, WsChannel channel) {
    if (generation != _generation) return;

    _lastCloseCode = channel.closeCode;

    // Gözlük uyumsuzluğu kendisi tespit etti (§3): HELLO_ACK(status=1) ile aynı
    // sonuç, yeniden bağlanma döngüsü yok. Diğer kodlar (1001, 1006, ...) ve
    // kodsuz kopma normal geri çekilmeye gider.
    if (channel.closeCode == mismatchCloseCode) {
      _blockIncompatible();
      return;
    }

    _loseConnection(generation);
  }

  void _blockIncompatible() {
    _blocked = true;
    _generation++;
    _fastReconnectUntil = null;
    _cancelTimers();

    _dropChannel(
      closeCode: mismatchCloseCode,
      closeReason: mismatchCloseReason,
    );
    _setState(DeviceConnectionState.incompatible);
  }

  /// Bağlantıyı bırakır ve (durmadıysak, uyumsuz değilse) yeniden bağlanır.
  void _loseConnection(int generation) {
    if (generation != _generation) return;

    _generation++;
    _cancelTimers();
    _dropChannel(closeCode: 1001, closeReason: 'connection lost');

    if (_state == DeviceConnectionState.connected) {
      _setState(DeviceConnectionState.listening);

      // The window starts when a critical connection is lost, not on each retry.
      if (_lastOverrideCritical) {
        _fastReconnectUntil = _clock().add(criticalReconnectWindow);
      }
    }

    _scheduleReconnect();
  }

  /// Kapatmayı beklemez: `dart:io` kapanış el sıkışması saniyeler sürebilir ve
  /// durum güncellemesi/yeniden bağlanma bunu beklememelidir.
  void _dropChannel({int? closeCode, String? closeReason}) {
    if (closeCode != null) _lastCloseCode = closeCode;

    final channel = _channel;
    final subscription = _subscription;

    _channel = null;
    _subscription = null;
    _handshaken = false;

    unawaited(subscription?.cancel());

    if (channel == null) return;

    unawaited(
      channel
          .close(closeCode, closeReason)
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  void _cancelTimers() {
    _handshakeTimer?.cancel();
    _livenessTimer?.cancel();
    _reconnectTimer?.cancel();
    _handshakeTimer = null;
    _livenessTimer = null;
    _reconnectTimer = null;
  }

  // --- Gelen mesajlar ---

  void _onData(int generation, Uint8List data) {
    if (generation != _generation) return;

    final V2Message message;

    try {
      message = DeviceProtocolV2.decode(data);
    } on FormatException catch (error) {
      if (!_protocolErrors.isClosed) _protocolErrors.add(error);
      return;
    }

    if (!_handshaken) {
      // El sıkışma bitmeden yalnızca HELLO işlenir.
      if (message is V2Hello) _onHello(generation, message);
      return;
    }

    _touchLiveness(generation);
    _dispatch(message);
  }

  void _onHello(int generation, V2Hello message) {
    final compatible = _policy.isCompatible(
      peerVersion: message.protocolVersion,
      peerMinCompatible: message.minCompatible,
    );

    _send(
      DeviceProtocolV2.encodeHelloAck(
        protocolVersion: _policy.version,
        minCompatible: _policy.minCompatible,
        accepted: compatible,
      ),
    );

    _handshakeTimer?.cancel();
    _handshakeTimer = null;

    if (!compatible) {
      _blockIncompatible();
      return;
    }

    hello = message;
    _handshaken = true;
    _attempt = 0;
    _fastReconnectUntil = null;

    _touchLiveness(generation);
    _setState(DeviceConnectionState.connected);
    _flushSosAck();
  }

  void _touchLiveness(int generation) {
    _livenessTimer?.cancel();
    _livenessTimer = Timer(livenessTimeout, () {
      if (generation == _generation) _loseConnection(generation);
    });
  }

  void _dispatch(V2Message message) {
    final now = _clock();

    switch (message) {
      case V2Hello():
        // Aynı bağlantıda ikinci HELLO anlamsızdır.
        break;
      case V2Tof():
        _readings.add(
          DistanceReading(
            side: message.side,
            status: message.status,
            distanceMm: message.distanceMm,
            timestamp: now,
          ),
        );
      case V2Frame():
        _frames.add(
          CameraFrame(
            sequence: message.sequence,
            receivedAt: now,
            jpegBytes: message.jpegBytes,
            width: message.width,
            height: message.height,
            tofLeftMm: message.tofLeftMm,
            tofRightMm: message.tofRightMm,
            requestId: message.requestId == 0 ? null : message.requestId,
            requestLatency: _takeCaptureLatency(message.requestId, now),
            flags: message.flags,
            saverBurst: message.reason == FrameReason.saverBurst,
          ),
        );
      case V2Status():
        lastStatus = message;
        _statuses.add(
          DeviceStatus(
            batteryPercent: message.batteryPercent,
            charging: message.charging,
            rssiDbm: message.rssi == 0 ? null : message.rssi,
            batteryFlag: message.critical
                ? BatteryFlag.critical
                : message.lowBattery
                ? BatteryFlag.low
                : BatteryFlag.normal,
            chipTempC: message.chipTempC,
            thermalLevel: message.thermalLevel,
            tofLeftOk: message.tofLeftOk,
            tofRightOk: message.tofRightOk,
          ),
        );
      case V2ModeState():
        _lastOverrideCritical = message.overrideKind == ModeOverride.critical;
        _modeStates.add(message);
      case V2ButtonEvent():
        _buttons.add(
          ButtonEvent(side: message.side, gesture: message.gesture, at: now),
        );
      case V2SosEvent():
        _sosEvents.add(SosEvent(attempt: message.attempt, at: now));
      case V2StreamState():
        _streamStates.add(message);
      case V2Unknown():
        unknownMessages++;
    }
  }

  // --- Gönderme ---

  bool _send(Uint8List data) {
    final channel = _channel;

    if (channel == null) return false;

    try {
      channel.send(data);
      return true;
    } catch (_) {
      return false;
    }
  }

  bool _sendWhenConnected(Uint8List data) => _handshaken && _send(data);

  bool sendHaptic(HapticCommand command) =>
      _sendWhenConnected(DeviceProtocolV2.encodeHaptic(command));

  /// FRAME_DONE (Saver ve istek kareleri). Full modda gönderilmez (çağıran karar verir).
  bool sendFrameDone(int sequence) {
    final sent = _sendWhenConnected(DeviceProtocolV2.encodeFrameDone(sequence));

    if (sent) frameDoneSent++;

    return sent;
  }

  bool sendModeSet(OperatingMode mode) =>
      _sendWhenConnected(DeviceProtocolV2.encodeModeSet(mode));

  /// Yalnızca Full modda anlamlıdır; çözünürlük 640x480'de sabittir.
  bool sendStreamControl({
    required bool paused,
    required int fpsMax,
    required int jpegQuality,
  }) {
    return _sendWhenConnected(
      DeviceProtocolV2.encodeStreamControl(
        paused: paused,
        fpsMax: fpsMax,
        jpegQuality: jpegQuality,
      ),
    );
  }

  /// Send time of recent CAPTURE_REQUESTs, for the diagnostic request->frame latency only.
  final Map<int, DateTime> _captureSentAt = {};

  Duration? _takeCaptureLatency(int requestId, DateTime now) {
    if (requestId == 0) return null;

    final sentAt = _captureSentAt.remove(requestId);

    return sentAt == null ? null : now.difference(sentAt);
  }

  /// İstek gönderildiyse kimliğini (1..65535), bağlı değilse null döner. Gelen
  /// kare aynı kimliği `CameraFrame.requestId` olarak taşır.
  int? sendCaptureRequest(CaptureResolution resolution) {
    if (!_handshaken) return null;

    final id = _nextRequestId;
    final sent = _send(DeviceProtocolV2.encodeCaptureRequest(resolution, id));

    if (!sent) return null;

    _nextRequestId = id % 0xFFFF + 1;
    _captureSentAt[id] = _clock();

    if (_captureSentAt.length > 16) {
      _captureSentAt.remove(_captureSentAt.keys.first);
    }

    return id;
  }

  /// SOS_ACK. Bağlı değilse saklanır; yeniden bağlanınca iletilir.
  void ackSos(SosOutcome outcome) {
    _pendingSosAck = outcome;
    _pendingSosAckAt = _clock();

    _flushSosAck();
  }

  void _flushSosAck() {
    final outcome = _pendingSosAck;
    final at = _pendingSosAckAt;

    if (outcome == null || at == null) return;

    if (_clock().difference(at) > sosAckLifetime) {
      _pendingSosAck = null;
      _pendingSosAckAt = null;
      return;
    }

    if (_sendWhenConnected(DeviceProtocolV2.encodeSosAck(outcome))) {
      _pendingSosAck = null;
      _pendingSosAckAt = null;
    }
  }

  void _setState(DeviceConnectionState next) {
    if (_state == next) return;

    _state = next;

    if (!_connectionStates.isClosed) _connectionStates.add(next);
  }
}
