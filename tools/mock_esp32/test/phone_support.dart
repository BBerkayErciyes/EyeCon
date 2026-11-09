// Raw WebSocket "phone" shared by the half-open and ToF-profile tests (not a test file).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mock_esp32/codec.dart';
import 'package:mock_esp32/scenario.dart';
import 'package:mock_esp32/server.dart';
import 'package:test/test.dart';

class RawPhone {
  final WebSocket socket;
  final List<Message> received = [];
  final Completer<void> done = Completer<void>();

  RawPhone._(this.socket) {
    socket.listen(
      (data) => received.add(decode(Uint8List.fromList(data as List<int>))),
      onDone: done.complete,
      onError: (Object _) {
        if (!done.isCompleted) done.complete();
      },
    );
  }

  static Future<RawPhone> connect(MockServer server) async => RawPhone._(
    await WebSocket.connect('ws://127.0.0.1:${server.boundPort}/ws'),
  );

  Iterable<Frame> get burstFrames =>
      received.whereType<Frame>().where((f) => f.reason == 0);

  Future<void> until(
    bool Function() test, [
    String what = 'condition',
    Duration timeout = const Duration(seconds: 5),
  ]) async {
    final deadline = DateTime.now().add(timeout);
    while (!test()) {
      if (DateTime.now().isAfter(deadline)) fail('timeout waiting for $what');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  void send(Message m) => socket.add(encode(m));

  /// Answers every burst frame with FRAME_DONE (a well-behaved phone).
  StreamSubscription<void>? autoAck;
}

class SimRig {
  final MockServer server;
  final List<String> events = [];
  final List<RawPhone> phones = [];

  SimRig._(this.server);

  static Future<SimRig> start(Scenario scenario) async {
    final server = MockServer(scenario: scenario, port: 0, log: (_) {});
    final rig = SimRig._(server);
    server.events.listen(rig.events.add);
    await server.start();
    return rig;
  }

  /// Connects and completes the handshake (HELLO, HELLO_ACK, first MODE_STATE).
  Future<RawPhone> handshake() async {
    final before = events.where((e) => e == 'handshake_ok').length;
    final phone = await RawPhone.connect(server);
    phones.add(phone);
    await phone.until(() => phone.received.any((m) => m is Hello), 'HELLO');
    phone.send(const HelloAck());
    await phone.until(
      () => events.where((e) => e == 'handshake_ok').length > before,
      'handshake_ok',
    );
    return phone;
  }

  Future<void> stop() async {
    for (final p in phones) {
      await p.socket.close().timeout(
        const Duration(seconds: 1),
        onTimeout: () => null,
      );
    }
    await server.stop();
  }
}

Future<void> pause([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));
