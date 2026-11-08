import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/device/ws_channel.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fake_ws.dart';

/// Gerçek `dart:io` WebSocket'i ile, yerel bir sunucuya karşı.
void main() {
  late HttpServer server;
  late StreamController<WebSocket> sockets;

  setUp(() async {
    sockets = StreamController<WebSocket>.broadcast();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

    server.listen((request) async {
      if (request.uri.path == '/ws' &&
          WebSocketTransformer.isUpgradeRequest(request)) {
        sockets.add(await WebSocketTransformer.upgrade(request));
      } else {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      }
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await sockets.close();
  });

  Uri uri() => Uri.parse('ws://127.0.0.1:${server.port}/ws');

  test(
    'kanal ikili mesaj alır/gönderir ve kapanışı akışı bitirerek bildirir',
    () async {
      final accepted = sockets.stream.first;
      final channel = await connectDartIoWebSocket(uri());
      final remote = await accepted;

      final received = Completer<Uint8List>();

      channel.messages.listen((m) {
        if (!received.isCompleted) received.complete(m);
      });
      remote.add([1, 2, 3]);

      expect(await received.future.timeout(const Duration(seconds: 5)), [
        1,
        2,
        3,
      ]);

      final echoed = remote.first;

      channel.send(Uint8List.fromList([9, 8]));
      expect(await echoed.timeout(const Duration(seconds: 5)), [9, 8]);

      final done = channel.messages.drain<void>();

      await remote.close();
      await done.timeout(const Duration(seconds: 5));
    },
  );

  test('bağlanılamayan adres hata verir', () async {
    final port = server.port;

    await server.close(force: true);

    await expectLater(
      connectDartIoWebSocket(Uri.parse('ws://127.0.0.1:$port/ws')),
      throwsA(anything),
    );

    // tearDown için sunucuyu yeniden aç.
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  });

  test('link gerçek WebSocket üzerinden el sıkışır ve veri alır', () async {
    final accepted = sockets.stream.first;
    final link = WebSocketClientLink(
      connector: connectDartIoWebSocket,
      uri: uri(),
    );
    addTearDown(link.dispose);

    final connected = link.connectionStates.firstWhere(
      (s) => s == DeviceConnectionState.connected,
    );
    final readings = link.readings.first;

    link.start();

    final remote = await accepted;
    final ack = remote.first;

    remote.add(helloBytes());

    expect(await ack.timeout(const Duration(seconds: 5)), [0x80, 2, 2, 0]);
    await connected.timeout(const Duration(seconds: 5));

    remote.add(tofBytes(mm: 777));

    expect(
      (await readings.timeout(const Duration(seconds: 5))).distanceMm,
      777,
    );

    // Sunucu kapanınca link kopmayı fark eder.
    final lost = link.connectionStates.firstWhere(
      (s) => s == DeviceConnectionState.listening,
    );

    await remote.close();
    await lost.timeout(const Duration(seconds: 5));
  });

  test('uyumsuz gözlük: gerçek soket 4001 ile kapanır', () async {
    final accepted = sockets.stream.first;
    final link = WebSocketClientLink(
      connector: connectDartIoWebSocket,
      uri: uri(),
    );
    addTearDown(link.dispose);

    link.start();

    final remote = await accepted;

    // Kapanış çerçevesinin işlenmesi için sunucunun dinlemesi gerekir.
    remote.listen((_) {});
    remote.add(helloBytes(version: 1, minCompatible: 1));

    await remote.done.timeout(const Duration(seconds: 5));

    expect(remote.closeCode, 4001);
    expect(remote.closeReason, 'protocol_mismatch');
    expect(link.connectionState, DeviceConnectionState.incompatible);
  });

  test('kanal karşı tarafın kapanış kodunu verir', () async {
    final accepted = sockets.stream.first;
    final channel = await connectDartIoWebSocket(uri());
    final remote = await accepted;

    remote.listen((_) {});

    final done = channel.messages.toList();

    await remote.close(4001, 'protocol_mismatch');
    await done.timeout(const Duration(seconds: 5));

    expect(channel.closeCode, 4001);
  });

  test(
    'gözlük 4001 ile kapatırsa (gerçek soket) uyumsuz, yeniden denenmez',
    () async {
      final accepted = sockets.stream.first;
      final link = WebSocketClientLink(
        connector: connectDartIoWebSocket,
        uri: uri(),
      );
      addTearDown(link.dispose);

      link.start();

      final remote = await accepted;

      remote.listen((_) {});
      remote.add(helloBytes());

      await link.connectionStates
          .firstWhere((s) => s == DeviceConnectionState.connected)
          .timeout(const Duration(seconds: 5));

      final incompatible = link.connectionStates.firstWhere(
        (s) => s == DeviceConnectionState.incompatible,
      );

      await remote.close(4001, 'protocol_mismatch');
      await incompatible.timeout(const Duration(seconds: 5));

      // Geri çekilmenin ilk adımı (0,5 sn) geçse de yeni bağlantı açılmaz.
      var reconnected = false;
      final sub = sockets.stream.listen((_) => reconnected = true);

      await Future<void>.delayed(const Duration(seconds: 1));
      await sub.cancel();

      expect(reconnected, isFalse);
    },
  );
}
