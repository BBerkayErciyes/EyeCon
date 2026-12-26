import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/logging/event_logger.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/localization/app_language.dart';

import '../fakes/fakes.dart';

void main() {
  late FakeDeviceEvents device;
  late FakeEmergencyCall call;
  late FakeModePort mode;
  late FakeTts tts;
  late AnnouncementQueue queue;
  late InMemorySettingsRepository settings;
  late InMemoryEventLogRepository log;
  late SosController controller;
  late DateTime now;

  final verified = UserSettings(
    emergencyName: 'Ayşe',
    emergencyNumber: '+905551112233',
    emergencyVerifiedAt: DateTime(2026, 1, 1),
  );

  setUp(() {
    now = DateTime(2026, 5, 1, 12);
    device = FakeDeviceEvents();
    call = FakeEmergencyCall();
    mode = FakeModePort();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts, clock: () => now);
    settings = InMemorySettingsRepository(verified);
    log = InMemoryEventLogRepository();
    controller = SosController(
      events: device.sosEvents,
      device: device,
      call: call,
      settings: settings,
      announcements: queue,
      logger: EventLogger(log, clock: () => now),
      mode: mode,
      clock: () => now,
    )..start();
  });

  tearDown(() async {
    await controller.stop();
    await queue.dispose();
  });

  test('doğrulanmış kişi varsa onu arar, ACK = callPlaced', () async {
    device.sos();
    await pumpEventQueue();

    expect(call.calls, ['+905551112233']);
    expect(device.acks, [SosOutcome.callPlaced]);
    expect(mode.sosAckCount, 1);
    expect(tts.spoken.first, startsWith('SOS. Acil kişi aranıyor'));
  });

  test(
    'iOS yolu: awaitingUser döner, ACK = awaitingUser ve onay istenir',
    () async {
      call.result = SosOutcome.awaitingUser;

      device.sos();
      await pumpEventQueue();
      tts.finishCurrent();
      await pumpEventQueue();

      expect(device.acks, [SosOutcome.awaitingUser]);
      expect(tts.spoken.join(' '), contains('onaylayın'));
    },
  );

  test('Android izinsiz: çevirici denendi ama ACK = failed (2) ve izin '
      'duyurusu', () async {
    call.result = SosOutcome.awaitingUser;
    call.permissionGranted = false;

    device.sos();
    await pumpEventQueue();
    tts.finishCurrent();
    await pumpEventQueue();

    expect(call.calls, ['+905551112233']);
    expect(device.acks, [SosOutcome.failed]);
    expect(controller.status.phase, SosPhase.failed);
    expect(controller.status.failure, SosFailure.noCallPermission);
    expect(
      tts.spoken.join(' '),
      contains('SOS. Arama yapılamadı: arama izni yok.'),
    );
    expect(tts.spoken.join(' '), isNot(contains('onaylayın')));
  });

  test('izin varken eski davranış: callPlaced ve awaitingUser aynen', () async {
    call.permissionGranted = true;
    call.result = SosOutcome.callPlaced;

    device.sos();
    await pumpEventQueue();

    expect(device.acks, [SosOutcome.callPlaced]);
    expect(controller.status.phase, SosPhase.placed);
  });

  test('kişi tanımlı değilse aranmaz, ACK = failed', () async {
    await settings.save(const UserSettings());

    device.sos();
    await pumpEventQueue();

    expect(call.calls, isEmpty);
    expect(device.acks, [SosOutcome.failed]);
    expect(tts.spoken.first, contains('kayıtlı acil kişi yok'));
  });

  test('numara var ama doğrulanmamışsa aranmaz', () async {
    await settings.save(const UserSettings(emergencyNumber: '+905551112233'));

    device.sos();
    await pumpEventQueue();

    expect(call.calls, isEmpty);
    expect(device.acks, [SosOutcome.failed]);
  });

  test('arama başlatılamazsa ACK = failed', () async {
    call.result = SosOutcome.failed;

    device.sos();
    await pumpEventQueue();

    expect(device.acks, [SosOutcome.failed]);
  });

  test(
    'yeniden gönderimler ikinci arama başlatmaz (devam eden arama)',
    () async {
      call.gate = Completer<void>();

      device.sos(1);
      device.sos(2);
      device.sos(3);
      await pumpEventQueue();

      call.gate!.complete();
      await pumpEventQueue();

      expect(call.calls, hasLength(1));
      expect(device.acks, [SosOutcome.callPlaced]);
    },
  );

  test('pencere içindeki tekrar yalnızca son sonucu yeniden onaylar', () async {
    device.sos(1);
    await pumpEventQueue();

    now = now.add(const Duration(seconds: 2));
    device.sos(2);
    await pumpEventQueue();

    expect(call.calls, hasLength(1));
    expect(device.acks, [SosOutcome.callPlaced, SosOutcome.callPlaced]);
  });

  test('pencere sonrasındaki yeni SOS yeniden aranır', () async {
    device.sos(1);
    await pumpEventQueue();

    now = now.add(const Duration(seconds: 31));
    device.sos(1);
    await pumpEventQueue();

    expect(call.calls, hasLength(2));
  });

  test('olay günlüğüne sos kaydı yazılır', () async {
    device.sos(2);
    await pumpEventQueue();

    final entry = log.entries.single;

    expect(entry.type, EventType.sos);
    expect(entry.severity, EventSeverity.warning);
    expect(entry.payload, {'outcome': 'callPlaced', 'attempt': 2});
  });

  test('kişi yokken günlük kritik ve sebep içerir', () async {
    await settings.save(const UserSettings());

    device.sos();
    await pumpEventQueue();

    final entry = log.entries.single;

    expect(entry.severity, EventSeverity.critical);
    expect(entry.payload['reason'], 'no_verified_contact');
  });

  group('pending SOS (arrives right after a new connection)', () {
    late FakeConnection connection;
    late SosController linked;

    setUp(() async {
      await controller.stop();
      connection = FakeConnection()..state = DeviceConnectionState.listening;
      linked = SosController(
        events: device.sosEvents,
        device: device,
        call: call,
        settings: settings,
        announcements: queue,
        connection: connection,
        clock: () => now,
        pendingSpeechWait: const Duration(milliseconds: 100),
      )..start();
      connection.emit(DeviceConnectionState.connected);
      await pumpEventQueue();
    });

    tearDown(() => linked.stop());

    for (final (language, sentence) in [
      (AppLanguage.tr, 'Bekleyen SOS. Acil kişi aranıyor: Ayşe.'),
      (AppLanguage.en, 'Pending SOS. Calling the emergency contact: Ayşe.'),
    ]) {
      test('announced first, then the call (${language.name})', () async {
        L10n.current = language;
        addTearDown(() => L10n.current = AppLanguage.tr);

        device.sos();
        await pumpEventQueue();

        expect(tts.spoken, [sentence]);
        expect(call.calls, isEmpty, reason: 'still being spoken');

        tts.finishCurrent();
        await pumpEventQueue();

        expect(call.calls, hasLength(1));
      });
    }

    test('speech that never ends does not block the call', () async {
      device.sos();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(call.calls, hasLength(1));
    });

    test('a hold made on an established link is not pending', () async {
      now = now.add(const Duration(seconds: 3));

      device.sos();
      await pumpEventQueue();

      expect(tts.spoken.first, 'SOS. Acil kişi aranıyor: Ayşe.');
      expect(call.calls, hasLength(1), reason: 'no waiting for speech');
    });
  });
}
