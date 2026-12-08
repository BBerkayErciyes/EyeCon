import 'package:flutter_test/flutter_test.dart';

import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

import '../../fakes/fakes.dart';

/// Developer SOS dry-run switch and the live SOS counters.
void main() {
  late FakeDeviceEvents device;
  late FakeEmergencyCall call;
  late AnnouncementQueue queue;
  late DateTime now;
  var devDry = true;

  final confirmed = UserSettings(
    emergencyName: 'Ayşe',
    emergencyNumber: '+905551112233',
    emergencyVerifiedAt: DateTime(2026, 1, 1),
  );

  SosController make({bool Function()? devDryRun}) {
    final controller = SosController(
      events: device.sosEvents,
      device: device,
      call: call,
      settings: InMemorySettingsRepository(confirmed),
      announcements: queue,
      clock: () => now,
      devDryRun: devDryRun,
    )..start();
    addTearDown(controller.stop);

    return controller;
  }

  setUp(() {
    device = FakeDeviceEvents();
    call = FakeEmergencyCall();
    queue = AnnouncementQueue(tts: FakeTts());
    now = DateTime(2026, 12, 6, 12);
    devDry = true;
  });

  tearDown(() => queue.dispose());

  test(
    'dev dry-run ON: no call even with a verified contact; ACK is failed (2)',
    () async {
      final controller = make(devDryRun: () => devDry);

      device.sos();
      await pumpEventQueue();

      expect(call.calls, isEmpty);
      expect(device.acks, [SosOutcome.failed]);
      expect(controller.status.phase, SosPhase.failed);
      expect(controller.status.failure, SosFailure.dryRun);
      expect(controller.status.dryRun, isTrue);
    },
  );

  test(
    'dev dry-run OFF: the normal flow places the call (user flow unchanged)',
    () async {
      devDry = false;
      make(devDryRun: () => devDry);

      device.sos();
      await pumpEventQueue();

      expect(call.calls, ['+905551112233']);
      expect(device.acks, [SosOutcome.callPlaced]);
    },
  );

  test(
    'no switch at all (user build): the normal flow places the call',
    () async {
      make();

      device.sos();
      await pumpEventQueue();

      expect(call.calls, hasLength(1));
      expect(device.acks, [SosOutcome.callPlaced]);
    },
  );

  test('the switch is read at every new SOS, not once', () async {
    final controller = make(devDryRun: () => devDry);

    device.sos();
    await pumpEventQueue();
    expect(call.calls, isEmpty);

    now = now.add(
      const Duration(seconds: 10),
    ); // outside the 3 s duplicate window
    devDry = false;
    device.sos();
    await pumpEventQueue();

    expect(call.calls, hasLength(1));
    expect(controller.stats.eventsReceived, 2);
  });

  test('stats count every SOS_EVENT, the ACKs and the last outcome', () async {
    final controller = make(devDryRun: () => devDry);

    expect(controller.stats.eventsReceived, 0);
    expect(controller.stats.lastEventAt, isNull);
    expect(controller.stats.lastAckOutcome, isNull);

    device.sos();
    await pumpEventQueue();
    now = now.add(const Duration(seconds: 1));
    device.sos(2); // retransmission 1 s later: same episode, answered again
    await pumpEventQueue();

    expect(controller.stats.eventsReceived, 2);
    expect(controller.stats.acksSent, 2);
    expect(controller.stats.lastAckOutcome, SosOutcome.failed);
    expect(controller.stats.lastEventAt, now);
    expect(controller.stats.lastAckAt, now);
    expect(call.calls, isEmpty);
  });
}
