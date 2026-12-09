import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/buttons/button_action_controller.dart';
import 'package:mobile_app/application/logging/event_logger.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

import '../fakes/fakes.dart';

void main() {
  late FakeDeviceEvents device;
  late FakeModePort mode;
  late FakeTts tts;
  late AnnouncementQueue queue;
  late InMemoryEventLogRepository log;
  late ButtonActionController controller;
  late int recognised;
  late int textReads;
  late int cancels;
  late bool reading;
  Completer<void>? recogniseGate;

  setUp(() {
    device = FakeDeviceEvents();
    mode = FakeModePort();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts);
    log = InMemoryEventLogRepository();
    recognised = 0;
    textReads = 0;
    cancels = 0;
    reading = false;
    recogniseGate = null;

    controller = ButtonActionController(
      buttons: device.buttons,
      mode: mode,
      announcements: queue,
      logger: EventLogger(log),
      onRecognise: () async {
        recognised++;
        await recogniseGate?.future;
      },
      onReadText: () async => textReads++,
      isReadingActive: () => reading,
      onCancelRead: () => cancels++,
    )..start();
  });

  tearDown(() async {
    await controller.stop();
    await queue.dispose();
  });

  test('tek basış tanıma başlatır', () async {
    device.press(ButtonGesture.single);
    await pumpEventQueue();

    expect(recognised, 1);
    expect(textReads, 0);
    expect(mode.cycleCount, 0);
  });

  test('çift basış metin okumayı başlatır', () async {
    device.press(ButtonGesture.double);
    await pumpEventQueue();

    expect(textReads, 1);
    expect(recognised, 0);
  });

  test(
    'okuma sürerken ikinci çift basış iptal eder, yenisini başlatmaz',
    () async {
      reading = true;
      device.press(ButtonGesture.double);
      await pumpEventQueue();

      expect(cancels, 1);
      expect(textReads, 0);
      expect(tts.spoken, isEmpty, reason: 'iptal sessiz');
    },
  );

  test('okuma yokken çift basış iptal etmez', () async {
    device.press(ButtonGesture.double);
    await pumpEventQueue();

    expect(cancels, 0);
    expect(textReads, 1);
  });

  test('üçlü basış modu döngüler', () async {
    device.press(ButtonGesture.triple);
    await pumpEventQueue();

    expect(mode.cycleCount, 1);
    expect(recognised, 0);
    expect(textReads, 0);
  });

  test('mod değiştirilemezse (reddedildi) kullanıcı bilgilendirilir', () async {
    mode.cycleResult = null;

    device.press(ButtonGesture.triple);
    await pumpEventQueue();

    expect(tts.spoken, ['Mod şu anda değiştirilemez.']);
  });

  test('uyandıran basış hareket sayılmaz', () async {
    mode.wake = true;

    device.press(ButtonGesture.single);
    device.press(ButtonGesture.triple);
    await pumpEventQueue();

    expect(recognised, 0);
    expect(mode.cycleCount, 0);
  });

  test(
    'gözlük etkin değilken tek/çift basış reddedilir, üçlü çalışır',
    () async {
      mode.state = const ModeState(power: PowerState.grace);

      device.press(ButtonGesture.single);
      device.press(ButtonGesture.double);
      await pumpEventQueue();

      expect(recognised, 0);
      expect(textReads, 0);
      expect(tts.spoken, ['Gözlük bağlı değil.']);

      device.press(ButtonGesture.triple);
      await pumpEventQueue();

      expect(mode.cycleCount, 1);
    },
  );

  test('aynı eylem sürerken gelen tekrar basış yok sayılır', () async {
    recogniseGate = Completer<void>();

    device.press(ButtonGesture.single);
    device.press(ButtonGesture.single);
    await pumpEventQueue();

    expect(recognised, 1);

    recogniseGate!.complete();
    await pumpEventQueue();

    device.press(ButtonGesture.single);
    await pumpEventQueue();

    expect(recognised, 2);
  });

  test('eylem hata atarsa sesli bildirilir ve sonraki basış çalışır', () async {
    var fail = true;
    await controller.stop();
    controller = ButtonActionController(
      buttons: device.buttons,
      mode: mode,
      announcements: queue,
      onRecognise: () async {
        if (fail) throw StateError('x');
        recognised++;
      },
      onReadText: () async {},
    )..start();

    device.press(ButtonGesture.single);
    await pumpEventQueue();

    expect(tts.spoken, ['İşlem başarısız oldu.']);

    fail = false;
    device.press(ButtonGesture.single);
    await pumpEventQueue();

    expect(recognised, 1);
  });

  test('her basış olay günlüğüne yazılır', () async {
    device.press(ButtonGesture.double);
    await pumpEventQueue();

    final entry = log.entries.single;

    expect(entry.type, EventType.button);
    expect(entry.payload['gesture'], 'double');
  });
}
