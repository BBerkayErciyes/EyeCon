// Behaviour decided for protocol v2.1 (docs/device_protocol_v2_open_questions.md, Decision
// column). Test names start with the question number.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mock_esp32/battery.dart';
import 'package:mock_esp32/codec.dart';
import 'package:mock_esp32/scenario.dart';
import 'package:mock_esp32/server.dart';
import 'package:test/test.dart';

/// A plain dart:io client playing the phone.
class Phone {
  static final List<Phone> all = [];

  final WebSocket socket;
  late final StreamSubscription<dynamic> sub;
  final List<Message> received = [];
  final Completer<void> done = Completer<void>();

  Phone._(this.socket) {
    all.add(this);
    sub = socket.listen(
      (data) => received.add(decode(Uint8List.fromList(data as List<int>))),
      onDone: done.complete,
    );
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

  Future<void> closed([int seconds = 5]) => done.future.timeout(
    Duration(seconds: seconds),
    onTimeout: () => fail('socket not closed within $seconds s'),
  );
}

Future<void> pause([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late MockServer server;
  late List<String> logs;
  late List<String> events;
  late Phone phone;

  Future<void> boot(Scenario scenario) async {
    logs = [];
    events = [];
    server = MockServer(scenario: scenario, port: 0, log: logs.add);
    server.events.listen(events.add);
    await server.start();
  }

  Future<Phone> handshake() async {
    final p = await Phone.connect(server);
    await p.wait<Hello>();
    p.send(const HelloAck());
    final mode = await p.wait<ModeState>();
    await p.wait<Status>();
    // D7: in the Critical window there is no STREAM_STATE.
    if (mode.overrideKind != 2) await p.wait<StreamState>();
    return p;
  }

  Future<void> connected(Scenario scenario) async {
    await boot(scenario);
    phone = await handshake();
  }

  /// Retries while the mock refuses (down window), like the app's reconnect loop.
  Future<Phone> reconnect() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (true) {
      try {
        return await handshake();
      } on WebSocketException {
        if (DateTime.now().isAfter(deadline)) rethrow;
        await pause(50);
      }
    }
  }

  tearDown(() async {
    for (final p in Phone.all) {
      await p.socket.close();
    }
    Phone.all.clear();
    await server.stop();
  });

  const quiet = Scenario(name: 'q', statusIntervalMs: 0, tofIntervalMs: 0);

  group('#1 invalid MODE_SET', () {
    test(
      '#1 userMode > 2: unchanged, MODE_STATE cause=sync; also after a valid change',
      () async {
        await connected(quiet);
        phone.send(const ModeSet(0));
        await phone.wait<ModeState>((s) => s.cause == 1);

        phone.send(const ModeSet(7));
        final reply = await phone.wait<ModeState>((s) => s.cause == 4);

        expect([reply.userMode, reply.effectiveMode], [0, 0]);
        expect(events, contains('mode_set_invalid:7'));
      },
    );

    test(
      '#1/#14 in Critical an invalid MODE_SET is ignored like any MODE_SET',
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
        final n = phone.all_<ModeState>().length;

        phone.send(const ModeSet(9));
        await pause();

        expect(phone.all_<ModeState>().length, n);
      },
    );
  });

  group('#4 triple press', () {
    test(
      '#4/D1 Low in Saver: flag set, override stays 0 (no MODE_STATE); triple cycles the user mode, '
      'override=1 only once the cap really lowers Full to Saver',
      () async {
        await connected(quiet); // boots in Saver
        final modes = phone.all_<ModeState>().length;
        server.runCommand('battery 14');
        final low = await phone.wait<Status>((s) => s.batteryPct == 14);
        await pause(100);

        expect(
          low.flags & 0x02,
          0x02,
          reason: 'the lowBattery flag follows the battery',
        );
        expect(
          phone.all_<ModeState>().length,
          modes,
          reason: 'Saver in Low: override=0, nothing changed',
        );

        server.runCommand('b triple'); // Saver -> Full
        final toFull = await phone.wait<ModeState>((s) => s.cause == 2);
        expect(
          [toFull.userMode, toFull.effectiveMode, toFull.overrideKind],
          [2, 1, 1],
          reason: 'Full is capped to Saver: override=1',
        );
        await pause(100);
        expect(
          phone.all_<StreamState>().every((s) => s.active == 0),
          isTrue,
          reason: 'no stream in Low',
        );
        expect(phone.all_<Frame>(), isEmpty);

        server.runCommand('b triple'); // Full -> Home
        final toHome = await phone.wait<ModeState>((s) => s.cause == 2, 1);
        expect(
          [toHome.userMode, toHome.effectiveMode, toHome.overrideKind],
          [0, 0, 0],
          reason: 'Home in Low: nothing is capped, override=0',
        );

        server.runCommand('b triple'); // Home -> Saver
        final toSaver = await phone.wait<ModeState>((s) => s.cause == 2, 2);
        expect([toSaver.userMode, toSaver.overrideKind], [1, 0]);

        server.runCommand('battery 60');
        await phone.wait<Status>(
          (s) => s.batteryPct == 60 && s.flags & 0x02 == 0,
        );
        await pause(100);
        expect(
          server.state.userMode,
          1,
          reason: 'the cycled user mode is kept after Low',
        );
        expect(
          phone.all_<ModeState>().where((m) => m.cause == 3),
          isEmpty,
          reason: 'override never changed: no cause=3 MODE_STATE',
        );
      },
    );

    test(
      '#4/D1 Low in Full then recovery: override 1 -> 0 with cause=3, stream restarts',
      () async {
        await connected(
          const Scenario(
            name: 'f',
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            savedMode: 2,
          ),
        );
        server.runCommand('battery 14');
        final capped = await phone.wait<ModeState>((s) => s.overrideKind == 1);
        expect(
          [capped.userMode, capped.effectiveMode, capped.cause],
          [2, 1, 3],
        );

        server.runCommand('battery 60');
        final back = await phone.wait<ModeState>(
          (s) => s.cause == 3 && s.overrideKind == 0,
        );
        expect([back.userMode, back.effectiveMode], [2, 2]);
      },
    );

    test(
      '#4 in the Critical window triple is ignored (no BUTTON_EVENT, no mode change)',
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
        final n = phone.all_<ModeState>().length;

        expect(server.runCommand('b triple'), contains('Critical'));
        await pause();

        expect(phone.all_<ButtonEvent>(), isEmpty);
        expect(phone.all_<ModeState>().length, n);
        expect(server.state.userMode, 1);
      },
    );
  });

  group('#6 SOS across reconnects', () {
    const sos = Scenario(
      name: 'sos',
      statusIntervalMs: 0,
      tofIntervalMs: 0,
      sosIntervalMs: 40,
      sosMaxAttempts: 5,
      downMs: 150,
    );

    test(
      '#6 a drop keeps the SOS pending; after HELLO_ACK it restarts at attempt 1 (new budget)',
      () async {
        await connected(sos);
        server.runCommand('sos');
        await phone.wait<SosEvent>((e) => e.attempt == 3);

        expect(server.runCommand('drop'), 'dropped');
        await phone.closed();
        expect(phone.socket.closeCode, 1011);
        expect(server.runCommand('status'), contains('SOS=pending'));

        final second = await reconnect();
        final attempts = <int>[];
        await second.wait<SosEvent>((e) => e.attempt == 5);
        attempts.addAll(second.all_<SosEvent>().map((e) => e.attempt));
        expect(attempts.take(5), [
          1,
          2,
          3,
          4,
          5,
        ], reason: 'a fresh budget of sosMaxAttempts');
        expect(events, contains('sos_resumed'));
      },
    );

    test('#6 the SOS_ACK on the new connection ends it', () async {
      await connected(sos);
      server.runCommand('sos');
      await phone.wait<SosEvent>();
      server.runCommand('drop');
      await phone.closed();

      final second = await reconnect();
      await second.wait<SosEvent>((e) => e.attempt == 1);
      second.send(const SosAck(0));
      await pause(150);

      expect(events, contains('sos_acked:0'));
      expect(server.runCommand('status'), contains('SOS=idle'));
      final n = second.all_<SosEvent>().length;
      await pause(200);
      expect(second.all_<SosEvent>().length, n);
    });

    test(
      '#6 a hold that completes during the handshake is queued and sent after HELLO_ACK',
      () async {
        await boot(sos);
        final p = await Phone.connect(server);
        await p.wait<Hello>();

        expect(server.runCommand('sos'), contains('waiting'));
        await pause(100);
        expect(
          p.all_<SosEvent>(),
          isEmpty,
          reason: 'nothing but HELLO before HELLO_ACK',
        );

        p.send(const HelloAck());
        final first = await p.wait<SosEvent>();
        expect(first.attempt, 1);
        final order = p.received.map((m) => m.type).toList();
        expect(
          order.indexOf(MsgType.sosEvent),
          greaterThan(order.indexOf(MsgType.streamState)),
          reason: 'after MODE_STATE, STATUS, STREAM_STATE',
        );
      },
    );

    test(
      '#6/D2 a hold with no client waits for a phone and sends once it handshakes in time',
      () async {
        await boot(sos);
        expect(server.runCommand('sos'), contains('waiting'));
        await pause(20);
        expect(events, contains('sos_waiting_for_phone'));

        final p = await handshake();
        expect((await p.wait<SosEvent>()).attempt, 1);
      },
    );

    test(
      '#6 the 60 s overall cap ends the SOS even with budget left',
      () async {
        await connected(
          const Scenario(
            name: 'cap',
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            sosIntervalMs: 40,
            sosMaxAttempts: 200,
            sosMaxTotalMs: 300,
            ignoreSosAck: true,
          ),
        );
        final sw = Stopwatch()..start();
        final gaveUp = server.events.firstWhere((e) => e == 'sos_gave_up');

        server.runCommand('sos');
        await gaveUp.timeout(const Duration(seconds: 5));

        expect(sw.elapsedMilliseconds, inInclusiveRange(250, 1500));
        expect(phone.all_<SosEvent>().length, lessThan(20));
        expect(
          logs.any(
            (l) => l.contains('within 300 ms') && l.contains('failed haptic'),
          ),
          isTrue,
        );
      },
    );

    test('#6 the cap also runs while the SOS is pending (no client)', () async {
      await boot(const Scenario(name: 'cap', sosMaxTotalMs: 150));
      final gaveUp = server.events.firstWhere((e) => e == 'sos_gave_up');

      server.runCommand('sos');
      await gaveUp.timeout(const Duration(seconds: 5));

      expect(server.runCommand('status'), contains('SOS=idle'));
    });

    test(
      '#6 sos_reconnect.json: hold and drop in the same instant, attempt 1 again after reconnect',
      () async {
        final file = loadScenario('sos_reconnect', Directory('scenarios'));
        expect(file.script.map((s) => (s.command, s.once)), [
          ('sos', true),
          ('drop', true),
        ]);
        expect(
          [file.script[0].atMs, file.script[1].atMs, file.downMs],
          [1000, 1000, 3000],
        );
        expect(file.ignoreSosAck, isFalse);

        // Same scenario, faster clock.
        await boot(
          Scenario(
            name: file.name,
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            downMs: 200,
            script: [
              for (final s in file.script)
                ScriptStep(50, s.command, once: s.once),
            ],
          ),
        );
        final first = await handshake();
        await first.closed();
        expect(first.all_<SosEvent>().map((e) => e.attempt), [1]);
        expect(first.socket.closeCode, 1011);

        final second = await reconnect();
        await second.wait<SosEvent>((e) => e.attempt == 1);
        second.send(const SosAck(1));
        await pause(300);

        expect(
          second.done.isCompleted,
          isFalse,
          reason: '"once" steps do not run again',
        );
        expect(events.where((e) => e == 'dropped').length, 1);
        expect(events, contains('sos_acked:1'));
      },
    );
  });

  group('#7 battery millivolts', () {
    test('#7 table points and linear interpolation', () {
      final points = {
        100: 4200,
        90: 4110,
        80: 4020,
        70: 3950,
        60: 3870,
        50: 3840,
        40: 3800,
        30: 3770,
        20: 3730,
        15: 3710,
        10: 3690,
        5: 3610,
        0: 3270,
      };
      points.forEach(
        (pct, mv) => expect(batteryMvForPct(pct), mv, reason: '$pct %'),
      );

      expect(batteryMvForPct(95), 4155);
      expect(batteryMvForPct(3), 3474); // 3270 + 340 * 3/5
      expect(batteryMvForPct(12), 3698); // 3690 + 20 * 2/5
      for (var p = 1; p <= 100; p++) {
        expect(
          batteryMvForPct(p),
          greaterThan(batteryMvForPct(p - 1)),
          reason: 'monotonic at $p',
        );
      }
    });

    test('#7 STATUS carries the table voltage', () async {
      await connected(
        const Scenario(name: 'b', statusIntervalMs: 50, tofIntervalMs: 0),
      );
      expect(
        phone.all_<Status>().first.batteryMv,
        4020,
        reason: 'default 80 %',
      );

      server.runCommand('battery 50');
      final st = await phone.wait<Status>((s) => s.batteryPct == 50);
      expect(st.batteryMv, 3840);
    });
  });

  group('#8 boot mode', () {
    test('#8 nothing saved: boots in Saver with cause=boot', () async {
      expect(Scenario.fromJson({'name': 'x'}).savedMode, isNull);
      await connected(quiet);

      final m = phone.all_<ModeState>().single;
      expect([m.userMode, m.cause], [1, 0]);
    });

    test('#8 savedMode is the mode the glasses boot into', () async {
      await connected(
        const Scenario(
          name: 'h',
          statusIntervalMs: 0,
          tofIntervalMs: 0,
          savedMode: 0,
        ),
      );

      final m = phone.all_<ModeState>().single;
      expect([m.userMode, m.effectiveMode, m.cause], [0, 0, 0]);
      expect(Scenario.fromJson({'name': 'x', 'savedMode': 2}).bootMode, 2);
    });

    test('#8 the old "initialMode" field is rejected with a hint', () {
      expect(
        () => Scenario.fromJson({'name': 'x', 'initialMode': 1}),
        throwsA(
          isA<ScenarioException>().having(
            (e) => e.message,
            'message',
            contains('savedMode'),
          ),
        ),
      );
    });
  });

  group('#9 liveness', () {
    test('#9 default ping interval is 5 s', () {
      expect(const Scenario(name: 'x').pingIntervalMs, 5000);
      expect(Scenario.fromJson({'name': 'x'}).pingIntervalMs, 5000);
    });

    test(
      '#9 a phone that sends nothing (but answers pings) is never dropped',
      () async {
        await connected(
          const Scenario(
            name: 'p',
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            pingIntervalMs: 60,
          ),
        );
        await pause(600); // ten ping periods without a single app message

        expect(phone.done.isCompleted, isFalse);
        expect(events, isNot(contains('idle_timeout')));
      },
    );

    test(
      '#9 no pong: dart:io closes with 1001 one interval after the unanswered ping',
      () async {
        await connected(
          const Scenario(
            name: 'p',
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            pingIntervalMs: 100,
          ),
        );
        final sw = Stopwatch()..start();
        final idle = server.events.firstWhere((e) => e == 'idle_timeout');

        phone.sub.pause(); // stops reading, so no pongs are sent
        await idle.timeout(const Duration(seconds: 3));
        expect(sw.elapsedMilliseconds, inInclusiveRange(100, 1000));

        phone.sub.resume();
        await phone.closed();
        expect(
          phone.socket.closeCode,
          1001,
          reason: 'the close frame really reaches the phone',
        );
        expect(
          logs.any((l) => l.contains('no pong') && l.contains('1001')),
          isTrue,
        );
      },
    );

    test('#9 the silent scenario sends no pings either', () async {
      await boot(
        const Scenario(
          name: 's',
          silent: true,
          stopPongs: true,
          pingIntervalMs: 50,
        ),
      );
      final p = await Phone.connect(server);
      await p.wait<Hello>();
      p.send(const HelloAck());
      await pause(400);

      expect(
        p.done.isCompleted,
        isFalse,
        reason: 'the app, not the mock, must detect silence',
      );
    });
  });

  group('#10 SOS attempt budget is per connection (Q10, D2)', () {
    const spent = Scenario(
      name: 'f',
      statusIntervalMs: 0,
      tofIntervalMs: 0,
      sosIntervalMs: 30,
      sosMaxAttempts: 10,
      sosMaxTotalMs: 2000,
      downMs: 100,
      ignoreSosAck: true,
    );

    test(
      '#10 10 attempts on a stable connection: failed haptic, nothing pending, a later reconnect sends no SOS',
      () async {
        await connected(spent);
        final gaveUp = server.events.firstWhere((e) => e == 'sos_gave_up');

        server.runCommand('sos');
        await gaveUp.timeout(const Duration(seconds: 5));

        expect(phone.all_<SosEvent>().map((e) => e.attempt), [
          for (var i = 1; i <= 10; i++) i,
        ]);
        expect(events, contains('sos_budget_spent'));
        expect(logs.any((l) => l.contains('failed haptic')), isTrue);
        expect(server.runCommand('status'), contains('SOS=idle'));

        final n = phone.received.length;
        await pause(100);
        expect(phone.received.length, n, reason: 'nothing more on the wire');

        server.runCommand('drop');
        await phone.closed();
        final second = await reconnect();
        await pause(200);
        expect(second.all_<SosEvent>(), isEmpty, reason: 'nothing pending');
        expect(
          server.runCommand('sos'),
          'SOS started',
          reason: 'a new hold works again',
        );
      },
    );

    const six = Scenario(
      name: 'f6',
      statusIntervalMs: 0,
      tofIntervalMs: 0,
      sosIntervalMs: 30,
      sosMaxAttempts: 6,
      sosMaxTotalMs: 2000,
      downMs: 100,
      ignoreSosAck: true,
    );

    test(
      '#10 a drop after attempt 4: resume at attempt 1 with a new budget on the new connection',
      () async {
        await connected(six);
        server.runCommand('sos');
        await phone.wait<SosEvent>((e) => e.attempt == 4);

        server.runCommand('drop');
        await phone.closed();
        final second = await reconnect();
        await second.wait<SosEvent>((e) => e.attempt == 6);

        expect(
          second.all_<SosEvent>().map((e) => e.attempt).take(6),
          [1, 2, 3, 4, 5, 6],
          reason: 'a full new budget, not the 2 attempts left of the old one',
        );
      },
    );

    test(
      '#10 the new budget spent on the new connection: failed haptic, nothing pending',
      () async {
        await connected(six);
        server.runCommand('sos');
        await phone.wait<SosEvent>((e) => e.attempt == 4);
        server.runCommand('drop');
        await phone.closed();
        final second = await reconnect();
        final gaveUp = server.events.firstWhere((e) => e == 'sos_gave_up');

        await gaveUp.timeout(const Duration(seconds: 5));

        expect(second.all_<SosEvent>().map((e) => e.attempt), [
          1,
          2,
          3,
          4,
          5,
          6,
        ]);
        expect(logs.any((l) => l.contains('failed haptic')), isTrue);
        expect(server.runCommand('status'), contains('SOS=idle'));
      },
    );

    test(
      '#10 the 60 s cap (here 700 ms) spent while disconnected: failed haptic, nothing pending',
      () async {
        await connected(
          const Scenario(
            name: 'c',
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            sosIntervalMs: 30,
            sosMaxAttempts: 10,
            sosMaxTotalMs: 700,
            downMs: 100,
            ignoreSosAck: true,
          ),
        );
        server.runCommand('sos');
        await phone.wait<SosEvent>((e) => e.attempt == 2);
        final gaveUp = server.events.firstWhere((e) => e == 'sos_gave_up');

        server.runCommand('drop');
        await phone.closed();
        expect(
          server.runCommand('status'),
          contains('SOS=pending'),
          reason: 'still pending while the cap runs',
        );

        await gaveUp.timeout(const Duration(seconds: 5));
        expect(events, isNot(contains('sos_budget_spent')));
        expect(server.runCommand('status'), contains('SOS=idle'));

        final second = await reconnect();
        await pause(200);
        expect(second.all_<SosEvent>(), isEmpty);
      },
    );
  });

  group('#11/#12 Critical', () {
    test(
      '#11 STATUS + MODE_STATE(override=2), then AP off after the fixed 300 ms',
      () async {
        expect(const Scenario(name: 'x').criticalDropDelayMs, 300);
        await connected(quiet);
        final sw = Stopwatch()..start();

        server.runCommand('battery 4');
        await phone.closed();

        expect(sw.elapsedMilliseconds, inInclusiveRange(250, 1500));
        final tail = phone.received.map((m) => m.type).toList();
        expect(
          tail.sublist(tail.length - 2),
          [MsgType.status, MsgType.modeState],
          reason:
              'the last messages before AP off (no STREAM_STATE: the stream was already off)',
        );
        expect(phone.all_<ModeState>().last.overrideKind, 2);
        expect(server.runCommand('status'), contains('AP=off'));
        await expectLater(
          Phone.connect(server),
          throwsA(isA<WebSocketException>()),
        );
      },
    );

    test('#11 recovering within the 300 ms keeps the AP on', () async {
      await connected(quiet);
      server.runCommand('battery 4');
      server.runCommand('battery 60');
      await pause(500);

      expect(phone.done.isCompleted, isFalse);
    });

    const window = Scenario(
      name: 'w',
      statusIntervalMs: 0,
      tofIntervalMs: 0,
      criticalDropDelayMs: 20,
      criticalWindowMs: 250,
      criticalWindowSosMaxMs: 700,
      sosIntervalMs: 5000,
    );

    Future<Phone> intoWindow() async {
      await connected(window);
      server.runCommand('battery 4');
      await phone.closed();
      expect(server.runCommand('wake'), contains('SOS window open'));
      return reconnect();
    }

    test(
      '#12 the window closes 30 s (here 250 ms) after the last press or traffic',
      () async {
        final p = await intoWindow();
        final sw = Stopwatch()..start();

        await p.closed();

        expect(sw.elapsedMilliseconds, inInclusiveRange(100, 1500));
        expect(events, contains('critical_window_closed'));
        expect(server.runCommand('status'), contains('AP=off'));
        await expectLater(
          Phone.connect(server),
          throwsA(isA<WebSocketException>()),
        );
      },
    );

    test('#12 phone messages and presses keep the window open', () async {
      final p = await intoWindow();
      for (var i = 0; i < 6; i++) {
        p.send(
          const Haptic(side: 0, pattern: 1, intensity: 100, durationMs: 50),
        );
        await pause(100);
      }
      expect(
        p.done.isCompleted,
        isFalse,
        reason: 'traffic every 100 ms < 250 ms',
      );

      for (var i = 0; i < 4; i++) {
        expect(server.runCommand('b single'), contains('idle timer restarted'));
        await pause(100);
      }
      expect(p.done.isCompleted, isFalse);

      await p.closed();
    });

    test(
      '#12 while an SOS is active the window stays up, at most 60 s (here 700 ms)',
      () async {
        final p = await intoWindow();
        final sw = Stopwatch()..start();
        server.runCommand('sos'); // never acked: the app ignores it here
        await p.wait<SosEvent>();

        await pause(450);
        expect(
          p.done.isCompleted,
          isFalse,
          reason: 'past the 250 ms idle limit',
        );

        await p.closed();
        expect(sw.elapsedMilliseconds, lessThan(1500));
        expect(events, contains('critical_window_closed'));
      },
    );

    test('#12 an acked SOS returns the window to the idle rule', () async {
      final p = await intoWindow();
      server.runCommand('sos');
      await p.wait<SosEvent>();
      p.send(const SosAck(0));
      final sw = Stopwatch()..start();

      await p.closed();
      expect(sw.elapsedMilliseconds, lessThan(500));
    });

    test(
      '#12 wake reopens a closed window; leaving Critical stops the window timer',
      () async {
        final p = await intoWindow();
        await p.closed();

        expect(server.runCommand('wake'), contains('SOS window open'));
        final again = await reconnect();
        server.runCommand('battery 60');
        await again.wait<ModeState>((s) => s.overrideKind == 0, 0);
        await pause(500);

        expect(
          again.done.isCompleted,
          isFalse,
          reason: 'no window outside Critical',
        );
        expect(server.runCommand('status'), isNot(contains('SOS window')));
      },
    );

    test(
      '#12 a hold while the AP is off wakes it and the SOS goes out after the handshake',
      () async {
        await connected(window);
        server.runCommand('battery 4');
        await phone.closed();

        expect(
          server.runCommand('sos'),
          allOf(contains('waiting'), contains('SOS window open')),
        );
        final p = await reconnect();

        expect((await p.wait<SosEvent>()).attempt, 1);
      },
    );

    test(
      '#14 FRAME_DONE and STREAM_CONTROL are ignored in the Critical window',
      () async {
        final p = await intoWindow();
        p.send(const FrameDone(1));
        p.send(const StreamControl(paused: 0, fpsMax: 5, jpegQuality: 10));
        await pause();

        expect(
          logs.any((l) => l.contains('FRAME_DONE ignored (Critical')),
          isTrue,
        );
        expect(
          logs.any((l) => l.contains('STREAM_CONTROL ignored (Critical')),
          isTrue,
        );
        expect(
          p.all_<StreamState>(),
          isEmpty,
          reason:
              'D7: no STREAM_STATE in the Critical window, not even at the handshake',
        );
      },
    );
  });

  group('#15 TOF rate', () {
    test('#15 default: one TOF per side every 100 ms', () async {
      expect(const Scenario(name: 'x').tofIntervalMs, 100);
      expect(Scenario.fromJson({'name': 'x'}).tofIntervalMs, 100);
      await connected(const Scenario(name: 't', statusIntervalMs: 0));
      await pause(1000);

      final left = phone.all_<Tof>().where((t) => t.side == 0).length;
      final right = phone.all_<Tof>().where((t) => t.side == 1).length;
      expect(left, inInclusiveRange(7, 12), reason: '~10 per second');
      expect((left - right).abs(), lessThanOrEqualTo(1));
    });
  });

  group('Home: no obstacle warning', () {
    test('no TOF in Home; TOF again as soon as Saver is selected', () async {
      await connected(
        const Scenario(name: 't', savedMode: 0, statusIntervalMs: 0),
      );
      await pause(400);
      expect(phone.all_<Tof>(), isEmpty);

      server.runCommand('b triple'); // Home -> Saver
      await phone.wait<Tof>(null, 2);
    });
  });

  group('#16 STATUS cadence', () {
    test(
      '#16 a plain % change sends no STATUS; a flag change does at once',
      () async {
        await connected(quiet);
        final n = phone.all_<Status>().length;

        expect(server.runCommand('battery 70'), contains('no flag change'));
        await pause(200);
        expect(phone.all_<Status>().length, n);

        server.runCommand('battery 14');
        final low = await phone.wait<Status>((s) => s.batteryPct == 14);
        expect(low.flags & 0x02, 0x02);

        server.runCommand('battery 12'); // still Low: no flag change
        await pause(200);
        expect(phone.all_<Status>().where((s) => s.batteryPct == 12), isEmpty);
      },
    );

    test('#16 the periodic STATUS picks up the new percentage', () async {
      await connected(
        const Scenario(name: 'p', statusIntervalMs: 80, tofIntervalMs: 0),
      );
      server.runCommand('battery 66');

      await phone.wait<Status>((s) => s.batteryPct == 66);
    });
  });

  group('#19 bad CAPTURE_REQUEST', () {
    test('#19 bad requests are ignored and counted', () async {
      await connected(quiet);
      phone.send(const CaptureRequest(resolution: 1, requestId: 0));
      phone.send(const CaptureRequest(resolution: 3, requestId: 5));
      await pause();

      expect(phone.all_<Frame>(), isEmpty);
      expect(server.runCommand('status'), contains('bad captures=2'));
    });
  });

  group('script steps', () {
    test('"once" steps run only after the first handshake', () async {
      await boot(
        const Scenario(
          name: 'o',
          statusIntervalMs: 0,
          tofIntervalMs: 0,
          script: [
            ScriptStep(20, 'b double', once: true),
            ScriptStep(20, 'b single'),
          ],
        ),
      );
      final first = await handshake();
      await first.wait<ButtonEvent>((b) => b.gesture == 0);
      await first.socket.close();
      await pause();

      final second = await handshake();
      await second.wait<ButtonEvent>();
      await pause(100);

      expect(first.all_<ButtonEvent>().map((b) => b.gesture), [1, 0]);
      expect(second.all_<ButtonEvent>().map((b) => b.gesture), [0]);
      expect(
        () => Scenario.fromJson({
          'name': 'x',
          'script': [
            {'atMs': 1, 'cmd': 'sos', 'once': 'yes'},
          ],
        }),
        throwsA(isA<ScenarioException>()),
      );
    });
  });
  group('D2 SOS without a phone (SRS UC-02 2a)', () {
    const grace = Scenario(
      name: 'g',
      statusIntervalMs: 0,
      tofIntervalMs: 0,
      sosConnectGraceMs: 200,
      sosIntervalMs: 40,
    );

    test(
      'no phone within the grace: failed haptic, no SOS_EVENT, nothing pending',
      () async {
        await boot(grace);
        final noPhone = server.events.firstWhere((e) => e == 'sos_no_phone');

        server.runCommand('sos');
        await noPhone.timeout(const Duration(seconds: 5));
        await pause(50);

        expect(events, contains('sos_gave_up'));
        expect(logs.any((l) => l.contains('failed haptic')), isTrue);
        expect(server.runCommand('status'), contains('SOS=idle'));

        final p = await handshake();
        await pause(200);
        expect(p.all_<SosEvent>(), isEmpty, reason: 'nothing was left pending');
      },
    );

    test(
      'a handshake inside the grace sends SOS_EVENT and cancels the grace timer',
      () async {
        await boot(grace);
        server.runCommand('sos');
        await pause(60);

        final p = await handshake();
        expect((await p.wait<SosEvent>()).attempt, 1);
        await pause(300); // past the grace
        expect(events, isNot(contains('sos_no_phone')));
        expect(server.runCommand('status'), isNot(contains('SOS=idle')));
      },
    );

    test('the default grace is 5 s and it is a scenario parameter', () {
      expect(const Scenario(name: 'x').sosConnectGraceMs, 5000);
      expect(Scenario.fromJson({'name': 'x'}).sosConnectGraceMs, 5000);
      expect(
        Scenario.fromJson({
          'name': 'x',
          'sosConnectGraceMs': 123,
        }).sosConnectGraceMs,
        123,
      );
    });
  });

  group('D4/D5/D6/D7 Critical window', () {
    const crit = Scenario(
      name: 'c',
      statusIntervalMs: 0,
      tofIntervalMs: 50,
      criticalDropDelayMs: 100,
      criticalWindowMs: 600,
      criticalWindowSosMaxMs: 800,
      sosIntervalMs: 5000,
      ignoreSosAck: false,
    );

    test(
      'D4 Critical with an SOS active: the AP stays on until the SOS is ACKed, then off within the delay',
      () async {
        await connected(crit);
        server.runCommand('sos');
        await phone.wait<SosEvent>();

        server.runCommand('battery 4');
        await phone.wait<ModeState>((s) => s.overrideKind == 2);
        await pause(400);
        expect(
          phone.done.isCompleted,
          isFalse,
          reason: 'well past the 100 ms delay',
        );
        expect(events, contains('critical_ap_deferred'));
        expect(server.runCommand('status'), contains('AP=on'));

        final sw = Stopwatch()..start();
        phone.send(const SosAck(0));
        await phone.closed();

        expect(sw.elapsedMilliseconds, lessThan(1000));
        expect(server.runCommand('status'), contains('AP=off'));
      },
    );

    test(
      'D4 Critical with an SOS active and no ACK: the AP goes off after the 60 s cap (here 400 ms)',
      () async {
        await connected(
          const Scenario(
            name: 'c',
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            criticalDropDelayMs: 50,
            sosMaxTotalMs: 400,
            sosIntervalMs: 5000,
            ignoreSosAck: true,
          ),
        );
        server.runCommand('sos');
        await phone.wait<SosEvent>();
        final sw = Stopwatch()..start();

        server.runCommand('battery 4');
        await phone.closed();

        expect(sw.elapsedMilliseconds, inInclusiveRange(300, 1500));
        expect(events, containsAll(['critical_ap_deferred', 'sos_gave_up']));
      },
    );

    Future<Phone> intoWindow() async {
      await connected(crit);
      server.runCommand('battery 4');
      await phone.closed();
      expect(server.runCommand('wake'), contains('SOS window open'));
      return reconnect();
    }

    test(
      'D5 one clock: the idle timer is paused while an SOS is active',
      () async {
        final p = await intoWindow();
        server.runCommand('sos');
        await p.wait<SosEvent>();
        final sw = Stopwatch()..start();

        await pause(
          750,
        ); // past the 600 ms idle limit, before the 800 ms hold limit
        expect(p.done.isCompleted, isFalse);

        await p.closed();
        expect(sw.elapsedMilliseconds, lessThan(1300));
      },
    );

    test(
      'D5 after a late ACK the window never outlives hold + limit (idle rule would be later)',
      () async {
        final p = await intoWindow();
        final sw = Stopwatch()..start();
        server.runCommand('sos');
        await p.wait<SosEvent>();
        await pause(500);
        p.send(
          const SosAck(0),
        ); // idle rule alone would keep it open until ~500 + 600 ms

        await p.closed();
        expect(
          sw.elapsedMilliseconds,
          inInclusiveRange(650, 1050),
          reason: 'closes at the 800 ms limit',
        );
      },
    );

    test(
      'D6 Critical exit at >= 8 % turns the AP on at once, also with an SOS active',
      () async {
        await connected(crit);
        server.runCommand('battery 4');
        await phone.closed();
        server.runCommand(
          'sos',
        ); // hold while the AP is off: wakes it, SOS active
        expect(
          server.runCommand('status'),
          allOf(contains('AP=on'), contains('SOS window')),
        );

        server.runCommand('battery 60');
        expect(
          server.runCommand('status'),
          allOf(contains('AP=on'), isNot(contains('SOS window'))),
        );

        final p = await reconnect();
        expect((await p.wait<ModeState>()).overrideKind, 0);
      },
    );

    test(
      'D7 the Critical window carries only STATUS, MODE_STATE, TOF and SOS_EVENT',
      () async {
        final p = await intoWindow();
        server.runCommand('b single'); // a press in Critical: no BUTTON_EVENT
        server.runCommand('sos');
        await p.wait<SosEvent>();
        await pause(300);

        final types = p.received.map((m) => m.type).toSet();
        expect(
          types.difference({
            MsgType.hello,
            MsgType.modeState,
            MsgType.status,
            MsgType.tof,
            MsgType.sosEvent,
          }),
          isEmpty,
          reason: 'no STREAM_STATE, BUTTON_EVENT or FRAME',
        );
        expect(types, containsAll([MsgType.tof, MsgType.sosEvent]));
      },
    );

    test(
      'D7 entering Critical from Full sends STATUS + MODE_STATE but no STREAM_STATE and no more frames',
      () async {
        await connected(
          const Scenario(
            name: 'f',
            statusIntervalMs: 0,
            tofIntervalMs: 0,
            savedMode: 2,
            criticalApOff: false,
          ),
        );
        await phone.wait<Frame>();
        final streamStates = phone.all_<StreamState>().length;

        server.runCommand('battery 4');
        await phone.wait<ModeState>((s) => s.overrideKind == 2);
        await pause(150);
        final frames = phone.all_<Frame>().length;
        await pause(250);

        expect(phone.all_<StreamState>().length, streamStates);
        expect(
          phone.all_<Frame>().length,
          frames,
          reason: 'the stream stopped',
        );
      },
    );
  });
}
