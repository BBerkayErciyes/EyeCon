import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mock_esp32/codec.dart';
import 'package:mock_esp32/sample_jpeg.dart';
import 'package:mock_esp32/scenario.dart';
import 'package:mock_esp32/server.dart';
import 'package:test/test.dart';

/// A plain dart:io client playing the phone.
class Phone {
  static final List<Phone> all = [];

  final WebSocket socket;
  final List<Message> received = [];
  final Completer<void> done = Completer<void>();

  Phone._(this.socket) {
    all.add(this);
    socket.listen(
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
}

Future<void> pause([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late MockServer server;
  late List<String> logs;
  late Phone phone;

  /// Starts the server and completes the handshake.
  Future<void> connected(Scenario scenario) async {
    logs = [];
    server = MockServer(scenario: scenario, port: 0, log: logs.add);
    await server.start();
    phone = await Phone.connect(server);
    await phone.wait<Hello>();
    phone.send(const HelloAck());
    await phone.wait<StreamState>();
  }

  tearDown(() async {
    for (final p in Phone.all) {
      await p.socket.close();
    }
    Phone.all.clear();
    await server.stop();
  });

  // criticalApOff false: Critical keeps this one socket open so the window's message filter can be tested.
  const base = Scenario(name: 't', statusIntervalMs: 0, criticalApOff: false);

  group('handshake now ends with MODE_STATE, STATUS, STREAM_STATE', () {
    test(
      'first session is cause=boot in the scenario mode; stream inactive in Saver',
      () async {
        await connected(base);

        final mode = phone.all_<ModeState>().single;
        expect(
          [mode.userMode, mode.overrideKind, mode.effectiveMode, mode.cause],
          [1, 0, 1, 0],
        );
        expect(phone.all_<StreamState>().single.active, 0);
        expect(phone.all_<Frame>(), isEmpty);
      },
    );

    test('second session is cause=sync and keeps the mode', () async {
      await connected(base);
      phone.send(const ModeSet(0));
      await phone.wait<ModeState>((m) => m.cause == 1);
      await phone.socket.close();
      await pause();

      final again = await Phone.connect(server);
      await again.wait<Hello>();
      again.send(const HelloAck());
      final mode = await again.wait<ModeState>();

      expect(mode.cause, 4);
      expect(mode.userMode, 0);
    });
  });

  group('MODE_SET -> MODE_STATE', () {
    test('valid modes are applied and answered with cause=phone', () async {
      await connected(base);

      for (final m in [0, 2, 1]) {
        phone.send(ModeSet(m));
        final reply = await phone.wait<ModeState>(
          (s) => s.cause == 1 && s.userMode == m,
        );
        expect(reply.effectiveMode, m);
      }
    });

    test(
      'invalid mode (#1): mode unchanged, current MODE_STATE with cause=sync',
      () async {
        await connected(base);

        phone.send(const ModeSet(3));
        final reply = await phone.wait<ModeState>((s) => s.cause == 4);

        expect(
          [reply.userMode, reply.effectiveMode, reply.overrideKind],
          [1, 1, 0],
        );
        expect(server.state.userMode, 1);
        expect(logs.any((l) => l.contains('invalid mode 3')), isTrue);
      },
    );

    test('MODE_SET is ignored in the Critical SOS window', () async {
      await connected(base);

      server.runCommand('battery 4');
      final critical = await phone.wait<ModeState>((s) => s.overrideKind == 2);
      expect(critical.cause, 3);

      phone.send(const ModeSet(2));
      await pause();

      expect(phone.all_<ModeState>().where((s) => s.cause == 1), isEmpty);
      expect(logs.any((l) => l.contains('MODE_SET ignored (Critical')), isTrue);
    });
  });

  group('STREAM_CONTROL and frame streaming', () {
    const full = Scenario(
      name: 'full',
      statusIntervalMs: 0,
      savedMode: 2,
      streamFpsMax: 15,
    );

    test(
      'Full mode streams FRAMEs (reason 1, valid JPEG, rising seq) at about fpsMax',
      () async {
        await connected(full);
        expect(phone.all_<StreamState>().first.active, 1);

        await pause(600);
        final frames = phone.all_<Frame>();

        expect(
          frames.length,
          inInclusiveRange(4, 12),
          reason: '15 fps for ~0.6 s',
        );
        expect(frames.every((f) => f.reason == 1 && f.requestId == 0), isTrue);
        expect(frames.first.jpeg, sampleJpeg);
        expect(frames.first.jpeg.sublist(0, 2), [0xff, 0xd8]);
        expect(frames.first.jpeg.sublist(frames.first.jpeg.length - 2), [
          0xff,
          0xd9,
        ]);
        expect([frames.first.width, frames.first.height], [640, 480]);
        expect(
          [for (var i = 0; i < frames.length; i++) frames[i].seq],
          [for (var i = 1; i <= frames.length; i++) i],
        );
      },
    );

    test(
      'paused=1 stops frames and answers STREAM_STATE; paused=0 resumes',
      () async {
        await connected(full);
        await phone.wait<Frame>();

        phone.send(const StreamControl(paused: 1, fpsMax: 15, jpegQuality: 12));
        final off = await phone.wait<StreamState>((s) => s.active == 0);
        expect([off.fpsMax, off.jpegQuality], [15, 12]);

        await pause(100);
        final frozen = phone.all_<Frame>().length;
        await pause(300);
        expect(
          phone.all_<Frame>().length,
          frozen,
          reason: 'no frames while paused',
        );

        phone.send(const StreamControl(paused: 0, fpsMax: 15, jpegQuality: 12));
        await phone.wait<StreamState>((s) => s.active == 1, 1);
        await pause(300);
        expect(phone.all_<Frame>().length, greaterThan(frozen));
      },
    );

    test('out-of-range fps/quality are clamped and echoed', () async {
      await connected(full);

      phone.send(const StreamControl(paused: 0, fpsMax: 99, jpegQuality: 99));
      final s = await phone.wait<StreamState>((s) => s.jpegQuality == 63);

      expect(s.fpsMax, 15);
    });

    test(
      'STREAM_CONTROL outside Full answers inactive and sends no frames',
      () async {
        await connected(base);

        phone.send(const StreamControl(paused: 0, fpsMax: 10, jpegQuality: 12));
        final s = await phone.wait<StreamState>((s) => s.fpsMax == 10, 0);

        expect(s.active, 0);
        await pause(300);
        expect(phone.all_<Frame>(), isEmpty);
      },
    );

    test(
      'entering Full by MODE_SET starts streaming, leaving stops it',
      () async {
        await connected(base.copyWith(savedMode: 1));

        phone.send(const ModeSet(2));
        await phone.wait<StreamState>((s) => s.active == 1);
        await phone.wait<Frame>();

        phone.send(const ModeSet(0));
        await phone.wait<StreamState>((s) => s.active == 0, 1);
        await pause(100);
        final n = phone.all_<Frame>().length;
        await pause(300);
        expect(phone.all_<Frame>().length, n);
      },
    );

    test('disconnect stops the frame timer', () async {
      await connected(full);
      await phone.wait<Frame>();
      await phone.socket.close();
      await pause(200);

      final lines = logs.length;
      await pause(300);

      expect(
        logs.length,
        lines,
        reason: 'nothing is sent after the client left',
      );
    });
  });

  group('CAPTURE_REQUEST -> FRAME -> FRAME_DONE', () {
    test(
      'frame echoes requestId with reason=2; FRAME_DONE acknowledges it',
      () async {
        await connected(base);
        final acked = server.events.firstWhere(
          (e) => e.startsWith('frame_done:'),
        );

        phone.send(const CaptureRequest(resolution: 1, requestId: 0x0102));
        final f = await phone.wait<Frame>();

        expect([f.reason, f.requestId], [2, 0x0102]);

        phone.send(FrameDone(f.seq));
        expect(
          await acked.timeout(const Duration(seconds: 5)),
          'frame_done:${f.seq}',
        );
      },
    );

    test('requestId 0 or unknown resolution is ignored (no frame)', () async {
      await connected(base);

      phone.send(const CaptureRequest(resolution: 1, requestId: 0));
      phone.send(const CaptureRequest(resolution: 9, requestId: 4));
      await pause();

      expect(phone.all_<Frame>(), isEmpty);
    });

    test(
      'in Full the stream is not paused by a capture and FRAME_DONE is ignored',
      () async {
        await connected(
          const Scenario(name: 'f', statusIntervalMs: 0, savedMode: 2),
        );

        phone.send(const CaptureRequest(resolution: 0, requestId: 9));
        final f = await phone.wait<Frame>((f) => f.requestId == 9);
        phone.send(FrameDone(f.seq));
        await pause();

        expect(
          logs.any((l) => l.contains('FRAME_DONE ignored in Full')),
          isTrue,
        );
      },
    );

    test('capture is ignored in the Critical SOS window', () async {
      await connected(base);
      server.runCommand('battery 3');
      await phone.wait<ModeState>((s) => s.overrideKind == 2);

      phone.send(const CaptureRequest(resolution: 1, requestId: 1));
      await pause();

      expect(phone.all_<Frame>(), isEmpty);
    });
  });

  group('BUTTON_EVENT', () {
    test('b single right emits button=1 gesture=0', () async {
      await connected(base);

      expect(server.runCommand('b single right'), contains('sent'));
      final b = await phone.wait<ButtonEvent>();

      expect([b.button, b.gesture], [1, 0]);
    });

    test('b short is a single press; b double is gesture 1', () async {
      await connected(base);

      server.runCommand('b short');
      server.runCommand('b double');
      await phone.wait<ButtonEvent>((b) => b.gesture == 1);

      expect(phone.all_<ButtonEvent>().map((b) => b.gesture), [0, 1]);
    });

    test(
      'triple is reported and cycles the mode (Saver -> Full) with cause=button',
      () async {
        await connected(base);

        server.runCommand('b triple');
        await phone.wait<ButtonEvent>();
        final mode = await phone.wait<ModeState>((s) => s.cause == 2);

        expect(mode.userMode, 2);
        await phone.wait<StreamState>((s) => s.active == 1);
      },
    );

    test(
      'b long explains that a hold is SOS; bad usage and no client are reported',
      () async {
        await connected(base);

        expect(server.runCommand('b long'), contains('sos'));
        expect(server.runCommand('b nope'), startsWith('usage'));
        expect(server.runCommand('b'), startsWith('usage'));
        expect(phone.all_<ButtonEvent>(), isEmpty);
      },
    );

    test('without a client the command says so', () async {
      server = MockServer(scenario: base, port: 0, log: (_) {});
      await server.start();

      expect(server.runCommand('b single'), contains('no client'));
      expect(
        server.runCommand('sos'),
        contains('waiting'),
        reason: 'waits up to 5 s for a handshake (decision D2)',
      );
    });

    test('Critical: presses are not reported as gestures', () async {
      await connected(base);
      server.runCommand('battery 2');
      await phone.wait<ModeState>((s) => s.overrideKind == 2);

      expect(server.runCommand('b single'), contains('Critical'));
      await pause();
      expect(phone.all_<ButtonEvent>(), isEmpty);
    });
  });

  group('SOS', () {
    const fast = Scenario(
      name: 'sos',
      statusIntervalMs: 0,
      sosIntervalMs: 40,
      sosMaxAttempts: 4,
      criticalApOff: false,
    );

    test(
      'sos emits SOS_EVENT attempt 1 and retransmits until SOS_ACK, then stops',
      () async {
        await connected(fast);
        final acked = server.events.firstWhere(
          (e) => e.startsWith('sos_acked'),
        );

        server.runCommand('sos');
        await phone.wait<SosEvent>((s) => s.attempt == 2);
        expect(phone.all_<SosEvent>().first.attempt, 1);

        phone.send(const SosAck(0));
        expect(await acked.timeout(const Duration(seconds: 5)), 'sos_acked:0');

        await pause(100);
        final n = phone.all_<SosEvent>().length;
        await pause(250);
        expect(
          phone.all_<SosEvent>().length,
          n,
          reason: 'retransmission stopped',
        );
        expect(server.runCommand('status'), contains('SOS=idle'));
      },
    );

    test(
      'without SOS_ACK the budget is spent: failed haptic, nothing pending (Q10, D2)',
      () async {
        await connected(fast);
        final gaveUp = server.events.firstWhere((e) => e == 'sos_gave_up');

        server.runCommand('sos');
        await gaveUp.timeout(const Duration(seconds: 5));

        expect(phone.all_<SosEvent>().map((s) => s.attempt), [1, 2, 3, 4]);
        expect(server.runCommand('status'), contains('SOS=idle'));
      },
    );

    test('a second sos while active is refused', () async {
      await connected(fast);
      server.runCommand('sos');

      expect(server.runCommand('sos'), contains('already'));
    });

    test('sos_no_ack scenario never accepts the ack', () async {
      final s = loadScenario('sos_no_ack', Directory('scenarios'));
      await connected(
        Scenario(
          name: s.name,
          statusIntervalMs: 0,
          ignoreSosAck: s.ignoreSosAck,
          sosIntervalMs: 40,
          sosMaxAttempts: 3,
          script: const [ScriptStep(20, 'sos')],
        ),
      );
      final ignored = server.events.firstWhere((e) => e == 'sos_ack_ignored');

      await phone.wait<SosEvent>((e) => e.attempt == 1);
      phone.send(const SosAck(0));
      await ignored.timeout(const Duration(seconds: 5));
      await phone.wait<SosEvent>((e) => e.attempt == 3);

      expect(
        logs.any((l) => l.contains('SOS_ACK ignored by scenario sos_no_ack')),
        isTrue,
      );
      expect(server.events, isNotNull);
    });

    test('SOS works inside the Critical window', () async {
      await connected(fast);
      server.runCommand('battery 1');
      await phone.wait<ModeState>((s) => s.overrideKind == 2);

      server.runCommand('sos');
      await phone.wait<SosEvent>();
    });
  });

  group('battery', () {
    test(
      '14 -> Low (flag 0x02); override=1 (cause 3) only when the user mode is Full (D1)',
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
        final st = await phone.wait<Status>((s) => s.batteryPct == 14);
        final mode = await phone.wait<ModeState>((s) => s.overrideKind == 1);

        expect(st.flags & 0x02, 0x02);
        expect(st.flags & 0x04, 0);
        expect(mode.cause, 3);
      },
    );

    test(
      '14 in Saver -> flag 0x02 but override stays 0 and no MODE_STATE (D1)',
      () async {
        await connected(base);
        final modes = phone.all_<ModeState>().length;

        server.runCommand('battery 14');
        final st = await phone.wait<Status>((s) => s.batteryPct == 14);
        await pause(100);

        expect(st.flags & 0x02, 0x02);
        expect(phone.all_<ModeState>().length, modes);
        expect(server.state.overrideKind, 0);
      },
    );

    test(
      '4 -> Critical (flag 0x04, camera not ready, effective Home)',
      () async {
        await connected(base);

        server.runCommand('battery 4');
        final st = await phone.wait<Status>((s) => s.batteryPct == 4);
        final mode = await phone.wait<ModeState>((s) => s.overrideKind == 2);

        expect(st.flags & 0x04, 0x04);
        expect(st.flags & 0x08, 0, reason: 'cameraReady cleared');
        expect(mode.effectiveMode, 0);
      },
    );

    test('hysteresis: Critical exits at 8 (to Low), Low exits at 18', () async {
      await connected(base);
      final levels = <int>[];
      final overrides = <int>[];

      for (final pct in [4, 7, 8, 17, 18, 14, 17]) {
        server.runCommand('battery $pct');
        levels.add(server.state.batteryLevel);
        overrides.add(server.state.overrideKind);
      }

      expect(levels, [
        2,
        2,
        1,
        1,
        0,
        1,
        1,
      ], reason: 'battery level (STATUS flags) with hysteresis');
      expect(overrides, [
        2,
        2,
        0,
        0,
        0,
        0,
        0,
      ], reason: 'D1: Low in Saver is not an override');
    });

    test(
      'Low caps Full to Saver and stops the stream; recovery restores it',
      () async {
        await connected(
          const Scenario(name: 'f', statusIntervalMs: 0, savedMode: 2),
        );
        await phone.wait<Frame>();

        server.runCommand('battery 10');
        final capped = await phone.wait<ModeState>((s) => s.overrideKind == 1);
        expect([capped.userMode, capped.effectiveMode], [2, 1]);
        await phone.wait<StreamState>((s) => s.active == 0);

        server.runCommand('battery 60');
        await phone.wait<StreamState>((s) => s.active == 1, 1);
      },
    );

    test(
      'periodic STATUS keeps flowing and reflects the new battery',
      () async {
        await connected(const Scenario(name: 'p', statusIntervalMs: 60));
        server.runCommand('battery 33');
        await phone.wait<Status>((s) => s.batteryPct == 33);
        final n = phone.all_<Status>().length;

        await phone.wait<Status>((s) => s.batteryPct == 33, 2);
        expect(phone.all_<Status>().length, greaterThan(n - 1));
      },
    );

    test(
      'invalid arguments are rejected; state persists across reconnect',
      () async {
        await connected(base);

        expect(server.runCommand('battery abc'), startsWith('usage'));
        expect(server.runCommand('battery 101'), startsWith('usage'));
        server.runCommand('battery 12');
        await phone.socket.close();
        await pause();

        final again = await Phone.connect(server);
        await again.wait<Hello>();
        again.send(const HelloAck());
        final st = await again.wait<Status>();

        expect(st.batteryPct, 12);
      },
    );
  });

  group('scenario scripts and files', () {
    test('script steps run after the handshake (button at +30 ms)', () async {
      await connected(
        const Scenario(
          name: 's',
          statusIntervalMs: 0,
          script: [ScriptStep(30, 'b double')],
        ),
      );

      final b = await phone.wait<ButtonEvent>();

      expect(b.gesture, 1);
      expect(
        logs.any((l) => l.contains('CMD  b double -> sent BUTTON_EVENT')),
        isTrue,
      );
    });

    test(
      'mode_flow, streaming and sos_no_ack files load with their settings',
      () {
        final dir = Directory('scenarios');
        final flow = loadScenario('mode_flow', dir);
        final streaming = loadScenario('streaming', dir);
        final sos = loadScenario('sos_no_ack', dir);

        expect(
          [flow.savedMode, flow.bootMode, flow.criticalApOff],
          [0, 0, false],
        );
        expect(flow.script.map((s) => s.command), contains('battery 4'));
        expect(streaming.bootMode, 2);
        expect(sos.ignoreSosAck, isTrue);
        expect(sos.script.single.command, 'sos');
        expect(
          availableScenarios(dir),
          containsAll([
            'happy_path',
            'slow_handshake',
            'mode_flow',
            'streaming',
            'sos_no_ack',
          ]),
        );
      },
    );

    test('bad script/field values are rejected', () {
      expect(
        () => Scenario.fromJson({
          'name': 'x',
          'script': [
            {'atMs': 1},
          ],
        }),
        throwsA(isA<ScenarioException>()),
      );
      expect(
        () => Scenario.fromJson({'name': 'x', 'savedMode': 3}),
        throwsA(isA<ScenarioException>()),
      );
      expect(
        () => Scenario.fromJson({'name': 'x', 'ignoreSosAck': 'yes'}),
        throwsA(isA<ScenarioException>()),
      );
    });

    test('unknown commands and help are answered', () async {
      server = MockServer(scenario: base, port: 0, log: (_) {});
      await server.start();

      expect(server.runCommand('frobnicate'), contains('unknown command'));
      expect(server.runCommand('help'), contains('battery <0-100>'));
      expect(server.runCommand('status'), contains('client=none'));
      expect(server.runCommand('   '), '');
    });
  });
}
