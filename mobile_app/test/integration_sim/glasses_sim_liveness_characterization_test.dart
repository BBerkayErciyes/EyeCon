// characterization: documents current behaviour, not a requirement.
//
// The phone-side liveness rule of WebSocketClientLink: after the handshake, if NO
// protocol message (STATUS, TOF, MODE_STATE, ...) arrives for `livenessTimeout`
// (12 s in production), the connection is declared lost and re-established. This
// file pins down what the code does today, against the protocol v2 simulator:
//
//   * the glasses are healthy: the WebSocket answers pings (transport alive), they
//     just send no application message (ToF off, no STATUS);
//   * transport ping / pong frames do NOT count as traffic for the rule;
//   * so the phone drops a healthy but silent connection and reconnects.
//
// Whether the real firmware is ever silent that long is an open question
// (docs/questions_for_firmware.md #1). If the rule is changed on purpose, update
// this test together with docs/device_protocol_v2.md ("Telefon tarafı canlılık").
//
// Loopback only, random port; the 12 s default is shortened through the link's own
// `livenessTimeout` parameter (no long real waiting).
// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/device/ws_channel.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import 'glasses_sim_integration_test.dart' show Rig, waitUntil;

void main() {
  // Only tests that start a rig set it; the tear-down stops exactly that one.
  Rig? started;
  late Rig rig;

  Future<void> begin(
    Map<String, Object?> scenario, {
    Duration livenessTimeout = const Duration(milliseconds: 600),
  }) async {
    rig = await Rig.start(scenario, livenessTimeout: livenessTimeout);
    started = rig;
    await waitUntil(
      () =>
          rig.link.connectionState == DeviceConnectionState.connected &&
          rig.count('handshake_ok') >= 1,
      what: 'connected on both sides',
    );
  }

  tearDown(() async {
    final toStop = started;

    started = null;
    await toStop?.stop();
  });

  test(
    'characterization: documents current behaviour, not a requirement - '
    'a healthy but silent connection is dropped and re-established',
    () async {
      // No ToF, no STATUS. The simulator pings every 150 ms and the phone answers
      // (dart:io does it by itself); the transport is alive the whole time.
      await begin({'tofIntervalMs': 0, 'statusIntervalMs': 0, 'pingIntervalMs': 150});

      final states = <DeviceConnectionState>[];

      rig.link.connectionStates.listen(states.add);

      await waitUntil(
        () => rig.server.acceptedConnections >= 2 && rig.count('handshake_ok') >= 2,
        what: 'drop and reconnect',
      );

      expect(
        states,
        contains(DeviceConnectionState.listening),
        reason: 'the phone declared the connection lost',
      );
      expect(
        rig.events.where((e) => e == 'idle_timeout' || e == 'silent'),
        isEmpty,
        reason: 'the simulator saw nothing wrong: the transport was answering pings',
      );
    },
  );

  test(
    'characterization: documents current behaviour, not a requirement - '
    'any protocol message keeps the connection (STATUS every 5 s is enough in production)',
    () async {
      // STATUS every 100 ms (scaled-down 5 s) against a 600 ms limit.
      await begin({
        'tofIntervalMs': 0,
        'statusIntervalMs': 100,
        'pingIntervalMs': 0,
      });

      final states = <DeviceConnectionState>[];

      rig.link.connectionStates.listen(states.add);
      await Future<void>.delayed(const Duration(milliseconds: 1800));

      expect(states, isEmpty, reason: 'never left connected');
      expect(rig.server.acceptedConnections, 1);
      expect(rig.link.connectionState, DeviceConnectionState.connected);
    },
  );

  test(
    'characterization: documents current behaviour, not a requirement - '
    'the production limit is 12 s',
    () {
      // Constant only, no waiting. The 5 s dart:io ping is set inside
      // connectDartIoWebSocket (ws_channel.dart) and cannot be read back here.
      final link = WebSocketClientLink(connector: connectDartIoWebSocket);

      addTearDown(link.dispose);

      expect(link.livenessTimeout, const Duration(seconds: 12));
    },
  );
}
