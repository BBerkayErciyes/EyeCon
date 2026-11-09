import 'dart:async';
import 'dart:io';

import 'package:mock_esp32/codec.dart';
import 'package:mock_esp32/scenario.dart';
import 'package:mock_esp32/server.dart';
import 'package:test/test.dart';

import 'phone_support.dart';

/// Half-open socket ("real Wi-Fi loss"): the connection stays open, but the glasses read
/// nothing, send nothing, answer no pings and send no close frame.
void main() {
  late SimRig rig;

  Future<RawPhone> begin([Map<String, Object?> extra = const {}]) async {
    rig = await SimRig.start(
      Scenario.fromJson({
        'name': 'h',
        'statusIntervalMs': 0,
        'tofIntervalMs': 20,
        'pingIntervalMs': 0,
        ...extra,
      }),
    );
    return rig.handshake();
  }

  tearDown(() => rig.stop());

  test(
    'silent: no messages, no close, the same socket works again after resume',
    () async {
      final phone = await begin();

      await phone.until(
        () => phone.received.whereType<Tof>().length >= 3,
        'TOF flowing',
      );
      rig.server.goSilent();
      await pause(80); // messages already on the wire
      final frozen = phone.received.length;

      await pause(400);

      expect(
        phone.received.length,
        frozen,
        reason: 'nothing arrives while silent',
      );
      expect(phone.done.isCompleted, isFalse, reason: 'the socket stays open');
      expect(phone.socket.closeCode, isNull, reason: 'no close frame');
      expect(rig.server.isHalfOpen, isTrue);
      expect(rig.server.mutedMessages, greaterThan(10));

      rig.server.resume();
      await phone.until(
        () => phone.received.length > frozen + 3,
        'traffic again',
      );

      expect(phone.done.isCompleted, isFalse);
      expect(rig.server.acceptedConnections, 1);
      expect(
        rig.events,
        containsAllInOrder(['half_open_start', 'half_open_end']),
      );
    },
  );

  test('pings from the phone get no pong while silent, and do before', () async {
    final phone = await begin();

    phone.socket.pingInterval = const Duration(milliseconds: 100);
    await pause(500);
    expect(
      phone.done.isCompleted,
      isFalse,
      reason: 'answered with pongs: alive',
    );

    rig.server.goSilent();

    // dart:io closes its side (1001) when a ping gets no pong within one more interval.
    await phone.done.future.timeout(const Duration(seconds: 2));
    expect(phone.socket.closeCode, 1001);
    expect(
      rig.events,
      isNot(contains('disconnected')),
      reason:
          'the silent side saw nothing: the close was the phone\'s own ping timeout',
    );
  });

  test(
    'connection attempts hang while silent and are served after resume',
    () async {
      await begin();
      rig.server.goSilent();

      var connected = false;
      final attempt =
          WebSocket.connect('ws://127.0.0.1:${rig.server.boundPort}/ws').then((
            s,
          ) {
            connected = true;
            return s;
          });

      await pause(400);

      expect(connected, isFalse, reason: 'neither accepted nor refused');
      expect(rig.events, contains('half_open_held'));
      expect(rig.events, isNot(contains('refused')));

      rig.server.resume();
      final socket = await attempt.timeout(const Duration(seconds: 3));

      for (var i = 0; i < 100 && rig.server.acceptedConnections < 2; i++) {
        await pause(10);
      }
      expect(rig.server.acceptedConnections, 2);
      await socket.close();
    },
  );

  test('a held attempt whose client gave up is discarded on resume', () async {
    await begin();
    rig.server.goSilent();

    final client = HttpClient();
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:${rig.server.boundPort}/ws'),
    );
    request.headers
      ..set('Connection', 'Upgrade')
      ..set('Upgrade', 'websocket')
      ..set('Sec-WebSocket-Version', '13')
      ..set('Sec-WebSocket-Key', 'dGhlIHNhbXBsZSBub25jZQ==');
    unawaited(request.close().then<void>((_) {}, onError: (Object _) {}));
    await pause(200);
    client.close(force: true);
    await pause(100);

    rig.server.resume();
    await pause(200);

    expect(rig.server.isHalfOpen, isFalse);

    // A dead attempt may or may not be upgraded; either way the next live one wins.
    final live = await rig.handshake();
    await live.until(
      () => live.received.whereType<Tof>().length >= 3,
      'TOF on the live session',
    );
    await pause(150);

    expect(
      live.done.isCompleted,
      isFalse,
      reason: 'the live session was not replaced',
    );
  });

  test(
    'goSilent(duration) resumes by itself; the console commands do the same',
    () async {
      final phone = await begin();

      rig.server.goSilent(duration: const Duration(milliseconds: 250));
      expect(rig.server.isHalfOpen, isTrue);

      await rig.server.events.firstWhere((e) => e == 'half_open_end');
      expect(rig.server.isHalfOpen, isFalse);

      final before = phone.received.length;
      await phone.until(() => phone.received.length > before + 2, 'traffic');

      expect(rig.server.runCommand('silent 5000'), 'silent for 5000 ms');
      expect(rig.server.isHalfOpen, isTrue);
      expect(rig.server.runCommand('resume'), 'resumed');
      expect(rig.server.runCommand('resume'), 'not silent');
      expect(rig.server.runCommand('silent abc'), 'usage: silent [ms]');
    },
  );

  test('what the phone sends while silent is processed after resume', () async {
    final phone = await begin();

    rig.server.goSilent();
    phone.send(
      const Haptic(side: 0, pattern: 2, intensity: 255, durationMs: 600),
    );
    await pause(300);

    expect(rig.server.haptics, isEmpty, reason: 'the glasses are not reading');

    rig.server.resume();
    await phone.until(
      () => rig.server.haptics.isNotEmpty,
      'HAPTIC after resume',
    );

    expect(rig.server.haptics.single.side, 0);
  });

  test(
    'a session that ended while silent does not leave the server stuck',
    () async {
      final phone = await begin();

      rig.server.goSilent();
      await phone.socket.close(1000, 'bye');
      await pause(100);
      rig.server.resume();

      final second = await rig.handshake();
      await second.until(
        () => second.received.whereType<Tof>().isNotEmpty,
        'TOF on the new session',
      );

      expect(rig.server.acceptedConnections, 2);
    },
  );

  test('stop() while silent releases held attempts', () async {
    await begin();
    rig.server.goSilent();
    final attempt = WebSocket.connect(
      'ws://127.0.0.1:${rig.server.boundPort}/ws',
    );
    final outcome = attempt.then<Object>((s) => s, onError: (Object e) => e);
    await pause(200);

    await rig.server.stop();

    expect(await outcome.timeout(const Duration(seconds: 3)), isNotNull);
    // tearDown stops again: must be harmless.
  });
}
