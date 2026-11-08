import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Tek bir WebSocket bağlantısı; testlerde sahtesi kullanılır.
abstract class WsChannel {
  /// Gelen ikili mesajlar. Bağlantı kapanınca (normal ya da hata) akış biter.
  Stream<Uint8List> get messages;

  void send(Uint8List data);

  Future<void> close([int? code, String? reason]);

  /// Karşı tarafın kapanış kodu (ör. gözlükten 4001 `protocol_mismatch`).
  /// Yalnızca `messages` bittikten sonra anlamlıdır; bilinmiyorsa null
  /// (kapanış çerçevesi gelmeden kopan bağlantı).
  int? get closeCode;
}

typedef WsConnector = Future<WsChannel> Function(Uri uri);

/// `dart:io` WebSocket'i. Telefon her 5 sn'de bir ping gönderir (protokol §1);
/// pong gelmezse `dart:io` bağlantıyı kapatır ve akış biter.
Future<WsChannel> connectDartIoWebSocket(Uri uri) async {
  final socket = await WebSocket.connect(uri.toString());

  socket.pingInterval = const Duration(seconds: 5);

  return _DartIoWsChannel(socket);
}

class _DartIoWsChannel implements WsChannel {
  final WebSocket _socket;
  final StreamController<Uint8List> _messages =
      StreamController<Uint8List>.broadcast();

  _DartIoWsChannel(this._socket) {
    _socket.listen(
      (Object? data) {
        if (data is List<int>) {
          _messages.add(data is Uint8List ? data : Uint8List.fromList(data));
        }
      },
      onDone: _messages.close,
      onError: (Object _) => _messages.close(),
      cancelOnError: true,
    );
  }

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  void send(Uint8List data) => _socket.add(data);

  @override
  Future<void> close([int? code, String? reason]) =>
      _socket.close(code, reason);

  @override
  int? get closeCode => _socket.closeCode;
}
