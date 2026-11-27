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
/// - Gözlük tanımlı değilse ya da ağ desteği yoksa / bilgiler geçersizse
///   (`unsupported`, `invalid`) başlatma hata verir.
/// - **Katılma denemeleri:** `unavailable`, `timeout` ve `denied` (sistem
///   penceresi reddedildi, parola yanlış, gözlük kapalı: Android bunları ayırt
///   etmez) ard arda en çok [maxJoinAttempts] kez denenir ([joinRetryDelays]
///   aralıkla). Sonuncusu da başarısızsa deneme DURUR ve bağlantı durumu
///   `networkFailed` olur (asistan bunu bir kez söyler). Böylece reddedilen
///   sistem penceresi döngüye girmez. İlk deneme başarısız olsa da başlatma
///   başarılı sayılır.
/// - **Ağ durumu:** ağ geri gelince (`joined`) WebSocket geri çekilmesi atlanır
///   ve hemen bağlanılır. Ağ kaybolunca (`lost`) WebSocket denemeleri sürer; kayıp
///   [lostRejoinAfter]'dan uzun sürerse aynı bilgilerle yeniden katılınır. Kayıp
///   sonrası katılma çağrıları [rejoinWindow] içinde en çok [maxRejoins] kez
///   yapılır; aşılırsa `networkFailed`.
/// - **Dokunuşsuz toparlanma:** `networkFailed` durumu (3 başarısız deneme ya da
///   kayıp sonrası hakkın bitmesi) otomatik denemeyi DURDURMAZ. Durum ekranda
///   kalır, ama [slowRetryDelays] aralıkla (30 sn, sonra 60 sn tavan; sınırsız)
///   ağa yeniden katılmayı sürdürür; başarırsa WebSocket kendiliğinden başlar.
///   "5 dk içinde 5 hak" yalnız HIZLI döngüyü (15 sn bekleyip yeniden katılma)
///   sınırlar; sınır aşılınca yavaş döngü devralır, yani yük en çok dakikada bir
///   katılma çağrısıdır. "Yeniden dene" yedek olarak kalır.
/// - [retry] ("Yeniden dene") sayaçları sıfırlar, önce ağa yeniden katılır, sonra
///   WebSocket'i dener.
/// - Bağlanınca `Device` kaydına son bağlantı, yazılım ve protokol sürümü yazılır;
///   pil yüzdesi en çok `batteryRecordInterval`'de bir kaydedilir.
class DeviceSignalSource implements SignalSourcePort {
  final WebSocketClientLink _link;
  final DeviceNetworkPort _network;
  final PairedDeviceStore _store;
  final DateTime Function() _clock;

  final Duration batteryRecordInterval;

  /// Ard arda başarısız katılma denemelerinin en çoğu; sonuncusundan sonra durulur.
  final int maxJoinAttempts;

  /// Başarısız denemeden sonraki bekleme (n. başarısızlıktan sonra n. değer;
  /// liste kısaysa son değer).
  final List<Duration> joinRetryDelays;

  /// Ağ bu kadar süre kayıp kalırsa yeniden katılınır.
  final Duration lostRejoinAfter;

  /// DENEY C (varsayılan kapalı): kopmada ağ isteği bırakılmaz ve ağ geri gelince
  /// sistemin aynı isteği eşleştirmesi ([NetworkState.joined]) beklenir; yeni
  /// `join` (yeni sistem penceresi) yalnız [keepRequestFallbackAfter] sonra denenir.
  final bool keepNetworkRequest;
  final Duration keepRequestFallbackAfter;

  /// `networkFailed` sırasında otomatik yeniden katılma aralıkları (n. deneme için
  /// n. değer; liste kısaysa son değer = tavan).
  final List<Duration> slowRetryDelays;

  /// Kayıp sonrası katılma çağrısı sınırı: [rejoinWindow] içinde en çok [maxRejoins].
  final int maxRejoins;
  final Duration rejoinWindow;

  /// Geliştirme (`EYECON_NET=none`): ağa katılma ve kayıtlı gözlük şartını atla,
  /// doğrudan bağlantı adresine bağlan.
  final bool skipNetwork;

  final Completer<void> _never = Completer<void>();

  StreamSubscription<DeviceConnectionState>? _connectionSubscription;
  StreamSubscription<DeviceStatus>? _statusSubscription;
  StreamSubscription<NetworkState>? _networkSubscription;
  Timer? _joinTimer;
  Timer? _lostTimer;
  Timer? _slowTimer;

  /// `networkFailed` döneminde yapılan yavaş denemeler (aralık seçimi için).
  int _slowRetries = 0;

  /// Aynı kesintide ard arda başarısız katılma denemeleri; yalnız başarı ya da
  /// durdurma sıfırlar ("Yeniden dene" sıfırlamaz). Sesli yönlendirme bunu izler.
  int _failStreak = 0;
  final StreamController<int> _streak = StreamController<int>.broadcast();

  bool _running = false;

  /// Her `start`/`stop`'ta artar: eski çalışmanın geç gelen katılma sonucu yok sayılır.
  int _session = 0;

  /// Katılma çağrısı süren çalışma; aynı çalışmada ikinci çağrı yapılmaz.
  int? _joinInFlightSession;

  DeviceCredentials? _credentials;
  int _joinFailures = 0;

  /// Ağa en az bir kez katılındı (kayıp/dönüş olayları ancak sonra anlamlıdır).
  bool _everJoined = false;

  /// Katıldıktan sonra ağ kayboldu ve henüz geri gelmedi.
  bool _lost = false;

  /// Kayıp sonrası yapılan katılma çağrılarının zamanları.
  final List<DateTime> _rejoins = [];

  DateTime? _lastBatteryRecordAt;

  DeviceSignalSource({
    required WebSocketClientLink link,
    required DeviceNetworkPort network,
    required PairedDeviceStore store,
    DateTime Function()? clock,
    this.skipNetwork = false,
    this.batteryRecordInterval = const Duration(minutes: 5),
    this.maxJoinAttempts = 3,
    this.joinRetryDelays = const [Duration(seconds: 3), Duration(seconds: 6)],
    this.lostRejoinAfter = const Duration(seconds: 15),
    this.slowRetryDelays = const [Duration(seconds: 30), Duration(seconds: 60)],
    this.keepNetworkRequest = false,
    this.keepRequestFallbackAfter = const Duration(seconds: 120),
    this.maxRejoins = 5,
    this.rejoinWindow = const Duration(minutes: 5),
  }) : assert(maxJoinAttempts >= 1),
       assert(joinRetryDelays.isNotEmpty),
       assert(slowRetryDelays.isNotEmpty),
       _link = link,
       _network = network,
       _store = store,
       _clock = clock ?? DateTime.now;

  @override
  Future<void> get finished => _never.future;

  /// Ard arda başarısız katılma denemesi sayısı (0 = toparlandı ya da durduruldu).
  Stream<int> get joinFailureStreak => _streak.stream;

  @override
  String get label => 'Gözlük (WebSocket)';

  @override
  Future<void> start() async {
    if (_running) return;

    if (skipNetwork) {
      _running = true;
      _session++;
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
    _credentials = credentials;
    _resetJoinState();

    final session = ++_session;

    _connectionSubscription = _link.connectionStates.listen(_onConnection);
    _statusSubscription = _link.statuses.listen(_onStatus);
    _networkSubscription = _network.states.listen(_onNetwork);

    try {
      await _join(session);
    } catch (_) {
      await _teardown();
      rethrow;
    }
  }

  /// "Yeniden dene": sayaçları sıfırlar, önce ağa yeniden katılır, sonra
  /// WebSocket'i dener. Çalışmıyorken etkisizdir.
  void retry() {
    if (!_running) return;

    if (skipNetwork) {
      _link.retry();
      return;
    }

    _resetJoinState();
    _link.clearNetworkHold();

    unawaited(_joinInBackground(_session));
  }

  void _resetJoinState() {
    _joinTimer?.cancel();
    _lostTimer?.cancel();
    _slowTimer?.cancel();
    _joinTimer = null;
    _lostTimer = null;
    _slowTimer = null;
    _slowRetries = 0;
    _joinFailures = 0;
    _lost = false;
    _rejoins.clear();
  }

  void _noteFailure() {
    _failStreak++;
    _streak.add(_failStreak);
  }

  void _clearFailStreak() {
    if (_failStreak == 0) return;

    _failStreak = 0;
    _streak.add(0);
  }

  bool _isCurrent(int session) => _running && session == _session;

  /// Bir katılma denemesi. Kalıcı hata (`unsupported`, `invalid`) fırlatır;
  /// geçici hatalar yeniden deneme planlar ya da `networkFailed`'e geçer.
  Future<void> _join(int session, {bool recovery = false}) async {
    if (!_isCurrent(session) || _joinInFlightSession == session) return;

    final credentials = _credentials;

    if (credentials == null) return;

    if (recovery && !_takeRejoinBudget()) {
      _enterNetworkFailed();
      return;
    }

    _joinInFlightSession = session;

    try {
      await _network.join(
        ssid: credentials.ssid,
        passphrase: credentials.passphrase,
      );
    } on NetworkJoinException catch (error) {
      if (!_isCurrent(session)) return;

      if (_isRetryable(error.reason)) {
        _onJoinFailed(session, recovery: recovery);
        return;
      }

      throw DeviceSetupException(_messageFor(error));
    } finally {
      if (_joinInFlightSession == session) _joinInFlightSession = null;
    }

    if (!_isCurrent(session)) return;

    _onJoined();
  }

  /// Arka planda (zamanlayıcı, yeniden dene): kalıcı hata da `networkFailed` olur.
  Future<void> _joinInBackground(int session, {bool recovery = false}) async {
    try {
      await _join(session, recovery: recovery);
    } catch (_) {
      if (_isCurrent(session)) _enterNetworkFailed();
    }
  }

  static bool _isRetryable(String reason) =>
      reason == 'unavailable' || reason == 'timeout' || reason == 'denied';

  void _onJoinFailed(int session, {required bool recovery}) {
    _joinFailures++;
    _noteFailure();

    if (_joinFailures >= maxJoinAttempts) {
      _enterNetworkFailed();
      return;
    }

    final index = (_joinFailures - 1).clamp(0, joinRetryDelays.length - 1);

    _joinTimer?.cancel();
    _joinTimer = Timer(
      joinRetryDelays[index],
      () => unawaited(_joinInBackground(session, recovery: recovery)),
    );
  }

  /// Kayıp sonrası katılma bütçesinden bir hak alır; yoksa false.
  bool _takeRejoinBudget() {
    final now = _clock();

    _rejoins.removeWhere((at) => now.difference(at) >= rejoinWindow);

    if (_rejoins.length >= maxRejoins) return false;

    _rejoins.add(now);

    return true;
  }

  void _onJoined() {
    _joinTimer?.cancel();
    _lostTimer?.cancel();
    _joinTimer = null;
    _lostTimer = null;
    _joinFailures = 0;
    _lost = false;
    _everJoined = true;
    _slowTimer?.cancel();
    _slowTimer = null;
    _slowRetries = 0;
    _clearFailStreak();

    // Bağlantı zaten çalışıyorsa (kayıp sonrası, yeniden dene) geri çekilme
    // atlanır; ilk katılmada bağlantı başlar.
    if (_link.isRunning) {
      _link.retry();
    } else {
      _link.start();
    }
  }

  void _enterNetworkFailed() {
    _joinTimer?.cancel();
    _lostTimer?.cancel();
    _joinTimer = null;
    _lostTimer = null;
    _lost = false;

    _link.holdForNetwork();
    _scheduleSlowRetry(_session);
  }

  void _scheduleSlowRetry(int session) {
    _slowTimer?.cancel();

    final index = _slowRetries.clamp(0, slowRetryDelays.length - 1);

    _slowTimer = Timer(
      slowRetryDelays[index],
      () => unawaited(_slowRetry(session)),
    );
  }

  /// `networkFailed` sırasında sessiz yeniden katılma: durum ekranda hata olarak
  /// kalır; ağ bulunursa WebSocket başlar.
  Future<void> _slowRetry(int session) async {
    if (!_isCurrent(session)) return;

    final credentials = _credentials;

    if (credentials == null) return;

    if (_joinInFlightSession == session) {
      _scheduleSlowRetry(session);

      return;
    }

    _slowRetries++;
    _joinInFlightSession = session;

    var joined = false;

    try {
      await _network.join(
        ssid: credentials.ssid,
        passphrase: credentials.passphrase,
      );
      joined = true;
    } on NetworkJoinException {
      // Hangi nedenle olursa olsun denemeye devam edilir.
    } finally {
      if (_joinInFlightSession == session) _joinInFlightSession = null;
    }

    if (!_isCurrent(session)) return;

    if (joined) {
      _link.clearNetworkHold();
      _onJoined();

      return;
    }

    _noteFailure();

    if (_link.connectionState == DeviceConnectionState.networkFailed) {
      _scheduleSlowRetry(session);
    } else {
      // "Yeniden dene" bu denemenin sürdüğü sırada durumu değiştirdi.
      _onJoinFailed(session, recovery: false);
    }
  }

  void _onNetwork(NetworkState state) {
    if (!_running) return;

    // Kendi katılma çağrımızın olayları (joining/joined/failed) içeride ele alınır.
    if (_joinInFlightSession == _session) return;

    // Katılınamadı durumunda ek deneme açılmaz (yavaş zamanlayıcı çalışır); ama
    // Android ağı kendisi geri getirirse hemen bağlanılır.
    if (_link.connectionState == DeviceConnectionState.networkFailed) {
      if (state == NetworkState.joined) {
        _link.clearNetworkHold();
        _onJoined();
      }

      return;
    }

    if (!_everJoined) return;

    switch (state) {
      case NetworkState.lost:
        if (_lost) return;

        _lost = true;

        final session = _session;

        _lostTimer?.cancel();
        _lostTimer = Timer(
          keepNetworkRequest ? keepRequestFallbackAfter : lostRejoinAfter,
          () => unawaited(_joinInBackground(session, recovery: true)),
        );
      case NetworkState.joined:
        // Android ağı kendisi geri getirdi.
        if (!_lost) return;

        _onJoined();
      case NetworkState.idle:
      case NetworkState.joining:
      case NetworkState.failed:
        break;
    }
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
    _session++;
    _resetJoinState();
    _clearFailStreak();
    _everJoined = false;
    _joinInFlightSession = null;

    unawaited(_connectionSubscription?.cancel());
    unawaited(_statusSubscription?.cancel());
    unawaited(_networkSubscription?.cancel());
    _connectionSubscription = null;
    _statusSubscription = null;
    _networkSubscription = null;
    _running = false;
  }
}
