import 'dart:async';

import 'package:flutter/services.dart';

import '../../domain/ports/device_network_port.dart';

/// Android: `MainActivity` / `NetworkJoiner.kt` (`WifiNetworkSpecifier` +
/// `bindProcessToNetwork`). Katılım `eyecon/network` kanalıyla istenir; ağ
/// kaybı ve geri dönüşü `eyecon/network_events` olay kanalından gelir.
class AndroidNetworkAdapter implements DeviceNetworkPort {
  static const MethodChannel defaultChannel = MethodChannel('eyecon/network');
  static const EventChannel defaultEvents = EventChannel(
    'eyecon/network_events',
  );

  static const NetworkJoinException _unsupported = NetworkJoinException(
    'unsupported',
    'Bu cihaz gözlük ağına katılmayı desteklemiyor.',
  );

  final MethodChannel _channel;
  final EventChannel _events;

  /// DENEY D (varsayılan kapalı): `WifiNetworkSuggestion` yolu (`suggestJoin` /
  /// `suggestLeave`); `WifiNetworkSpecifier` yolu (`join` / `leave`) yerine.
  final bool useSuggestion;
  final void Function(String line)? _log;
  final DateTime Function() _clock;

  final StreamController<NetworkState> _states =
      StreamController<NetworkState>.broadcast();

  NetworkState _state = NetworkState.idle;
  StreamSubscription<dynamic>? _eventSubscription;

  /// When the network was last joined (a `join` that succeeded or an Android
  /// re-join); the `lost` line reports the time since then.
  DateTime? _joinedAt;

  /// [log] receives one `[NET]` line per join result and per network loss
  /// (class and milliseconds only; never the SSID, passphrase or an address).
  /// [clock] is injectable so the measured time can be tested.
  AndroidNetworkAdapter({
    MethodChannel? channel,
    EventChannel? events,
    void Function(String line)? log,
    DateTime Function()? clock,
    this.useSuggestion = false,
  }) : _channel = channel ?? defaultChannel,
       _events = events ?? defaultEvents,
       _log = log,
       _clock = clock ?? DateTime.now;

  @override
  NetworkState get state => _state;

  @override
  Stream<NetworkState> get states => _states.stream;

  /// [timeout]: sistem penceresi/ağ için bekleme süresi. Verilmezse kanala
  /// `timeoutMs` hiç gönderilmez ve Kotlin varsayılanı (30 sn) geçerlidir.
  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    Duration? timeout,
  }) async {
    _listenForEvents();
    _setState(NetworkState.joining);

    final started = _clock();

    try {
      await _channel
          .invokeMethod<String>(useSuggestion ? 'suggestJoin' : 'join', {
            'ssid': ssid,
            'passphrase': passphrase,
            if (timeout != null) 'timeoutMs': timeout.inMilliseconds,
          });

      _joinedAt = _clock();
      _logNet('joined', _joinedAt!.difference(started));
      _setState(NetworkState.joined);
    } on PlatformException catch (error) {
      _logNet(joinResultClass(error.code), _clock().difference(started));
      _setState(NetworkState.failed);

      // API < 29 (`unsupported_api`) mevcut "desteklenmiyor" durumudur. Diğer
      // kodlar olduğu gibi geçer (`cancelled`: istek `leave`/yeni `join` ile
      // kaldırıldı). Kotlin mesajları sabittir; SSID/parola içermez.
      if (error.code == 'unsupported_api') throw _unsupported;

      throw NetworkJoinException(
        error.code,
        error.message ?? 'Gözlük ağına katılınamadı.',
      );
    } on MissingPluginException {
      _logNet('failed', _clock().difference(started));
      _setState(NetworkState.failed);

      throw _unsupported;
    }
  }

  /// Result class of a failed join, from the Kotlin error code, for the `[NET]`
  /// line: `userDenied` (`denied`), `timeout` (`timeout`), `invalid`
  /// (`invalid`), otherwise `failed`.
  ///
  /// Android does NOT tell a rejected system dialog, a missing SSID, a wrong
  /// passphrase and a timeout apart: all of them arrive as `unavailable` and
  /// are `failed` here. `denied` is the missing-permission code
  /// (SecurityException), and `timeout` is never produced by Android (only
  /// recognised for compatibility), so in practice `userDenied` and `timeout`
  /// stay rare. No guess is made from the elapsed time (decided after real
  /// device data).
  static String joinResultClass(String code) {
    switch (code) {
      case 'denied':
        return 'userDenied';
      case 'timeout':
        return 'timeout';
      case 'invalid':
        return 'invalid';
      default:
        return 'failed';
    }
  }

  void _logNet(String resultClass, Duration elapsed) {
    _log?.call('[NET] sonuç=$resultClass süre=${elapsed.inMilliseconds} ms');
  }

  @override
  Future<void> leave() async {
    try {
      await _channel.invokeMethod<void>(
        useSuggestion ? 'suggestLeave' : 'leave',
      );
    } on PlatformException {
      // Bırakırken hata önemsizdir.
    } on MissingPluginException {
      // Platform yok.
    }

    unawaited(_eventSubscription?.cancel());
    _eventSubscription = null;

    _setState(NetworkState.idle);
  }

  void _listenForEvents() {
    _eventSubscription ??= _events.receiveBroadcastStream().listen((
      Object? event,
    ) {
      switch (event) {
        case 'joined':
          _joinedAt = _clock();
          _setState(NetworkState.joined);
        case 'lost':
          final joinedAt = _joinedAt;

          if (joinedAt != null) _logNet('lost', _clock().difference(joinedAt));

          _setState(NetworkState.lost);
      }
    }, onError: (Object _) {});
  }

  void _setState(NetworkState next) {
    if (_state == next) return;

    _state = next;

    if (!_states.isClosed) _states.add(next);
  }
}

/// Ağ katılımı gerektirmeyen ortamlar (iOS: uygulama kendi başına ağa
/// katılamaz, kullanıcı gözlüğün ağına Ayarlar'dan bağlanır; masaüstü; testler).
/// Bağlantı kurulmuş sayılır; erişilemezse WebSocket katmanı yeniden dener.
class PassthroughNetwork implements DeviceNetworkPort {
  final StreamController<NetworkState> _states =
      StreamController<NetworkState>.broadcast();

  NetworkState _state = NetworkState.idle;

  @override
  NetworkState get state => _state;

  @override
  Stream<NetworkState> get states => _states.stream;

  @override
  Future<void> join({required String ssid, required String passphrase}) async {
    _state = NetworkState.joined;
    _states.add(_state);
  }

  @override
  Future<void> leave() async {
    _state = NetworkState.idle;
    _states.add(_state);
  }
}
