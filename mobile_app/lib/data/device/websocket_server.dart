import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/ports/device_ports.dart';

/// Telefonun hotspot'unda çalışan WebSocket sunucusu; ESP32 istemci olarak
/// bağlanır (adres: hotspot ağ geçidi). Aynı anda tek istemci kabul eder,
/// yeni bağlanan eskisinin yerini alır.
class WebSocketServer {
  final int port;
  final String path;

  /// Sessizce kopan Wi-Fi bağlantısını algılamak için.
  final Duration pingInterval;

  HttpServer? _server;
  WebSocket? _client;

  final StreamController<Uint8List> _messages =
      StreamController<Uint8List>.broadcast();
  final StreamController<DeviceConnectionState> _states =
      StreamController<DeviceConnectionState>.broadcast();

  DeviceConnectionState _state = DeviceConnectionState.listening;

  WebSocketServer({
    this.port = 8765,
    this.path = '/ws',
    this.pingInterval = const Duration(seconds: 5),
  });

  Stream<Uint8List> get messages => _messages.stream;

  Stream<DeviceConnectionState> get states => _states.stream;

  DeviceConnectionState get state => _state;

  /// Port 0 ile başlatıldıysa gerçekte bağlanılan port.
  int? get boundPort => _server?.port;

  bool get isRunning => _server != null;

  Future<void> start() async {
    if (_server != null) return;

    final server = await HttpServer.bind(
      InternetAddress.anyIPv4,
      port,
      shared: true,
    );

    _server = server;
    server.listen(_onRequest);
  }

  Future<void> _onRequest(HttpRequest request) async {
    if (request.uri.path != path || !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final WebSocket socket;

    try {
      socket = await WebSocketTransformer.upgrade(request);
    } catch (_) {
      return;
    }

    final previous = _client;
    _client = socket;
    socket.pingInterval = pingInterval;

    if (previous != null) {
      unawaited(previous.close(WebSocketStatus.goingAway, 'replaced'));
    }

    _setState(DeviceConnectionState.connected);

    socket.listen(
      (Object? data) {
        if (data is List<int>) {
          _messages.add(data is Uint8List ? data : Uint8List.fromList(data));
        }
      },
      onDone: () => _onClientGone(socket),
      onError: (Object _) => _onClientGone(socket),
      cancelOnError: true,
    );
  }

  void _onClientGone(WebSocket socket) {
    // Yerine yenisi geldiyse eski soketin kapanışı durumu bozmamalı.
    if (!identical(_client, socket)) return;

    _client = null;
    _setState(DeviceConnectionState.listening);
  }

  void _setState(DeviceConnectionState state) {
    if (_state == state) return;

    _state = state;
    _states.add(state);
  }

  /// İstemci yoksa false döner (mesaj gönderilmedi).
  bool send(Uint8List data) {
    final client = _client;

    if (client == null) return false;

    client.add(data);
    return true;
  }

  Future<void> stop() async {
    final client = _client;
    final server = _server;

    _client = null;
    _server = null;

    await client?.close(WebSocketStatus.goingAway, 'server stopped');
    await server?.close(force: true);

    _setState(DeviceConnectionState.listening);
  }
}
