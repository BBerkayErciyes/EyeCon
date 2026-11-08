import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mock_esp32/codec.dart';
import 'package:mock_esp32/scenario.dart';
import 'package:mock_esp32/server.dart';
import 'package:test/test.dart';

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

  List<Frame> get burst =>
      received.whereType<Frame>().where((f) => f.reason == 0).toList();

  Future<void> until(bool Function() test, [String what = 'condition']) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!test()) {
      if (DateTime.now().isAfter(deadline)) fail('timeout waiting for $what');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  void send(Message m) => socket.add(encode(m));
}

Future<void> pause([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// Saver burst (spec §5): reason 0, flags bit0 first frame / bit1 left / bit2 right, <= 1 frame
/// in flight, next frame paced by FRAME_DONE or the 1 s ack timeout, ends after burstFrames or
/// burstDurationMs. Not modelled: the per-side ToF trigger, re-arm and the 3 s cooldown.
void main() {
  late MockServer server;
  late List<String> events;
  late Phone phone;

  Future<void> connected(Scenario s) async {
    events = [];
    server = MockServer(scenario: s, port: 0, log: (_) {});
    server.events.listen(events.add);
    await server.start();
    phone = await Phone.connect(server);
    await phone.until(() => phone.received.any((m) => m is Hello), 'HELLO');
    phone.send(const HelloAck());
    await phone.until(
      () => phone.received.any((m) => m is StreamState),
      'handshake',
    );
  }

  tearDown(() async {
    for (final p in Phone.all) {
      await p.socket.close();
    }
    Phone.all.clear();
    await server.stop();
  });

  const fast = Scenario(
    name: 'b',
    statusIntervalMs: 0,
    tofIntervalMs: 0,
    burstFrames: 4,
    burstIntervalMs: 20,
    burstDurationMs: 2000,
    burstAckTimeoutMs: 150,
  );

  test(
    'the whole burst: one frame in flight, FRAME_DONE releases the next',
    () async {
      await connected(fast);

      expect(server.runCommand('burst both'), 'burst started');
      for (var i = 1; i <= 4; i++) {
        await phone.until(() => phone.burst.length >= i, 'frame $i');
        await pause(60);
        expect(
          phone.burst.length,
          i,
          reason: 'no new frame before FRAME_DONE $i',
        );
        phone.send(FrameDone(phone.burst.last.seq));
      }
      await phone.until(() => events.contains('burst_end:4'), 'burst end');

      final frames = phone.burst;
      expect(frames, hasLength(4));
      expect(frames.every((f) => f.reason == 0 && f.requestId == 0), isTrue);
      expect(frames.first.flags, 1 | 2 | 4, reason: 'first frame, both sides');
      expect(frames.skip(1).every((f) => f.flags == 6), isTrue);
      expect(frames.map((f) => f.seq).toSet(), hasLength(4));
    },
  );

  test('flags carry the triggering side', () async {
    await connected(fast);

    server.runCommand('burst left');
    await phone.until(() => phone.burst.isNotEmpty, 'frame');

    expect(phone.burst.first.flags, 1 | 2);
  });

  test('the burst ends at burstDurationMs even with frames left', () async {
    await connected(
      const Scenario(
        name: 'd',
        statusIntervalMs: 0,
        tofIntervalMs: 0,
        burstFrames: 50,
        burstIntervalMs: 50,
        burstDurationMs: 300,
        burstAckTimeoutMs: 100,
      ),
    );

    server.runCommand('burst');
    // Never acknowledge: the 100 ms timeout paces the burst.
    await phone.until(
      () => events.any((e) => e.startsWith('burst_end:')),
      'end',
    );

    final n = int.parse(
      events.firstWhere((e) => e.startsWith('burst_end:')).split(':')[1],
    );
    expect(n, inInclusiveRange(2, 4), reason: '300 ms / 100 ms timeout');
    expect(phone.burst, hasLength(n));
  });

  test(
    'no FRAME_DONE (timeout): the next frame follows after the ack timeout',
    () async {
      await connected(fast);

      server.runCommand('burst both');
      await phone.until(() => phone.burst.length >= 3, '3 frames without acks');

      expect(
        events.where((e) => e.startsWith('burst_ack_timeout:')),
        isNotEmpty,
      );
    },
  );

  test(
    'dropFrameDone: acks are ignored, the timeout paces the burst',
    () async {
      await connected(
        const Scenario(
          name: 'n',
          statusIntervalMs: 0,
          tofIntervalMs: 0,
          burstFrames: 5,
          burstIntervalMs: 20,
          burstDurationMs: 1000,
          burstAckTimeoutMs: 250,
          dropFrameDone: true,
        ),
      );

      server.runCommand('burst');
      await phone.until(() => phone.burst.isNotEmpty, 'first frame');
      phone.send(FrameDone(phone.burst.first.seq));
      await pause(100);

      expect(
        events,
        contains('burst_frame_done_dropped:${phone.burst.first.seq}'),
      );
      expect(
        phone.burst,
        hasLength(1),
        reason: 'the dropped ack does not release',
      );
      await phone.until(
        () => phone.burst.length == 2,
        'frame after the timeout',
      );
    },
  );

  test(
    'FRAME_DONE delay: the next frame waits frameDoneDelayMs after the ack',
    () async {
      await connected(
        const Scenario(
          name: 'f',
          statusIntervalMs: 0,
          tofIntervalMs: 0,
          burstFrames: 2,
          burstIntervalMs: 0,
          burstDurationMs: 2000,
          frameDoneDelayMs: 300,
          burstAckTimeoutMs: 1000,
        ),
      );

      server.runCommand('burst');
      await phone.until(() => phone.burst.isNotEmpty, 'frame 1');
      phone.send(FrameDone(phone.burst.first.seq));
      await pause(150);
      expect(phone.burst, hasLength(1));
      await phone.until(() => phone.burst.length == 2, 'frame 2');
    },
  );

  test(
    'a connection drop mid-burst ends it; the next connection starts clean',
    () async {
      await connected(fast);

      server.runCommand('burst');
      await phone.until(() => phone.burst.isNotEmpty, 'frame');
      server.runCommand('drop');
      await phone.done.future;

      expect(events.any((e) => e.startsWith('burst_aborted:')), isTrue);

      final second = await Phone.connect(server);
      await second.until(() => second.received.any((m) => m is Hello), 'HELLO');
      second.send(const HelloAck());
      await second.until(
        () => second.received.any((m) => m is StreamState),
        'handshake',
      );
      await pause(300);
      expect(
        second.burst,
        isEmpty,
        reason: 'no burst resumes after a reconnect',
      );
      expect(server.runCommand('burst'), 'burst started');
    },
  );

  test(
    'a mode change to Full mid-burst aborts it; no more reason-0 frames',
    () async {
      await connected(fast);

      server.runCommand('burst');
      await phone.until(() => phone.burst.isNotEmpty, 'frame');
      phone.send(const ModeSet(2));
      await phone.until(
        () => events.any((e) => e.startsWith('burst_aborted:')),
        'abort',
      );
      final n = phone.burst.length;
      await pause(300);

      expect(phone.burst, hasLength(n));
      expect(
        phone.received.whereType<Frame>().any((f) => f.reason == 1),
        isTrue,
      );
      // A late FRAME_DONE for the burst frame is ignored (Full).
      phone.send(FrameDone(phone.burst.first.seq));
      await pause(50);
      expect(phone.burst, hasLength(n));
    },
  );

  test(
    'refused outside Saver, in Critical, while active; bad argument',
    () async {
      await connected(fast);

      expect(server.runCommand('burst up'), contains('usage'));
      server.runCommand('burst');
      expect(server.runCommand('burst'), 'burst already active');
      phone.send(const ModeSet(0));
      await phone.until(
        () => events.any((e) => e.startsWith('burst_aborted:')),
        'abort',
      );
      expect(server.runCommand('burst'), contains('not Saver'));
    },
  );

  test('shipped scenarios load and the README lists them', () {
    final ok = loadScenario('saver_burst', Directory('scenarios'));
    final bad = loadScenario('saver_burst_no_ack', Directory('scenarios'));

    expect(ok.dropFrameDone, isFalse);
    expect(ok.script.single.command, 'burst both');
    expect(bad.dropFrameDone, isTrue);
    expect(ok.burstFrames, 5);
    expect(
      File('README.md').readAsStringSync(),
      allOf(contains('`saver_burst`'), contains('`saver_burst_no_ack`')),
    );
  });
}
