import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

import '../fakes/fakes.dart';

/// SosController's read-only status (for the SOS card). The call rule, the
/// duplicate rule and the ACKs are covered by sos_controller_test and
/// sos_idempotency_test; here we only check that the status follows them.
void main() {
  late FakeDeviceEvents device;
  late FakeEmergencyCall call;
  late FakeTts tts;
  late AnnouncementQueue queue;
  late List<SosStatus> seen;
  late DateTime now;

  final confirmed = UserSettings(
    emergencyName: 'Ayşe',
    emergencyNumber: '+905551112233',
    emergencyVerifiedAt: DateTime(2026, 1, 1),
  );

  SosController make({UserSettings? settings, bool dryRun = false}) {
    final controller = SosController(
      events: device.sosEvents,
      device: device,
      call: call,
      settings: InMemorySettingsRepository(settings ?? confirmed),
      announcements: queue,
      dryRun: dryRun,
      clock: () => now,
    )..start();
    controller.statuses.listen(seen.add);
    addTearDown(controller.stop);

    return controller;
  }

  setUp(() {
    device = FakeDeviceEvents();
    call = FakeEmergencyCall();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts);
    seen = [];
    now = DateTime(2026, 5, 1, 12);
  });

  tearDown(() => queue.dispose());

  List<SosPhase> phases() => seen.map((s) => s.phase).toList();

  test('başlangıçta idle, olay yokken yayın yok', () async {
    final controller = make();
    await pumpEventQueue();

    expect(controller.status.phase, SosPhase.idle);
    expect(controller.status.episode, 0);
    expect(seen, isEmpty);
  });

  test(
    'arama başlatıldı: alındı -> aranıyor -> arandı; kişi adı taşınır',
    () async {
      final controller = make();

      device.sos();
      await pumpEventQueue();

      expect(phases(), [SosPhase.received, SosPhase.calling, SosPhase.placed]);
      expect(seen.map((s) => s.episode).toSet(), {1});
      expect(seen.last.contactName, 'Ayşe');
      expect(seen.last.failure, isNull);
      expect(controller.status.isFinal, isTrue);
      // ACK değişmedi.
      expect(device.acks, [SosOutcome.callPlaced]);
    },
  );

  test('aranıyor durumu arama sürerken görünür', () async {
    call.gate = Completer<void>();
    final controller = make();

    device.sos();
    await pumpEventQueue();

    expect(controller.status.phase, SosPhase.calling);
    expect(device.acks, isEmpty, reason: 'ACK arama sonucuyla gider');

    call.gate!.complete();
    await pumpEventQueue();

    expect(controller.status.phase, SosPhase.placed);
    expect(device.acks, [SosOutcome.callPlaced]);
  });

  test('onaylanmış kişi yok: başarısız (noContact), arama yok', () async {
    make(settings: const UserSettings());

    device.sos();
    await pumpEventQueue();

    expect(phases(), [SosPhase.received, SosPhase.failed]);
    expect(seen.last.failure, SosFailure.noContact);
    expect(call.calls, isEmpty);
    expect(device.acks, [SosOutcome.failed]);
  });

  test('arama yapılamadı: başarısız (callFailed)', () async {
    call.result = SosOutcome.failed;
    make();

    device.sos();
    await pumpEventQueue();

    expect(phases().last, SosPhase.failed);
    expect(seen.last.failure, SosFailure.callFailed);
    expect(seen.last.contactName, 'Ayşe');
  });

  test('iOS: onay bekleniyor', () async {
    call.result = SosOutcome.awaitingUser;
    make();

    device.sos();
    await pumpEventQueue();

    expect(phases().last, SosPhase.awaitingUser);
    expect(device.acks, [SosOutcome.awaitingUser]);
  });

  test('deneme modu: dryRun işaretli, kişi denetimi yok', () async {
    make(settings: const UserSettings(), dryRun: true);

    device.sos();
    await pumpEventQueue();

    expect(phases(), [SosPhase.received, SosPhase.calling, SosPhase.placed]);
    expect(seen.every((s) => s.dryRun || s.phase == SosPhase.received), isTrue);
    expect(device.acks, [SosOutcome.callPlaced]);
  });

  test('yinelenen SOS_EVENT yeni durum yaymaz; yeni SOS yeni bölüm', () async {
    final controller = make();

    device.sos();
    await pumpEventQueue();
    device.sos(2); // ACK'ten hemen sonra: yinelenen
    await pumpEventQueue();

    expect(phases(), [SosPhase.received, SosPhase.calling, SosPhase.placed]);
    expect(device.acks, [SosOutcome.callPlaced, SosOutcome.callPlaced]);

    now = now.add(const Duration(seconds: 4)); // 3 sn penceresi geçti
    device.sos();
    await pumpEventQueue();

    expect(controller.status.episode, 2);
    expect(phases().length, 6);
    expect(call.calls, hasLength(2));
  });
}
