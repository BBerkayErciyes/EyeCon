import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mock_esp32/codec.dart';
import 'package:mock_esp32/scenario.dart';
import 'package:mock_esp32/server.dart';
import 'package:test/test.dart';

/// A plain dart:io client playing the phone.
class Phone {
  final WebSocket socket;
  final List<Message> received = [];
  final Stopwatch clock = Stopwatch()..start();
  final List<int> receivedAtMs = [];
  final Completer<void> done = Completer<void>();

  static final List<Phone> all = [];

  Phone._(this.socket) {
    all.add(this);
    socket.listen(
      (data) {
        received.add(decode(Uint8List.fromList(data as List<int>)));
        receivedAtMs.add(clock.elapsedMilliseconds);
      },
      onDone: done.complete,
    );
  }

  static Future<Phone> connect(MockServer server, {String path = '/ws'}) async =>
      Phone._(await WebSocket.connect('ws://127.0.0.1:${server.boundPort}$path'));

  Future<T> next<T extends Message>() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!received.any((m) => m is T)) {
      if (DateTime.now().isAfter(deadline)) fail('no ${T.toString()} within 5 s');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return received.whereType<T>().first;
  }

  void send(Message m) => socket.add(encode(m));
}

void main() {
  late MockServer server;
  late List<String> logs;
  late Phone phone;  // set by each test that connects

  Future<void> boot(Scenario scenario) async {
    logs = [];
    server = MockServer(scenario: scenario, port: 0, log: logs.add);
    await server.start();
  }

  tearDown(() async {
    for (final p in Phone.all) {
      await p.socket.close();
    }
    Phone.all.clear();
    await server.stop();
  });

  test('happy_path: HELLO first, HELLO_ACK accepted, then MODE_STATE and STATUS', () async {
    await boot(loadScenario('happy_path', Directory('scenarios')));
    phone = await Phone.connect(server);

    final hello = await phone.next<Hello>();
    expect(hello.protocolVersion, 2);
    expect(hello.minCompatible, 2);
    expect(hello.caps, 0x001f);
    expect(phone.received, hasLength(1), reason: 'nothing but HELLO before HELLO_ACK');

    phone.send(const HelloAck());

    final mode = await phone.next<ModeState>();
    expect(mode.cause, 0, reason: 'cause=boot on first connection');
    await phone.next<Status>();
  });

  test('messages before HELLO_ACK are dropped and the handshake still completes', () async {
    await boot(loadScenario('happy_path', Directory('scenarios')));
    phone = await Phone.connect(server);
    await phone.next<Hello>();

    phone.socket.add(fromHex('84 02'.replaceAll(' ', '')));

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(phone.received.whereType<ModeState>(), isEmpty);
    expect(logs.any((l) => l.contains('dropped MODE_SET before handshake')), isTrue);

    phone.send(const HelloAck());
    await phone.next<ModeState>();
  });

  test('version mismatch (phone judges peer incompatible): close code 4001', () async {
    await boot(loadScenario('happy_path', Directory('scenarios')));
    phone = await Phone.connect(server);
    await phone.next<Hello>();

    phone.send(const HelloAck(status: 1));
    await phone.done.future.timeout(const Duration(seconds: 5));

    expect(phone.socket.closeCode, 4001);
    expect(phone.socket.closeReason, 'protocol_mismatch');
  });

  test('version mismatch (phone is too old for the glasses): close code 4001', () async {
    await boot(loadScenario('happy_path', Directory('scenarios')));
    phone = await Phone.connect(server);
    await phone.next<Hello>();

    // Phone speaks v1 and only accepts >=1; glasses require >=2 -> they close.
    phone.send(const HelloAck(protocolVersion: 1, minCompatible: 1));
    await phone.done.future.timeout(const Duration(seconds: 5));

    expect(phone.socket.closeCode, 4001);
  });

  test('a truncated known message is logged and the connection stays open', () async {
    await boot(loadScenario('happy_path', Directory('scenarios')));
    phone = await Phone.connect(server);
    await phone.next<Hello>();

    phone.socket.add(fromHex('8002'));
    phone.send(const HelloAck());

    await phone.next<ModeState>();
    expect(logs.any((l) => l.contains('ERR  ProtocolFormatException')), isTrue);
  });

  test('no HELLO_ACK within ackTimeoutMs: glasses close the socket', () async {
    await boot(const Scenario(name: 't', ackTimeoutMs: 150));
    phone = await Phone.connect(server);
    await phone.next<Hello>();

    await phone.done.future.timeout(const Duration(seconds: 5));
    expect(phone.socket.closeCode, isNot(4001), reason: 'a timeout is not a version mismatch');
  });

  test('unknown paths are rejected with 404', () async {
    await boot(loadScenario('happy_path', Directory('scenarios')));
    phone = Phone._(await WebSocket.connect('ws://127.0.0.1:${server.boundPort}/ws'));

    await expectLater(
      WebSocket.connect('ws://127.0.0.1:${server.boundPort}/nope'),
      throwsA(isA<WebSocketException>()),
    );
  });

  test('log lines carry timestamp, direction, type and requestId, never payloads', () async {
    await boot(loadScenario('happy_path', Directory('scenarios')));
    phone = await Phone.connect(server);
    await phone.next<Hello>();
    phone.send(const HelloAck());
    await phone.next<Status>();

    final out = logs.firstWhere((l) => l.contains('OUT  HELLO'));
    expect(out, matches(RegExp(r'^\d{4}-\d\d-\d\dT[\d:.]+ OUT  HELLO\s+requestId=- len=\d+$')));
    expect(logs.any((l) => l.contains(' IN   HELLO_ACK')), isTrue);
  });

  group('slow_handshake', () {
    test('scenario file delays HELLO beyond the app timeout', () {
      final s = loadScenario('slow_handshake', Directory('scenarios'));

      expect(s.helloDelayMs, greaterThan(3000));
    });

    test('HELLO arrives only after the configured delay', () async {
      final s = loadScenario('slow_handshake', Directory('scenarios'))
          .copyWith(helloDelayMs: 400);
      await boot(s);
      phone = await Phone.connect(server);

      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(phone.received, isEmpty, reason: 'still waiting for the delayed HELLO');

      await phone.next<Hello>();
      expect(phone.receivedAtMs.first, greaterThanOrEqualTo(380));
    });
  });

  group('scenario loader', () {
    test('unknown scenario fails with the list of known ones', () {
      expect(
        () => loadScenario('nope', Directory('scenarios')),
        throwsA(isA<ScenarioException>().having((e) => e.message, 'message',
            allOf(contains('Unknown scenario "nope"'), contains('happy_path'), contains('slow_handshake')))),
      );
    });

    test('path traversal in the name is rejected', () {
      expect(() => loadScenario('../pubspec', Directory('scenarios')),
          throwsA(isA<ScenarioException>()));
    });

    test('invalid field types are reported', () {
      expect(() => Scenario.fromJson({'name': 'x', 'helloDelayMs': 'slow'}),
          throwsA(isA<ScenarioException>()));
      expect(() => Scenario.fromJson({'name': 'x', 'helloDelayMs': -1}),
          throwsA(isA<ScenarioException>()));
    });
  });
}
