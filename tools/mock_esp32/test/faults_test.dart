import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mock_esp32/codec.dart';
import 'package:mock_esp32/scenario.dart';
import 'package:mock_esp32/server.dart';
import 'package:test/test.dart';

/// A plain dart:io client playing the phone. Tolerates bad input: decode errors and text
/// frames are recorded instead of thrown.
class Phone {
  static final List<Phone> all = [];

  final WebSocket socket;
  final List<Message> received = [];
  final List<String> decodeErrors = [];
  final List<String> texts = [];
  final Completer<void> done = Completer<void>();

  Phone._(this.socket) {
    all.add(this);
    socket.listen((data) {
      if (data is String) {
        texts.add(data);
        return;
      }
      try {
        received.add(decode(Uint8List.fromList(data as List<int>)));
      } on ProtocolFormatException catch (e) {
        decodeErrors.add(e.message);
      }
    }, onDone: done.complete);
  }

  static Future<Phone> connect(MockServer server) async =>
      Phone._(await WebSocket.connect('ws://127.0.0.1:${server.boundPort}/ws'));

  List<T> all_<T extends Message>() => received.whereType<T>().toList();

  Future<T> wait<T extends Message>([
    bool Function(T m)? where,
    int skip = 0,
  ]) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (true) {
      final hits = received.whereType<T>().where(where ?? (_) => true).toList();
      if (hits.length > skip) return hits[skip];
      if (DateTime.now().isAfter(deadline)) fail('no matching $T within 5 s');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  void send(Message m) => socket.add(encode(m));
}

Future<void> pause([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late MockServer server;
  late List<String> logs;
  late Phone phone;

  Future<void> boot(Scenario scenario) async {
    logs = [];
    server = MockServer(scenario: scenario, port: 0, log: logs.add);
    await server.start();
  }

  /// Boots the server and completes the handshake. Waits for STATUS (sent right after
  /// MODE_STATE) unless the scenario is silent.
  Future<Phone> handshake({bool expectTraffic = true}) async {
    final p = await Phone.connect(server);
    await p.wait<Hello>();
    p.send(const HelloAck());
    if (expectTraffic) {
      final mode = await p.wait<ModeState>();
      await p.wait<Status>();
      // D7: no STREAM_STATE in the Critical window.
      if (mode.overrideKind != 2) await p.wait<StreamState>();
    }
    return p;
  }

  Future<void> connected(Scenario scenario) async {
    await boot(scenario);
    phone = await handshake();
  }

  tearDown(() async {
    for (final p in Phone.all) {
      await p.socket.close();
    }
    Phone.all.clear();
    await server.stop();
  });

  group('TOF', () {
    const tofScenario = Scenario(
      name: 'tof',
      statusIntervalMs: 0,
      tofIntervalMs: 20,
      initialTofMm: 1500,
      criticalApOff: false,
    );

    Tof lastOf(int side) => phone.all_<Tof>().lastWhere((t) => t.side == side);

    test(
      'default: no obstacle (out of range, 0xFFFF, status 1) until "tof <mm>" is typed',
      () async {
        await connected(
          const Scenario(name: 'd', statusIntervalMs: 0, tofIntervalMs: 20),
        );
        final t = await phone.wait<Tof>();

        expect([t.mm, t.status], [0xFFFF, 1]);
        server.runCommand('tof 1500');
        await phone.wait<Tof>((t) => t.mm == 1500 && t.status == 0);
      },
    );

    test(
      'both sides are sent periodically with the initial distance',
      () async {
        await connected(tofScenario);
        await pause(300);

        final left = phone.all_<Tof>().where((t) => t.side == 0).toList();
        final right = phone.all_<Tof>().where((t) => t.side == 1).toList();

        expect(
          left.length,
          inInclusiveRange(5, 20),
          reason: '20 ms period for ~0.3 s',
        );
        expect((left.length - right.length).abs(), lessThanOrEqualTo(1));
        expect(left.every((t) => t.mm == 1500 && t.status == 0), isTrue);
      },
    );

    test(
      '"tof <mm>" changes both sides; "tof none right" only the right one',
      () async {
        await connected(tofScenario);

        expect(server.runCommand('tof 800'), contains('800'));
        await phone.wait<Tof>((t) => t.side == 1 && t.mm == 800);
        expect([lastOf(0).mm, lastOf(1).mm], [800, 800]);

        server.runCommand('tof none right');
        await phone.wait<Tof>((t) => t.side == 1 && t.mm == 0xFFFF);
        final r = lastOf(1);
        expect([r.mm, r.status], [0xFFFF, 1]);
        expect([lastOf(0).mm, lastOf(0).status], [800, 0]);
      },
    );

    test(
      '"tof invalid" reports status 2 with no reading; 65535 counts as out of range',
      () async {
        await connected(tofScenario);

        server.runCommand('tof invalid left');
        await phone.wait<Tof>((t) => t.side == 0 && t.status == 2);
        expect(lastOf(0).mm, 0xFFFF);

        server.runCommand('tof 65535 left');
        await phone.wait<Tof>((t) => t.side == 0 && t.status == 1);
      },
    );

    test('bad arguments are rejected and change nothing', () async {
      await connected(tofScenario);

      for (final bad in [
        'tof',
        'tof abc',
        'tof -5',
        'tof 70000',
        'tof 100 up',
      ]) {
        expect(server.runCommand(bad), startsWith('usage'), reason: bad);
      }
      expect(server.state.tofLeftMm, 1500);
    });

    test(
      'TOF keeps flowing in the Critical SOS window; tofIntervalMs 0 disables it',
      () async {
        await connected(tofScenario);
        server.runCommand('battery 4');
        await phone.wait<ModeState>((s) => s.overrideKind == 2);
        final n = phone.all_<Tof>().length;
        await phone.wait<Tof>(null, n + 2);

        await server.stop();
        await boot(
          const Scenario(name: 'off', statusIntervalMs: 0, tofIntervalMs: 0),
        );
        final quiet = await handshake();
        await pause(200);
        expect(quiet.all_<Tof>(), isEmpty);
      },
    );
  });

  group('drop_reconnect', () {
    const dropper = Scenario(
      name: 'drop',
      statusIntervalMs: 0,
      tofIntervalMs: 0,
      dropAfterMs: 100,
      downMs: 350,
    );

    test(
      'socket is closed abruptly (1011), refused while down, then a second handshake works',
      () async {
        await boot(dropper);
        final events = <String>[];
        server.events.listen(events.add);

        final first = await handshake();
        await first.done.future.timeout(const Duration(seconds: 3));
        expect(first.socket.closeCode, 1011);
        expect(events, contains('dropped'));

        // Down: the app would see a connect error here.
        await expectLater(
          Phone.connect(server),
          throwsA(isA<WebSocketException>()),
        );
        expect(events, contains('refused'));

        await pause(400);

        final second = await Phone.connect(server);
        await second.wait<Hello>();
        second.send(const HelloAck());
        final mode = await second.wait<ModeState>();
        await second.wait<StreamState>();

        expect(mode.cause, 4, reason: 'sync after the first session');
        expect(events.where((e) => e == 'handshake_ok').length, 2);
      },
    );

    test('dropCount limits the drops: the second session stays up', () async {
      await boot(dropper);
      final first = await handshake();
      await first.done.future.timeout(const Duration(seconds: 3));
      await pause(400);

      final second = await handshake();
      await pause(400);

      expect(second.done.isCompleted, isFalse);
    });

    test('dropCount 2 drops the second session too', () async {
      await boot(dropper.copyWithDrops(dropCount: 2));
      final first = await handshake();
      await first.done.future.timeout(const Duration(seconds: 3));
      await pause(400);

      final second = await handshake();
      await second.done.future.timeout(const Duration(seconds: 3));
    });
  });

  group('malformed', () {
    const mal = Scenario(name: 'mal', statusIntervalMs: 50, tofIntervalMs: 0);

    test(
      'each kind is sent and logged; the connection stays open and traffic continues',
      () async {
        await connected(mal);

        for (final kind in ['short', 'unknown', 'badlen', 'empty', 'text']) {
          expect(server.runCommand('malformed $kind'), 'sent malformed $kind');
        }
        server.runCommand('malformed hex 05');
        await pause(200);

        // The client saw: 2 decode errors that are TOF/FRAME too short + empty + 05 too short.
        expect(phone.decodeErrors.length, 4);
        expect(
          phone.decodeErrors.any((e) => e.contains('TOF needs 9')),
          isTrue,
        );
        expect(
          phone.decodeErrors.any((e) => e.contains('FRAME needs 21')),
          isTrue,
        );
        expect(phone.decodeErrors.any((e) => e.contains('empty')), isTrue);
        expect(phone.texts, ['hello']);
        expect(phone.all_<RawMessage>().single.type, 0x7f);
        expect(phone.done.isCompleted, isFalse);

        final before = phone.all_<Status>().length;
        await phone.wait<Status>(null, before);

        final mal0 = logs.where((l) => l.contains('MAL  ')).toList();
        expect(mal0.length, 6);
        expect(
          mal0.any((l) => l.contains('MAL  short hex=020000 len=3')),
          isTrue,
        );
        expect(
          mal0.any((l) => l.contains('MAL  unknown hex=7f01020304 len=5')),
          isTrue,
        );
        expect(mal0.any((l) => l.contains('MAL  empty hex= len=0')), isTrue);
        expect(
          mal0.any((l) => l.contains('MAL  text text frame "hello"')),
          isTrue,
        );
      },
    );

    test('the server survives and serves a second client afterwards', () async {
      await connected(mal);
      server.runCommand('malformed short');
      server.runCommand('malformed badlen');
      server.runCommand('malformed empty');
      await pause();

      final second = await handshake();
      final mode = await second.wait<ModeState>();

      expect(mode.cause, 4);
      expect(server.runCommand('status'), contains('client=connected'));
    });

    test('bad usage is reported without sending anything', () async {
      await connected(mal);

      expect(server.runCommand('malformed'), startsWith('usage'));
      expect(
        server.runCommand('malformed nope'),
        contains('unknown malformed kind'),
      );
      expect(server.runCommand('malformed hex zz'), startsWith('usage'));
      expect(server.runCommand('malformed hex 123'), startsWith('usage'));
      await pause(100);
      expect(phone.decodeErrors, isEmpty);
    });

    test('without a client the command says so', () async {
      await boot(mal);
      expect(server.runCommand('malformed short'), contains('no client'));
    });

    test('garbage from the phone does not stop the server either', () async {
      await connected(mal);
      phone.socket.add(Uint8List(0));
      phone.socket.add(Uint8List.fromList([0x7f, 1]));
      phone.socket.add(Uint8List.fromList([0x84])); // MODE_SET with no payload
      phone.socket.add('text');
      await pause();

      phone.send(const ModeSet(0));
      await phone.wait<ModeState>((s) => s.cause == 1);
    });
  });

  group('silent', () {
    test('after the handshake nothing is sent', () async {
      await boot(const Scenario(name: 'silent', silent: true));
      final p = await handshake(expectTraffic: false);
      await pause(500);

      expect(p.received.map((m) => m.type), [MsgType.hello]);
      expect(p.done.isCompleted, isFalse);
    });

    test('stopPongs: a client that pings sees no pong and gives up', () async {
      await boot(const Scenario(name: 'silent', silent: true, stopPongs: true));
      final p = await Phone.connect(server);
      p.socket.pingInterval = const Duration(milliseconds: 100);
      await p.wait<Hello>();
      p.send(const HelloAck());

      await p.done.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () => fail('client never noticed the missing pong'),
      );
      expect(p.received.map((m) => m.type), [MsgType.hello]);
    });

    test('a new client replaces a silent one', () async {
      await boot(const Scenario(name: 'silent', silent: true, stopPongs: true));
      await handshake(expectTraffic: false);
      final replacement = await Phone.connect(server);

      await replacement.wait<Hello>();
    });
  });

  group('capture_no_reply', () {
    test(
      'CAPTURE_REQUEST is read but never answered; other requests still work',
      () async {
        await connected(
          const Scenario(
            name: 'cnr',
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            ignoreCapture: true,
          ),
        );
        final ignored = server.events.firstWhere(
          (e) => e.startsWith('capture_ignored'),
        );

        phone.send(const CaptureRequest(resolution: 1, requestId: 7));
        expect(
          await ignored.timeout(const Duration(seconds: 5)),
          'capture_ignored:7',
        );
        await pause(300);
        expect(phone.all_<Frame>(), isEmpty);

        phone.send(const ModeSet(0));
        await phone.wait<ModeState>((s) => s.cause == 1);
        expect(phone.all_<Frame>(), isEmpty);
      },
    );
  });

  group('critical_drop', () {
    const crit = Scenario(
      name: 'crit',
      statusIntervalMs: 0,
      tofIntervalMs: 0,
      criticalDropDelayMs: 50,
      sosIntervalMs: 40,
    );

    test(
      'Critical: STATUS + MODE_STATE(override 2) go out, then the socket closes and the AP refuses',
      () async {
        await connected(crit);
        final events = <String>[];
        server.events.listen(events.add);

        server.runCommand('battery 4');
        await phone.done.future.timeout(const Duration(seconds: 3));

        final mode = phone.all_<ModeState>().last;
        expect([mode.overrideKind, mode.cause], [2, 3]);
        expect(phone.all_<Status>().last.flags & 0x04, 0x04);
        expect(phone.socket.closeCode, 1011);
        expect(events, contains('critical_drop'));
        expect(server.runCommand('status'), contains('AP=off'));

        await expectLater(
          Phone.connect(server),
          throwsA(isA<WebSocketException>()),
        );
      },
    );

    test(
      'a button press opens the SOS window: reconnect works, MODE_SET/CAPTURE ignored, SOS served',
      () async {
        await connected(crit);
        server.runCommand('battery 4');
        await phone.done.future.timeout(const Duration(seconds: 3));

        expect(server.runCommand('b single'), contains('SOS window open'));
        final p = await handshake();
        final mode = await p.wait<ModeState>();
        expect([mode.overrideKind, mode.cause], [2, 4]);

        p.send(const ModeSet(2));
        p.send(const CaptureRequest(resolution: 1, requestId: 3));
        await pause();
        expect(p.all_<ModeState>().length, 1);
        expect(p.all_<Frame>(), isEmpty);

        server.runCommand('sos');
        await p.wait<SosEvent>();
        p.send(const SosAck(0));
        await pause(100);
        expect(server.runCommand('status'), contains('SOS=idle'));
      },
    );

    test(
      'recovery to >= 8 % brings the AP back; wake with the AP on does nothing',
      () async {
        await connected(crit);
        server.runCommand('battery 4');
        await phone.done.future.timeout(const Duration(seconds: 3));
        expect(server.runCommand('wake'), contains('AP on'));
        expect(
          server.runCommand('wake'),
          contains('idle timer restarted'),
          reason: 'a press while the window is open',
        );

        server.runCommand('battery 60');
        final p = await handshake();
        expect((await p.wait<ModeState>()).overrideKind, 0);
      },
    );

    test('battery 3 with no client switches the AP off too', () async {
      await boot(crit);

      server.runCommand('battery 3');

      await expectLater(
        Phone.connect(server),
        throwsA(isA<WebSocketException>()),
      );
    });

    test(
      'criticalApOff false keeps the socket open in Critical (not firmware behaviour)',
      () async {
        await connected(
          const Scenario(
            name: 'c',
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            criticalApOff: false,
          ),
        );
        server.runCommand('battery 4');
        await phone.wait<ModeState>((s) => s.overrideKind == 2);
        await pause(200);

        expect(phone.done.isCompleted, isFalse);
      },
    );
  });

  group('scenario files', () {
    final dir = Directory('scenarios');

    test('all fault scenarios load with their settings', () {
      final tofS = loadScenario('tof_stream', dir);
      final drop = loadScenario('drop_reconnect', dir);
      final mal = loadScenario('malformed', dir);
      final silent = loadScenario('silent', dir);
      final capture = loadScenario('capture_no_reply', dir);
      final critical = loadScenario('critical_drop', dir);

      expect(tofS.script.map((s) => s.command), [
        'tof 800',
        'tof none',
        'tof invalid',
        'tof 1500',
      ]);
      expect(
        [drop.dropAfterMs, drop.downMs, drop.dropCount, drop.dropCloseCode],
        [4000, 3000, 1, 1011],
      );
      expect(mal.script.map((s) => s.command), [
        'malformed short',
        'malformed unknown',
        'malformed badlen',
        'malformed empty',
        'malformed text',
      ]);
      expect([silent.silent, silent.stopPongs], [true, true]);
      expect(capture.ignoreCapture, isTrue);
      expect(
        [critical.criticalApOff, critical.criticalDropDelayMs],
        [true, 300],
      );
      expect(
        availableScenarios(dir),
        containsAll([
          'tof_stream',
          'drop_reconnect',
          'malformed',
          'silent',
          'capture_no_reply',
          'critical_drop',
        ]),
      );
    });

    test('every scenario file is listed in the README', () {
      final readme = File('README.md').readAsStringSync();
      for (final name in availableScenarios(dir)) {
        expect(readme, contains('`$name`'), reason: name);
      }
    });

    test('reserved close codes and bad values are rejected', () {
      for (final bad in [1005, 1006, 1015, 2000]) {
        expect(
          () => Scenario.fromJson({'name': 'x', 'dropCloseCode': bad}),
          throwsA(isA<ScenarioException>()),
          reason: '$bad',
        );
      }
      expect(
        () => Scenario.fromJson({'name': 'x', 'silent': 'yes'}),
        throwsA(isA<ScenarioException>()),
      );
      expect(
        () => Scenario.fromJson({'name': 'x', 'dropAfterMs': -1}),
        throwsA(isA<ScenarioException>()),
      );
      expect(
        Scenario.fromJson({'name': 'x', 'dropCloseCode': 4001}).dropCloseCode,
        4001,
      );
    });
  });
}

extension on Scenario {
  Scenario copyWithDrops({required int dropCount}) => Scenario(
    name: name,
    statusIntervalMs: statusIntervalMs,
    tofIntervalMs: tofIntervalMs,
    dropAfterMs: dropAfterMs,
    downMs: downMs,
    dropCount: dropCount,
  );
}
