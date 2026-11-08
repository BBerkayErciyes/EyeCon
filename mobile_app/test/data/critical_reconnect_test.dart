import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fake_ws.dart';

/// Decision 2026-11-08: after MODE_STATE(override=2) the glasses switch the AP off
/// and reopen it as an SOS-only window. The phone retries every 2 s for up to
/// 60 s after losing such a connection, then uses the normal back-off.
class _Harness {
  final FakeWsConnector connector = FakeWsConnector();
  late final WebSocketClientLink link;
  final DateTime start = DateTime(2026, 11, 8, 12);

  _Harness(FakeAsync async) {
    link = WebSocketClientLink(
      connector: connector.call,
      clock: () => start.add(async.elapsed),
    );
  }

  FakeWsChannel connect(FakeAsync async) {
    link.start();
    async.flushMicrotasks();
    final channel = connector.last..receive(helloBytes());
    async.flushMicrotasks();

    return channel;
  }

  int get attempts => connector.uris.length;
}

void main() {
  test(
    'override=2 then loss: one attempt every 2 s for 60 s, then normal back-off',
    () {
      fakeAsync((async) {
        final h = _Harness(async);
        final channel = h.connect(async);

        channel.receive(
          modeStateBytes(user: 2, override: 2, effective: 0, cause: 3),
        );
        async.flushMicrotasks();

        h.connector.failures = 1000; // AP is off: every attempt fails at once
        channel.peerClose();
        async.flushMicrotasks();
        expect(h.attempts, 1);

        async.elapse(const Duration(milliseconds: 1900));
        expect(
          h.attempts,
          1,
          reason: 'no 0.5 s back-off step inside the window',
        );

        async.elapse(const Duration(milliseconds: 100));
        expect(h.attempts, 2);

        async.elapse(const Duration(seconds: 58));
        expect(h.attempts, 31, reason: '2 s .. 60 s = 30 fast attempts');

        // The attempt at 60 s was the last fast one; then the normal sequence
        // 0.5, 1, 2, 5 s follows (60.5, 61.5, 63.5, 68.5 s).
        async.elapse(const Duration(milliseconds: 499));
        expect(h.attempts, 31);
        async.elapse(const Duration(milliseconds: 1));
        expect(h.attempts, 32);
        async.elapse(const Duration(seconds: 1));
        expect(h.attempts, 33);
        async.elapse(const Duration(seconds: 2));
        expect(h.attempts, 34);
        async.elapse(const Duration(seconds: 5));
        expect(h.attempts, 35);

        unawaited(h.link.dispose());
        async.flushMicrotasks();
      });
    },
  );

  test('a successful reconnect inside the window ends it', () {
    fakeAsync((async) {
      final h = _Harness(async);
      final first = h.connect(async);

      first.receive(
        modeStateBytes(user: 2, override: 2, effective: 0, cause: 3),
      );
      async.flushMicrotasks();
      h.connector.failures = 2;
      first.peerClose();
      async.elapse(
        const Duration(seconds: 6),
      ); // 2 fails, 3rd attempt at 6 s connects

      expect(h.attempts, 4);
      h.connector.last.receive(helloBytes());
      async.flushMicrotasks();
      expect(h.link.connectionState, DeviceConnectionState.connected);

      // Battery recovered: MODE_STATE without override. A later loss uses back-off.
      h.connector.last.receive(
        modeStateBytes(user: 2, override: 0, effective: 2, cause: 3),
      );
      async.flushMicrotasks();
      h.connector.failures = 1000;
      h.connector.last.peerClose();
      async.flushMicrotasks();

      async.elapse(const Duration(milliseconds: 500));
      expect(h.attempts, 5, reason: 'normal back-off: first retry after 0.5 s');

      unawaited(h.link.dispose());
      async.flushMicrotasks();
    });
  });

  test('without override=2 the normal back-off is unchanged', () {
    fakeAsync((async) {
      final h = _Harness(async);
      final channel = h.connect(async);

      channel.receive(
        modeStateBytes(user: 2, override: 1, effective: 1, cause: 3),
      );
      async.flushMicrotasks();
      h.connector.failures = 1000;
      channel.peerClose();
      async.flushMicrotasks();

      async.elapse(const Duration(milliseconds: 500));
      expect(h.attempts, 2);
      async.elapse(const Duration(seconds: 1));
      expect(h.attempts, 3);
      async.elapse(const Duration(seconds: 2));
      expect(h.attempts, 4);
      async.elapse(const Duration(seconds: 5));
      expect(h.attempts, 5);

      unawaited(h.link.dispose());
      async.flushMicrotasks();
    });
  });
}
