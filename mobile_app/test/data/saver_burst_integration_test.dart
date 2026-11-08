import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/obstacle_pipeline.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/device/ws_device_ports.dart';
import 'package:mobile_app/data/device/ws_mode_port.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

/// Saver burst seen from the phone (spec §5): the glasses send reason-0 frames, at most one in
/// flight, and wait for FRAME_DONE (or their own 1 s timeout). The phone analyses the newest
/// frame and sends FRAME_DONE for EVERY frame it is done with (analysed or dropped), once, and
/// never in Full. Real link + WsFrameSource + WsModePort + ObstaclePipeline; only the socket and
/// the detector are fakes.
class _Rig {
  final connector = FakeWsConnector();
  final detector = FakeDetector();
  late final WebSocketClientLink link;
  late final WsModePort mode;
  late final WsFrameSource source;
  late final ObstaclePipeline pipeline;

  _Rig() {
    link = WebSocketClientLink(connector: connector.call);
    mode = WsModePort(link)..start();
    source = WsFrameSource(
      link,
      ackEnabled: () => mode.state.effective != OperatingMode.full,
    );
    pipeline = ObstaclePipeline(
      frames: source,
      sensors: FakeDistanceSensor(),
      detector: detector,
    )..start();
  }

  FakeWsChannel connect(FakeAsync async, {int user = 1, int effective = 1}) {
    link.start();
    async.flushMicrotasks();
    connector.last.receive(helloBytes());
    async.flushMicrotasks();
    connector.last.receive(
      modeStateBytes(user: user, effective: effective, cause: 0),
    );
    async.flushMicrotasks();

    return connector.last;
  }

  void dispose(FakeAsync async) {
    unawaited(pipeline.stop());
    unawaited(link.dispose());
    async.flushMicrotasks();
  }
}

/// Sequence numbers of the FRAME_DONE messages the phone sent on [channel].
List<int> _doneOn(FakeWsChannel channel) => [
  for (final m in channel.sentOfType(0x83))
    m[1] | (m[2] << 8) | (m[3] << 16) | (m[4] << 24),
];

void main() {
  test(
    'a complete burst: FRAME_DONE per frame, after its analysis, once, in order',
    () {
      fakeAsync((async) {
        final rig = _Rig();
        final channel = rig.connect(async);

        for (var seq = 1; seq <= 4; seq++) {
          channel.receive(frameBytes(sequence: seq, reason: 0));
          async.flushMicrotasks();

          expect(
            _doneOn(channel),
            [for (var i = 1; i < seq; i++) i],
            reason: 'frame $seq is still being analysed: no ack yet',
          );

          rig.detector.completeWith(seq - 1);
          async.flushMicrotasks();
        }

        expect(_doneOn(channel), [1, 2, 3, 4]);
        expect(rig.pipeline.processedFrames, 4);
        expect(rig.pipeline.droppedFrames, 0);

        // Nothing else happens on its own after the burst.
        async.elapse(const Duration(seconds: 10));
        expect(_doneOn(channel), [1, 2, 3, 4]);

        rig.dispose(async);
      });
    },
  );

  test('FRAME_DONE never reaches the glasses (their 1 s timeout releases the next frames): '
      'overlapping frames are all acknowledged once, nothing hangs', () {
    fakeAsync((async) {
      final rig = _Rig();
      final channel = rig.connect(async);

      // Frame 1 is being analysed when the timeout makes the glasses send 2 and 3.
      channel.receive(frameBytes(sequence: 1, reason: 0));
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));
      channel.receive(frameBytes(sequence: 2, reason: 0));
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));
      channel.receive(frameBytes(sequence: 3, reason: 0));
      async.flushMicrotasks();

      // 2 was overwritten by 3 in the single slot: dropped and acknowledged at once.
      expect(_doneOn(channel), [2]);
      expect(rig.pipeline.droppedFrames, 1);

      rig.detector.completeWith(0);
      async.flushMicrotasks();
      rig.detector.completeWith(1);
      async.flushMicrotasks();

      expect(_doneOn(channel)..sort(), [1, 2, 3]);
      expect(_doneOn(channel).toSet(), hasLength(3), reason: 'each once');
      expect(rig.pipeline.processedFrames, 2);

      async.elapse(const Duration(seconds: 8)); // below the 12 s liveness limit
      expect(_doneOn(channel), hasLength(3));
      expect(
        rig.link.connectionState,
        DeviceConnectionState.connected,
        reason: 'the phone has no frame timeout of its own that drops the link',
      );

      rig.dispose(async);
    });
  });

  test('the link drops mid-burst: no stale FRAME_DONE, not on the old socket '
      'and not on the new one; the next burst works', () {
    fakeAsync((async) {
      final rig = _Rig();
      final first = rig.connect(async);

      first.receive(frameBytes(sequence: 7, reason: 0));
      async.flushMicrotasks();
      first.peerClose();
      async.flushMicrotasks();
      expect(rig.link.connectionState, DeviceConnectionState.listening);

      // The analysis finishes while the link is down.
      rig.detector.completeWith(0);
      async.flushMicrotasks();
      expect(_doneOn(first), isEmpty);

      // Reconnect; the glasses' in-flight state was cleared, the sequence restarts.
      async.elapse(const Duration(seconds: 2));
      final second = rig.connector.last;
      expect(second, isNot(same(first)));
      second.receive(helloBytes());
      async.flushMicrotasks();
      second.receive(modeStateBytes(user: 1, effective: 1, cause: 0));
      async.flushMicrotasks();

      expect(_doneOn(second), isEmpty, reason: 'seq 7 is not re-sent');

      second.receive(frameBytes(sequence: 1, reason: 0));
      async.flushMicrotasks();
      rig.detector.completeWith(1);
      async.flushMicrotasks();

      expect(_doneOn(second), [1]);

      rig.dispose(async);
    });
  });

  test(
    'the mode switches to Full mid-burst: the burst frame that arrived in Saver is still '
    'acknowledged (decided on arrival); streamed frames in Full never are',
    () {
      fakeAsync((async) {
        final rig = _Rig();
        final channel = rig.connect(async);

        channel.receive(frameBytes(sequence: 1, reason: 0));
        async.flushMicrotasks();

        // The user (or the button) switches to Full while frame 1 is being analysed.
        channel.receive(modeStateBytes(user: 2, effective: 2, cause: 2));
        async.flushMicrotasks();
        expect(rig.mode.state.effective, OperatingMode.full);

        channel.receive(frameBytes(sequence: 2, reason: 1));
        async.flushMicrotasks();

        rig.detector.completeWith(0);
        async.flushMicrotasks();
        rig.detector.completeWith(1);
        async.flushMicrotasks();

        // Frame 1: the decision was taken in Saver. Frame 2 is a Full stream frame: no ack.
        expect(_doneOn(channel), [1]);

        // Further stream frames in Full: still none.
        for (var seq = 3; seq <= 6; seq++) {
          channel.receive(frameBytes(sequence: seq, reason: 1));
          async.flushMicrotasks();
          rig.detector.completeWith(rig.detector.calls.length - 1);
          async.flushMicrotasks();
        }
        expect(_doneOn(channel), [1]);

        rig.dispose(async);
      });
    },
  );
}
