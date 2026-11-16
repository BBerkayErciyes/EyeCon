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

  final StreamController<NetworkState> _states =
      StreamController<NetworkState>.broadcast();

  NetworkState _state = NetworkState.idle;
  StreamSubscription<dynamic>? _eventSubscription;

  AndroidNetworkAdapter({MethodChannel? channel, EventChannel? events})
    : _channel = channel ?? defaultChannel,
      _events = events ?? defaultEvents;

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

    try {
      await _channel.invokeMethod<String>('join', {
        'ssid': ssid,
        'passphrase': passphrase,
        if (timeout != null) 'timeoutMs': timeout.inMilliseconds,
      });

      _setState(NetworkState.joined);
    } on PlatformException catch (error) {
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
      _setState(NetworkState.failed);

      throw _unsupported;
    }
  }

  @override
  Future<void> leave() async {
    try {
      await _channel.invokeMethod<void>('leave');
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
          _setState(NetworkState.joined);
        case 'lost':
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
