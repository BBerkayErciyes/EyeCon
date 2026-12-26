import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/logging/event_logger.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/device/ws_device_ports.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/phone/dry_run_emergency_call.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/emergency_call_port.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

final _verified = UserSettings(
  emergencyName: 'Ayşe',
  emergencyNumber: '+905551112233',
  emergencyVerifiedAt: DateTime(2026, 1, 1),
);

/// SOS_ACK bytes the phone sent on [channel] (type 0x86, outcome byte).
List<int> _acksOn(FakeWsChannel channel) => [
  for (final m in channel.sentOfType(0x86)) m[1],
];

/// Decision D2 (2026-11-08): an SOS_EVENT is a DUPLICATE iff an SOS episode exists AND
/// (its SOS_ACK has not been sent yet on the CURRENT connection OR fewer than 3 s have passed
/// since it was sent). Duplicates place no second call and get the same SOS_ACK outcome again.
/// Any other SOS_EVENT is a NEW SOS and places a new call (SRS UC-02 4a). A call in progress
/// counts as "ACK not sent yet". The attempt number is never used.
void main() {
  group('D2 duplicate rule (controller level)', () {
    late FakeDeviceEvents device;
    late FakeConnection connection;
    late FakeEmergencyCall call;
    late FakeTts tts;
    late AnnouncementQueue queue;
    late InMemorySettingsRepository settings;
    late SosController controller;
    late DateTime now;

    SosController build({EmergencyCallPort? port, bool dryRun = false}) =>
        controller = SosController(
          events: device.sosEvents,
          device: device,
          call: port ?? call,
          settings: settings,
          announcements: queue,
          logger: EventLogger(InMemoryEventLogRepository(), clock: () => now),
          clock: () => now,
          connection: connection,
          dryRun: dryRun,
        )..start();

    Future<void> sosAfter(Duration gap, [int attempt = 1]) async {
      now = now.add(gap);
      device.sos(attempt);
      await pumpEventQueue();
    }

    setUp(() {
      now = DateTime(2026, 11, 8, 12);
      device = FakeDeviceEvents();
      connection = FakeConnection();
      call = FakeEmergencyCall();
      tts = FakeTts();
      queue = AnnouncementQueue(tts: tts, clock: () => now);
      settings = InMemorySettingsRepository(_verified);
    });

    tearDown(() async {
      await controller.stop();
      await queue.dispose();
    });

    test(
      'duplicate 2 s after the ACK: same ACK again, no second call',
      () async {
        build();

        await sosAfter(Duration.zero);
        await sosAfter(const Duration(seconds: 2), 2);

        expect(call.calls, hasLength(1));
        expect(device.acks, [SosOutcome.callPlaced, SosOutcome.callPlaced]);
      },
    );

    test(
      'a hold 3.5 s after the ACK is a NEW SOS and places a new call',
      () async {
        build();

        await sosAfter(Duration.zero);
        await sosAfter(const Duration(milliseconds: 3500));

        expect(call.calls, hasLength(2));
        expect(device.acks, [SosOutcome.callPlaced, SosOutcome.callPlaced]);
      },
    );

    test('a new hold 5 s later places a new call (SRS UC-02 4a)', () async {
      build();

      await sosAfter(Duration.zero);
      await sosAfter(const Duration(seconds: 5));

      expect(call.calls, hasLength(2));
    });

    test('exactly 3 s after the ACK is not a duplicate any more', () async {
      build();

      await sosAfter(Duration.zero);
      await sosAfter(const Duration(seconds: 3));

      expect(call.calls, hasLength(2));
    });

    test(
      'retransmissions 1 s apart (lost ACK): every re-ACK restarts the window, never a second call',
      () async {
        build();

        for (var i = 0; i < 10; i++) {
          await sosAfter(Duration(seconds: i == 0 ? 0 : 1), i + 1);
        }

        expect(call.calls, hasLength(1));
        expect(device.acks, hasLength(10));
      },
    );

    test(
      'duplicate after a successful call: re-ACK callPlaced, no new call',
      () async {
        build();

        await sosAfter(Duration.zero);
        await sosAfter(const Duration(milliseconds: 500), 2);

        expect(call.calls, hasLength(1));
        expect(device.acks, [SosOutcome.callPlaced, SosOutcome.callPlaced]);
      },
    );

    test(
      'duplicate after a failed call (outcome 2): re-ACK failed, no retry call',
      () async {
        call.result = SosOutcome.failed;
        build();

        await sosAfter(Duration.zero);
        await sosAfter(const Duration(seconds: 1), 2);

        expect(call.calls, hasLength(1));
        expect(device.acks, [SosOutcome.failed, SosOutcome.failed]);
      },
    );

    test('duplicate after "no verified contact": re-ACK failed', () async {
      settings = InMemorySettingsRepository(const UserSettings());
      build();

      await sosAfter(Duration.zero);
      await sosAfter(const Duration(seconds: 1), 2);

      expect(call.calls, isEmpty);
      expect(device.acks, [SosOutcome.failed, SosOutcome.failed]);
    });

    test(
      'a failed first SOS followed by a new hold 5 s later calls again',
      () async {
        call.result = SosOutcome.failed;
        build();

        await sosAfter(Duration.zero);
        await sosAfter(const Duration(seconds: 5));

        expect(call.calls, hasLength(2));
      },
    );

    test(
      'duplicate while the call is being placed: no ACK until it returns, no second call',
      () async {
        call.gate = Completer<void>();
        build();

        await sosAfter(Duration.zero, 1);
        await sosAfter(const Duration(seconds: 1), 2);
        await sosAfter(const Duration(seconds: 5), 3);
        expect(
          call.calls,
          hasLength(1),
          reason: 'in progress counts as "ACK not sent yet", however late',
        );
        expect(device.acks, isEmpty);

        call.gate!.complete();
        await pumpEventQueue();
        expect(device.acks, [SosOutcome.callPlaced]);

        await sosAfter(const Duration(seconds: 1), 4);
        expect(call.calls, hasLength(1));
        expect(device.acks, [SosOutcome.callPlaced, SosOutcome.callPlaced]);
      },
    );

    test(
      'reconnect in the middle of an episode: attempt restarts at 1, ACK not sent on this '
      'connection yet -> duplicate, no second call, ACK again',
      () async {
        build();

        await sosAfter(Duration.zero, 1);
        await sosAfter(const Duration(seconds: 1), 2);

        // The link drops and comes back 20 s later; the glasses resume at attempt 1.
        now = now.add(const Duration(seconds: 20));
        connection.emit(DeviceConnectionState.listening);
        now = now.add(const Duration(seconds: 1));
        connection.emit(DeviceConnectionState.connected);
        await sosAfter(const Duration(milliseconds: 100), 1);

        expect(call.calls, hasLength(1));
        expect(device.acks, hasLength(3));
      },
    );

    test(
      'after that re-ACK on the new connection the 3 s window applies again',
      () async {
        build();

        await sosAfter(Duration.zero, 1);
        connection.emit(DeviceConnectionState.listening);
        connection.emit(DeviceConnectionState.connected);
        await sosAfter(
          const Duration(seconds: 10),
          1,
        ); // duplicate (ACK not sent on this connection)
        await sosAfter(
          const Duration(seconds: 5),
          1,
        ); // 5 s after that ACK: new

        expect(call.calls, hasLength(2));
      },
    );

    test(
      'the ACK of a call that returned while the link was down is not "sent": the next event is a duplicate',
      () async {
        call.gate = Completer<void>();
        build();

        await sosAfter(Duration.zero, 1);
        connection.emit(
          DeviceConnectionState.listening,
        ); // dropped during the call
        call.gate!.complete();
        await pumpEventQueue();
        connection.emit(DeviceConnectionState.connected);
        await sosAfter(const Duration(seconds: 30), 1);

        expect(
          call.calls,
          hasLength(1),
          reason: 'no ACK has left on the current connection yet',
        );
        expect(device.acks, hasLength(2));
      },
    );

    test(
      'dry run: no contact needed, nobody called, ACK callPlaced, spoken notice',
      () async {
        settings = InMemorySettingsRepository(const UserSettings());
        final logs = <String>[];
        final dryRun = DryRunEmergencyCall(log: logs.add);
        build(port: dryRun, dryRun: true);

        await sosAfter(Duration.zero);
        await sosAfter(const Duration(seconds: 1), 2);

        expect(call.calls, isEmpty);
        expect(dryRun.requested, hasLength(1));
        expect(logs.single, contains('DRY RUN'));
        expect(device.acks, [SosOutcome.callPlaced, SosOutcome.callPlaced]);
        expect(tts.spoken, [SosController.dryRunMessage]);
      },
    );
  });

  group('dry-run log never carries the phone number', () {
    test('the log line keeps at most the last 2 digits', () async {
      final logs = <String>[];
      final dryRun = DryRunEmergencyCall(log: logs.add);

      await dryRun.call('+905551112233');

      expect(logs, hasLength(1));
      expect(logs.single, contains('DRY RUN'));
      expect(logs.single, contains('***33'));
      expect(logs.single, isNot(contains('905551112233')));
      expect(logs.single, isNot(contains('5551112233')));
      // No run of 3 or more digits from the number survives.
      expect(logs.single, isNot(contains('233')));
      // The real number still reaches the port's record (tests only).
      expect(dryRun.requested, ['+905551112233']);
    });

    test('mask: formatting is stripped, short and empty numbers hide all', () {
      expect(maskPhoneNumber('+90 555 111 22 33'), '***33');
      expect(maskPhoneNumber('0555-111-2233'), '***33');
      expect(maskPhoneNumber('1234'), '***');
      expect(maskPhoneNumber('12'), '***');
      expect(maskPhoneNumber(''), 'none');
    });
  });

  test('dry-run flag: only with the define, never in release', () {
    expect(sosDryRunEnabled(define: true, isRelease: false), isTrue);
    expect(sosDryRunEnabled(define: true, isRelease: true), isFalse);
    expect(sosDryRunEnabled(define: false, isRelease: false), isFalse);
    expect(sosDryRunEnabled(define: false, isRelease: true), isFalse);
  });

  group('over the real link', () {
    test('a reconnect mid-episode re-ACKs on the new socket, no second call', () {
      fakeAsync((async) {
        final start = DateTime(2026, 11, 8, 12);
        DateTime clock() => start.add(async.elapsed);
        final connector = FakeWsConnector();
        final link = WebSocketClientLink(
          connector: connector.call,
          clock: clock,
        );
        final call = FakeEmergencyCall();
        final queue = AnnouncementQueue(tts: FakeTts(), clock: clock);
        final controller = SosController(
          events: link.sosEvents,
          device: WsDeviceEvents(link),
          call: call,
          settings: InMemorySettingsRepository(_verified),
          announcements: queue,
          clock: clock,
          connection: WsDeviceConnection(link),
        )..start();

        link.start();
        async.flushMicrotasks();
        final first = connector.last..receive(helloBytes());
        async.flushMicrotasks();
        // Past the pending window: a hold made while connected.
        async.elapse(const Duration(seconds: 4));

        first.receive(sosBytes(1));
        async.flushMicrotasks();
        expect(call.calls, hasLength(1));
        expect(_acksOn(first), [0]);

        // The link drops; 20 s later it is back and the glasses resume at attempt 1.
        first.peerClose();
        async.elapse(const Duration(seconds: 20));
        final second = connector.last;
        expect(second, isNot(same(first)));

        second.receive(helloBytes());
        async.flushMicrotasks();
        second.receive(sosBytes(1));
        async.flushMicrotasks();

        expect(
          call.calls,
          hasLength(1),
          reason: 'ACK not sent on the new connection yet: duplicate',
        );
        expect(_acksOn(second), [0]);

        // A new 3 s hold on this connection, 5 s after the re-ACK, is a new SOS.
        async.elapse(const Duration(seconds: 5));
        second.receive(sosBytes(1));
        async.flushMicrotasks();

        expect(call.calls, hasLength(2));

        unawaited(controller.stop());
        unawaited(link.dispose());
        unawaited(queue.dispose());
        async.flushMicrotasks();
      });
    });
  });
}
