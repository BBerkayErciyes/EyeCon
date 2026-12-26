// Integration tests: the REAL WebSocket adapter (WebSocketClientLink with the
// dart:io connector) against the protocol v2 glasses simulator in
// tools/mock_esp32 (MockServer). Loopback only, random port, no real hardware.
//
// Timeouts are shortened through the link's own parameters; there is no long
// real waiting. The default timeouts (kAppCaptureTimeout, kTextCaptureTimeout) is covered with a fake clock
// in test/application/capture_timeout_test.dart.
// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/recognition/recognition_controller.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/device/ws_channel.dart';
import 'package:mobile_app/data/device/ws_device_ports.dart';
import 'package:mobile_app/data/device/ws_mode_port.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../../../tools/mock_esp32/lib/codec.dart' as sim;
import '../../../tools/mock_esp32/lib/scenario.dart' as sim;
import '../../../tools/mock_esp32/lib/server.dart' as sim;
import '../fakes/fakes.dart';

/// Speech ends at once: a pending SOS waits for its sentence before calling.
class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

/// One simulator + one real link, wired over loopback.
class Rig {
  final sim.MockServer server;
  final WebSocketClientLink link;
  final List<String> events = [];
  final List<String> logs;
  late final StreamSubscription<String> _sub;

  Rig._(this.server, this.link, this.logs) {
    _sub = server.events.listen(events.add);
  }

  static Future<Rig> start(
    Map<String, Object?> scenario, {
    Duration handshakeTimeout = const Duration(milliseconds: 500),
    List<Duration> backoff = const [
      Duration(milliseconds: 100),
      Duration(milliseconds: 150),
      Duration(milliseconds: 200),
    ],
    Duration livenessTimeout = const Duration(seconds: 3),
    bool autoStart = true,
  }) async {
    final logs = <String>[];
    final server = sim.MockServer(
      scenario: sim.Scenario.fromJson({
        'name': 'it',
        'tofIntervalMs': 0,
        'statusIntervalMs': 0,
        'pingIntervalMs': 0,
        ...scenario,
      }),
      port: 0,
      bindAddress: InternetAddress.loopbackIPv4,
      log: logs.add,
    );

    await server.start();

    final link = WebSocketClientLink(
      connector: connectDartIoWebSocket,
      uri: Uri.parse('ws://127.0.0.1:${server.boundPort}/ws'),
      handshakeTimeout: handshakeTimeout,
      backoff: backoff,
      livenessTimeout: livenessTimeout,
    );
    final rig = Rig._(server, link, logs);

    if (autoStart) link.start();

    return rig;
  }

  int count(String prefix) => events.where((e) => e.startsWith(prefix)).length;

  Future<void> stop() async {
    await link.dispose();
    await _sub.cancel();
    await server.stop();
  }
}

/// Polls until [condition] holds (real time, short).
Future<void> waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 4),
  String? what,
}) async {
  final deadline = DateTime.now().add(timeout);

  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for ${what ?? 'condition'}');
    }

    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

String _hex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  late Rig rig;

  // `rig` exists only in tests that call `begin`. Tests that never start a rig
  // (e.g. the pure defaults check) must not touch it in `tearDown`, whatever
  // order the tests run in.
  var rigStarted = false;

  Future<Rig> begin(
    Map<String, Object?> scenario, {
    Duration handshakeTimeout = const Duration(milliseconds: 500),
    List<Duration>? backoff,
    Duration livenessTimeout = const Duration(seconds: 3),
  }) async {
    rigStarted = true;
    rig = await Rig.start(
      scenario,
      handshakeTimeout: handshakeTimeout,
      backoff:
          backoff ??
          const [
            Duration(milliseconds: 100),
            Duration(milliseconds: 150),
            Duration(milliseconds: 200),
          ],
      livenessTimeout: livenessTimeout,
    );

    return rig;
  }

  tearDown(() async {
    if (!rigStarted) return;

    rigStarted = false;
    await rig.stop();
  });

  /// The phone is connected AND the simulator has processed HELLO_ACK (its
  /// console commands need a completed handshake on its side).
  Future<void> connected() => waitUntil(
    () =>
        rig.link.connectionState == DeviceConnectionState.connected &&
        rig.count('handshake_ok') >= 1,
    what: 'connected on both sides',
  );

  group('1. handshake', () {
    test(
      'succeeds, HELLO data and the glasses mode are synchronised',
      () async {
        await begin({'firmware': 'sim-fw', 'tofIntervalMs': 20});
        final modes = <OperatingMode>[];

        rig.link.modeStates.listen((m) => modes.add(m.userMode));
        final port = WsModePort(rig.link)..start();
        final readings = <Object>[];

        rig.link.readings.listen(readings.add);

        await connected();
        await waitUntil(() => modes.isNotEmpty, what: 'MODE_STATE');

        expect(rig.link.hello!.firmware, 'sim-fw');
        expect(rig.link.hello!.protocolVersion, 2);
        expect(rig.count('handshake_ok'), 1);
        expect(rig.server.acceptedConnections, 1);
        expect(port.state.userMode, OperatingMode.saver, reason: 'boot mode');
        await waitUntil(() => readings.length >= 4, what: 'TOF stream');

        await port.stop();
      },
    );
  });

  group('2. incompatible version', () {
    test('close 4001, state incompatible, no reconnect loop', () async {
      await begin({'helloProtocolVersion': 1, 'helloMinCompatible': 1});

      await waitUntil(
        () => rig.link.connectionState == DeviceConnectionState.incompatible,
        what: 'incompatible',
      );
      await Future<void>.delayed(const Duration(milliseconds: 1200));

      expect(rig.count('mismatch'), 1);
      expect(
        rig.server.acceptedConnections,
        1,
        reason: 'no endless reconnect loop (backoff is 100-200 ms here)',
      );
      expect(rig.link.connectionState, DeviceConnectionState.incompatible);
    });
  });

  group('3. HELLO later than the handshake timeout', () {
    test('the phone gives up and retries with growing back-off', () async {
      await begin({
        'helloDelayMs': 800,
      }, handshakeTimeout: const Duration(milliseconds: 150));

      await waitUntil(
        () => rig.server.acceptedConnections >= 3,
        what: 'three attempts',
      );

      expect(rig.link.connectionState, isNot(DeviceConnectionState.connected));
      expect(rig.count('handshake_ok'), 0);
      expect(
        rig.server.acceptedConnections,
        lessThan(10),
        reason: 'back-off, not a tight loop',
      );
    });

    test('the real defaults are 0.5 s ... 10 s', () {
      final link = WebSocketClientLink(connector: connectDartIoWebSocket);

      expect(link.backoff.first, const Duration(milliseconds: 500));
      expect(link.backoff.last, const Duration(seconds: 10));
      expect(link.handshakeTimeout, const Duration(seconds: 3));
    });
  });

  group('4. capture', () {
    test(
      'CAPTURE_REQUEST -> FRAME with the same requestId, FRAME_DONE',
      () async {
        await begin({});
        await connected();

        final source = WsFrameSource(rig.link, ackEnabled: () => true);
        final frame = await captureFrame(
          source,
          CaptureResolution.vga,
          timeout: const Duration(seconds: 2),
        );

        expect(frame.requestId, isNotNull);
        expect(frame.saverBurst, isFalse, reason: 'reason 2 = on demand');

        await source.acknowledge(frame.sequence);
        await waitUntil(() => rig.count('frame_done') == 1, what: 'FRAME_DONE');
      },
    );

    test('a frame with another requestId is ignored (timeout)', () async {
      await begin({'ignoreCapture': true});
      await connected();

      final source = WsFrameSource(rig.link, ackEnabled: () => true);
      final stray = sim.encode(
        sim.Frame(
          seq: 99,
          deviceMs: 0,
          width: 640,
          height: 480,
          reason: 2,
          requestId: 777,
          jpeg: Uint8List.fromList([0xff, 0xd8]),
        ),
      );

      unawaited(
        Future<void>.delayed(
          const Duration(milliseconds: 100),
        ).then((_) => rig.server.runCommand('malformed hex ${_hex(stray)}')),
      );

      await expectLater(
        captureFrame(
          source,
          CaptureResolution.vga,
          timeout: const Duration(milliseconds: 500),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('no reply: the existing message, not busy afterwards', () async {
      await begin({'ignoreCapture': true});
      await connected();

      final tts = FakeTts();
      final queue = AnnouncementQueue(tts: tts);
      final source = WsFrameSource(rig.link, ackEnabled: () => true);
      final controller = RecognitionController(
        frames: source,
        detector: FakeDetector(),
        announcements: queue,
        repository: InMemoryRecognitionRepository(),
        mode: FakeModePort(),
        frameTimeout: const Duration(milliseconds: 400),
      );

      await controller.recognise();
      await pumpEventQueue();

      expect(tts.spoken, ['Görüntü alınamadı. Tekrar deneyin.']);
      expect(controller.isBusy, isFalse);
      expect(rig.count('capture_ignored'), 1, reason: 'the simulator saw it');

      await queue.dispose();
    });
  });

  group('5. Saver burst', () {
    test('one frame in flight: the next one waits for FRAME_DONE', () async {
      await begin({
        'burstFrames': 4,
        'burstIntervalMs': 10,
        'burstAckTimeoutMs': 5000,
        'script': [
          {'atMs': 50, 'cmd': 'burst both'},
        ],
      });
      final frames = <Object>[];
      final sequences = <int>[];
      final flags = <int>[];

      rig.link.frames.listen((f) {
        frames.add(f);
        sequences.add(f.sequence);
        flags.add(f.flags);
      });

      await waitUntil(() => frames.isNotEmpty, what: 'first burst frame');
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(
        frames,
        hasLength(1),
        reason: 'no second frame without FRAME_DONE',
      );
      expect(flags.first & 0x01, 1, reason: 'bit0: first frame of the burst');

      for (var i = 0; i < 4; i++) {
        await waitUntil(() => sequences.length > i, what: 'frame ${i + 1}');
        rig.link.sendFrameDone(sequences[i]);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(
          sequences.length,
          lessThanOrEqualTo(i + 2),
          reason: 'at most one new frame per FRAME_DONE',
        );
      }

      expect(sequences, hasLength(4));
      expect(sequences, orderedEquals([...sequences]..sort()));
      expect(flags.skip(1).every((f) => f & 0x01 == 0), isTrue);
      expect(rig.count('frame_done'), 4);
    });
  });

  group('6. SOS', () {
    test('SOS_EVENT repeats until SOS_ACK, then stops', () async {
      await begin({
        'sosIntervalMs': 80,
        'script': [
          {'atMs': 50, 'cmd': 'sos'},
        ],
      });
      final attempts = <int>[];

      rig.link.sosEvents.listen((e) => attempts.add(e.attempt));

      await waitUntil(() => attempts.length >= 3, what: '3 SOS_EVENTs');
      rig.link.ackSos(SosOutcome.callPlaced);
      await waitUntil(() => rig.count('sos_acked') == 1, what: 'SOS_ACK');

      final atAck = attempts.length;

      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(attempts.length, lessThanOrEqualTo(atAck + 1));
      expect(attempts.take(3), [1, 2, 3]);
    });

    test('a drop in between: no call while down, one call in total', () async {
      await begin({
        'sosIntervalMs': 80,
        'downMs': 400,
        'script': [
          {'atMs': 50, 'cmd': 'sos'},
        ],
      });

      final tts = _InstantTts();
      final queue = AnnouncementQueue(tts: tts);
      final call = FakeEmergencyCall();
      final controller = SosController(
        events: rig.link.sosEvents,
        device: WsDeviceEvents(rig.link),
        call: call,
        settings: InMemorySettingsRepository(
          UserSettings(
            emergencyName: 'Ayşe',
            emergencyNumber: '+905551112233',
            emergencyVerifiedAt: DateTime(2026, 1, 1),
          ),
        ),
        announcements: queue,
        connection: WsDeviceConnection(rig.link),
      )..start();

      await waitUntil(() => call.calls.length == 1, what: 'first call');
      rig.server.runCommand('drop');
      await waitUntil(
        () => rig.link.connectionState != DeviceConnectionState.connected,
        what: 'link down',
      );

      final during = call.calls.length;

      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(call.calls.length, during, reason: 'nothing while disconnected');

      await connected();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(
        call.calls,
        hasLength(1),
        reason: 'attempt 1 after the reconnect is a duplicate, no second call',
      );
      expect(rig.count('sos_acked'), greaterThanOrEqualTo(1));

      await controller.stop();
      await queue.dispose();
    });
  });

  group('7. reconnect', () {
    test('the last user mode is restored after a drop', () async {
      await begin({'downMs': 200});
      final port = WsModePort(rig.link)..start();

      await connected();
      await waitUntil(
        () => port.state.power == PowerState.active,
        what: 'mode synced',
      );

      expect(await port.setMode(OperatingMode.full), isTrue);
      expect(port.state.userMode, OperatingMode.full);

      rig.server.runCommand('drop');
      await waitUntil(
        () => port.state.power == PowerState.grace,
        what: 'grace after the drop',
      );

      expect(
        port.state.userMode,
        OperatingMode.full,
        reason: 'last known user mode kept while down',
      );

      await connected();
      await waitUntil(
        () => port.state.power == PowerState.active,
        what: 'synced again',
      );

      expect(port.state.userMode, OperatingMode.full);
      expect(rig.server.acceptedConnections, 2);

      await port.stop();
    });
  });

  group('8. malformed input (deterministic seed)', () {
    test(
      'short, unknown, oversized, reversed: no crash, still usable',
      () async {
        await begin({});
        await connected();

        final errors = <Object>[];

        rig.link.protocolErrors.listen(errors.add);

        final random = Random(42);

        for (var i = 0; i < 40; i++) {
          final length = random.nextInt(24);
          final bytes = Uint8List.fromList([
            for (var b = 0; b < length; b++) random.nextInt(256),
          ]);

          if (bytes.isEmpty) {
            rig.server.runCommand('malformed empty');
          } else {
            rig.server.runCommand('malformed hex ${_hex(bytes)}');
          }
        }

        rig.server
          ..runCommand('malformed short')
          ..runCommand('malformed unknown')
          ..runCommand('malformed badlen')
          ..runCommand('malformed text');

        // Messages that only the phone should send, arriving at the phone.
        for (final m in <sim.Message>[
          sim.Hello(
            protocolVersion: 2,
            minCompatible: 2,
            caps: 0,
            firmware: 'x',
          ),
          sim.FrameDone(5),
        ]) {
          rig.server.runCommand('malformed hex ${_hex(sim.encode(m))}');
        }

        // A very large FRAME (200 KB JPEG body).
        final big = sim.encode(
          sim.Frame(
            seq: 7,
            deviceMs: 1,
            width: 640,
            height: 480,
            reason: 1,
            jpeg: Uint8List(200 * 1024)..fillRange(0, 200 * 1024, 0xAA),
          ),
        );

        rig.server.runCommand('malformed hex ${_hex(big)}');
        await Future<void>.delayed(const Duration(milliseconds: 300));

        expect(
          rig.link.connectionState,
          DeviceConnectionState.connected,
          reason: 'connection survives',
        );
        expect(
          errors.length + rig.link.unknownMessages,
          greaterThan(0),
          reason: 'bad input was noticed, not silently lost',
        );

        // The link still works: a normal capture goes through.
        final source = WsFrameSource(rig.link, ackEnabled: () => true);
        final frame = await captureFrame(
          source,
          CaptureResolution.vga,
          timeout: const Duration(seconds: 2),
        );

        expect(frame.requestId, isNotNull);
      },
    );
  });
}
