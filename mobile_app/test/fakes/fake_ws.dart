import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mobile_app/data/device/ws_channel.dart';

/// Gözlük tarafı olarak davranabilen sahte WebSocket bağlantısı.
class FakeWsChannel implements WsChannel {
  final StreamController<Uint8List> _incoming = StreamController<Uint8List>();

  /// Telefonun gönderdiği mesajlar.
  final List<Uint8List> sent = [];

  bool closed = false;

  /// Telefonun `close` ile verdiği ya da gözlüğün `peerClose` ile gönderdiği kod.
  @override
  int? closeCode;
  String? closeReason;

  @override
  Stream<Uint8List> get messages => _incoming.stream;

  @override
  void send(Uint8List data) {
    if (closed) throw StateError('Bağlantı kapalı.');

    sent.add(data);
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    closeCode = code;
    closeReason = reason;

    // Dinleyici bırakılmış olabilir; close() tamamlanmayı beklemez.
    if (!_incoming.isClosed) unawaited(_incoming.close());
  }

  // --- Gözlük tarafı ---

  void receive(Uint8List data) => _incoming.add(data);

  /// Gözlük bağlantıyı kapattı ([code] kapanış koduyla) / Wi-Fi koptu (kodsuz).
  void peerClose([int? code]) {
    if (code != null) closeCode = code;

    _incoming.close();
  }

  /// Akış hatayla biter (soket hatası): telefon bunu kopma sayar.
  void failWithError() => _incoming.addError(const SocketException('hata'));

  /// Telefonun gönderdiği mesajlardan belirli türdekiler.
  List<Uint8List> sentOfType(int type) =>
      sent.where((m) => m.isNotEmpty && m[0] == type).toList();
}

class FakeWsConnector {
  final List<Uri> uris = [];
  final List<FakeWsChannel> channels = [];

  /// Bu kadar bağlanma denemesi hata verir.
  int failures = 0;

  Future<WsChannel> call(Uri uri) async {
    uris.add(uri);

    if (failures > 0) {
      failures--;
      throw const SocketException('Bağlanılamadı');
    }

    final channel = FakeWsChannel();

    channels.add(channel);

    return channel;
  }

  FakeWsChannel get last => channels.last;
}

// --- Gözlük mesajı üreticileri (protokol v2) ---

Uint8List helloBytes({
  int version = 2,
  int minCompatible = 2,
  String fw = 'fw',
}) {
  return Uint8List.fromList([
    0x01,
    version,
    minCompatible,
    0x1f,
    0x00,
    ...utf8.encode(fw),
  ]);
}

Uint8List tofBytes({
  int side = 0,
  int status = 0,
  int mm = 1500,
  int deviceMs = 1000,
}) {
  final b = ByteData(9)
    ..setUint8(0, 0x02)
    ..setUint8(1, side)
    ..setUint8(2, status)
    ..setUint16(3, mm, Endian.little)
    ..setUint32(5, deviceMs, Endian.little);

  return b.buffer.asUint8List();
}

Uint8List frameBytes({
  int sequence = 1,
  int reason = 1,
  int requestId = 0,
  int flags = 0,
  int tofLeft = 800,
  int tofRight = 0xFFFF,
  List<int> jpeg = const [0xff, 0xd8],
}) {
  final b = ByteData(21)
    ..setUint8(0, 0x03)
    ..setUint32(1, sequence, Endian.little)
    ..setUint32(5, 0, Endian.little)
    ..setUint16(9, tofLeft, Endian.little)
    ..setUint16(11, tofRight, Endian.little)
    ..setUint16(13, 640, Endian.little)
    ..setUint16(15, 480, Endian.little)
    ..setUint8(17, reason)
    ..setUint8(18, flags)
    ..setUint16(19, requestId, Endian.little);

  return Uint8List.fromList([...b.buffer.asUint8List(), ...jpeg]);
}

Uint8List statusBytes({int battery = 80, int flags = 0x38}) {
  final b = ByteData(8)
    ..setUint8(0, 0x04)
    ..setUint8(1, battery)
    ..setUint8(2, flags)
    ..setInt8(3, -50)
    ..setUint16(4, 3900, Endian.little)
    ..setUint16(6, 0, Endian.little);

  return b.buffer.asUint8List();
}

Uint8List modeStateBytes({
  int user = 1,
  int override = 0,
  int effective = 1,
  int cause = 4,
}) => Uint8List.fromList([0x05, user, override, effective, cause]);

Uint8List buttonBytes({int button = 0, int gesture = 0}) =>
    Uint8List.fromList([0x06, button, gesture, 0, 0, 0, 0]);

Uint8List sosBytes(int attempt) =>
    Uint8List.fromList([0x07, attempt, 0, 0, 0, 0]);

Uint8List streamStateBytes({int active = 1, int fps = 10, int quality = 12}) =>
    Uint8List.fromList([0x08, active, fps, quality]);
