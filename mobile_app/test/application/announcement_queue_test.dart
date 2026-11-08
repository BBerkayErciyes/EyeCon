import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/domain/entities/announcement.dart';

import '../fakes/fakes.dart';

Announcement _say(
  String key,
  String text, [
  AnnouncementPriority priority = AnnouncementPriority.normal,
]) {
  return Announcement(key: key, text: text, priority: priority);
}

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late FakeTts tts;
  late AnnouncementQueue queue;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    tts = FakeTts();
    queue = AnnouncementQueue(
      tts: tts,
      cooldown: const Duration(seconds: 4),
      maxAge: const Duration(seconds: 3),
      clock: () => now,
    );
  });

  test('ilk mesaj hemen okunur', () {
    queue.enqueue(_say('a', 'merhaba'));

    expect(tts.spoken, ['merhaba']);
    expect(queue.isSpeaking, isTrue);
  });

  test(
    'bekleyenler öncelik sırasına göre, eşitlikte geliş sırasına göre okunur',
    () async {
      queue.enqueue(_say('first', 'ilk'));
      queue
        ..enqueue(_say('low', 'düşük', AnnouncementPriority.low))
        ..enqueue(_say('n1', 'normal 1'))
        ..enqueue(_say('high', 'yüksek', AnnouncementPriority.high))
        ..enqueue(_say('n2', 'normal 2'));

      for (var i = 0; i < 5; i++) {
        tts.finishCurrent();
        await pumpEventQueue();
      }

      expect(tts.spoken, ['ilk', 'yüksek', 'normal 1', 'normal 2', 'düşük']);
    },
  );

  test('kritik mesaj konuşan mesajı keser ve hemen okunur', () async {
    queue.enqueue(_say('n', 'normal'));
    queue.enqueue(_say('c', 'dur!', AnnouncementPriority.critical));
    await pumpEventQueue();

    expect(tts.stopCount, 1);
    expect(tts.spoken, ['normal', 'dur!']);
  });

  test(
    'kesilebilir sistem mesajı, engel uyarısı gelince hemen kesilir',
    () async {
      queue.enqueue(
        const Announcement(key: 'sys', text: 'hazır', interruptible: true),
      );
      queue.enqueue(_say('left:chair', 'Solda sandalye'));
      await pumpEventQueue();

      expect(tts.stopCount, 1);
      expect(tts.spoken, ['hazır', 'Solda sandalye']);
    },
  );

  test('kesilebilir mesaj başka bir kesilebilir mesajı kesmez', () async {
    queue.enqueue(
      const Announcement(key: 'a', text: 'bir', interruptible: true),
    );
    queue.enqueue(
      const Announcement(key: 'b', text: 'iki', interruptible: true),
    );
    await pumpEventQueue();

    expect(tts.stopCount, 0);
    expect(tts.spoken, ['bir']);
  });

  test('normal mesaj normal mesajı kesmez', () async {
    queue.enqueue(_say('a', 'bir'));
    queue.enqueue(_say('b', 'iki'));
    await pumpEventQueue();

    expect(tts.stopCount, 0);
  });

  test('kritik mesaj başka bir kritik mesajı kesmez, sıraya girer', () async {
    queue.enqueue(_say('c1', 'kritik 1', AnnouncementPriority.critical));
    queue.enqueue(_say('c2', 'kritik 2', AnnouncementPriority.critical));
    await pumpEventQueue();

    expect(tts.stopCount, 0);
    expect(tts.spoken, ['kritik 1']);

    tts.finishCurrent();
    await pumpEventQueue();

    expect(tts.spoken, ['kritik 1', 'kritik 2']);
  });

  test('cooldown: aynı anahtar süre dolana kadar tekrar edilmez', () async {
    queue.enqueue(_say('left:chair', 'solda sandalye'));
    tts.finishCurrent();
    await pumpEventQueue();

    now = now.add(const Duration(seconds: 2));
    queue.enqueue(_say('left:chair', 'solda sandalye'));

    expect(tts.spoken, hasLength(1));
    expect(queue.suppressedByCooldown, 1);

    now = now.add(const Duration(seconds: 3));
    queue.enqueue(_say('left:chair', 'solda sandalye'));

    expect(tts.spoken, hasLength(2));
  });

  test('artan öncelik cooldown\'u aşar (uyarıdan tehlikeye)', () async {
    queue.enqueue(_say('left:chair', 'dikkat', AnnouncementPriority.high));
    tts.finishCurrent();
    await pumpEventQueue();

    now = now.add(const Duration(seconds: 1));
    queue.enqueue(_say('left:chair', 'dur!', AnnouncementPriority.critical));

    expect(tts.spoken, ['dikkat', 'dur!']);
    expect(queue.suppressedByCooldown, 0);
  });

  test('kuyrukta bayatlayan mesaj atılır', () async {
    queue.enqueue(_say('a', 'uzun mesaj'));
    queue.enqueue(_say('b', 'bayatlayacak'));

    now = now.add(const Duration(seconds: 4));
    tts.finishCurrent();
    await pumpEventQueue();

    expect(tts.spoken, ['uzun mesaj']);
    expect(queue.droppedStale, 1);
    expect(queue.pendingCount, 0);
  });

  test('bekleyen aynı anahtarlı mesajın yerine yenisi geçer', () async {
    queue.enqueue(_say('busy', 'meşgul'));
    queue.enqueue(_say('left:person', 'solda insan, iki metre'));

    now = now.add(const Duration(seconds: 1));
    queue.enqueue(
      _say('left:person', 'solda insan, bir metre', AnnouncementPriority.high),
    );

    expect(queue.pendingCount, 1);

    tts.finishCurrent();
    await pumpEventQueue();

    expect(tts.spoken, ['meşgul', 'solda insan, bir metre']);
  });

  test('TTS hatası kuyruğu durdurmaz', () async {
    final failing = _FailingOnceTts();
    final q = AnnouncementQueue(tts: failing, clock: () => now);

    q.enqueue(_say('a', 'bozuk'));
    q.enqueue(_say('b', 'sağlam'));
    await pumpEventQueue();

    expect(failing.spoken, ['bozuk', 'sağlam']);
  });

  test(
    'started akışı her konuşma komutunda mesajı ve zamanı yayınlar',
    () async {
      final events = <({Announcement announcement, DateTime at})>[];
      queue.started.listen(events.add);

      final trigger = now.subtract(const Duration(milliseconds: 300));

      queue.enqueue(Announcement(key: 'a', text: 'bir', triggeredAt: trigger));
      await pumpEventQueue();

      expect(events.single.announcement.text, 'bir');
      expect(events.single.at, now);
      expect(
        events.single.at.difference(events.single.announcement.triggeredAt!),
        const Duration(milliseconds: 300),
      );
    },
  );

  test(
    'whenIdle: boştayken hemen, doluyken konuşma bitince tamamlanır',
    () async {
      await queue.whenIdle;

      queue.enqueue(_say('a', 'bir'));
      queue.enqueue(_say('b', 'iki'));

      var idle = false;
      queue.whenIdle.then((_) => idle = true);

      await pumpEventQueue();
      expect(idle, isFalse);

      tts.finishCurrent();
      await pumpEventQueue();
      expect(idle, isFalse);

      tts.finishCurrent();
      await pumpEventQueue();
      expect(idle, isTrue);
    },
  );

  test('resetCounters sayaçları sıfırlar', () async {
    queue.enqueue(_say('a', 'bir'));
    queue.enqueue(_say('a', 'bir'));

    expect(queue.suppressedByCooldown, 1);

    queue.resetCounters();

    expect(queue.suppressedByCooldown, 0);
    expect(queue.droppedStale, 0);
  });

  test(
    'clear bekleyenleri ve cooldown kayıtlarını siler, kuyruk yeniden kullanılır',
    () async {
      queue.enqueue(_say('a', 'bir'));
      queue.enqueue(_say('b', 'iki'));

      await queue.clear();
      await pumpEventQueue();

      expect(queue.pendingCount, 0);
      expect(tts.stopCount, 1);

      queue.enqueue(_say('a', 'bir'));

      expect(tts.spoken, ['bir', 'bir']);
    },
  );

  test('dispose bekleyenleri siler ve konuşmayı durdurur', () async {
    queue.enqueue(_say('a', 'bir'));
    queue.enqueue(_say('b', 'iki'));

    await queue.dispose();
    await pumpEventQueue();

    expect(queue.pendingCount, 0);
    expect(tts.stopCount, 1);
    expect(tts.spoken, ['bir']);

    queue.enqueue(_say('c', 'üç'));

    expect(tts.spoken, ['bir']);
  });

  group('okuma (exclusive) ve Danger (urgent)', () {
    const reading = Announcement(
      key: 'ocr',
      text: 'uzun okuma',
      priority: AnnouncementPriority.critical,
      exclusive: true,
    );

    test(
      'exclusive okuma, bekleme süresi dolsa da bayat sayılıp atılmaz',
      () async {
        queue.enqueue(_say('busy', 'meşgul', AnnouncementPriority.critical));
        queue.enqueue(reading);

        now = now.add(const Duration(seconds: 10));
        tts.finishCurrent();
        await pumpEventQueue();

        expect(tts.spoken, ['meşgul', 'uzun okuma']);
        expect(queue.droppedStale, 0);
      },
    );

    test('okumayı normal kritik mesaj kesmez', () async {
      queue.enqueue(reading);
      queue.enqueue(_say('mode', 'mod değişti', AnnouncementPriority.critical));

      expect(tts.stopCount, 0);
      expect(tts.spoken, ['uzun okuma']);
    });

    test(
      'okumayı yalnızca urgent (Danger) keser ve interrupted yayınlanır',
      () async {
        final cut = <String>[];

        queue.interrupted.listen((a) => cut.add(a.key));
        queue.enqueue(reading);
        queue.enqueue(
          const Announcement(
            key: 'danger',
            text: 'Dikkat! Önde sandalye',
            priority: AnnouncementPriority.critical,
            urgent: true,
          ),
        );
        await pumpEventQueue();

        expect(tts.stopCount, 1);
        expect(cut, ['ocr']);
        expect(tts.spoken, ['uzun okuma', 'Dikkat! Önde sandalye']);
      },
    );

    test('dropPending: eşleşmeyen bekleyenler silinir, konuşan kalır', () {
      queue.enqueue(_say('speaking', 'konuşan'));
      queue.enqueue(_say('old', 'eski engel'));
      queue.enqueue(const Announcement(key: 'd', text: 'd', urgent: true));

      final dropped = queue.dropPending((a) => a.urgent || a.exclusive);

      expect(dropped, 1);
      expect(queue.pendingCount, 1);
    });
  });
}

class _FailingOnceTts extends FakeTts {
  bool _failed = false;

  @override
  Future<void> speak(String text) {
    if (!_failed) {
      _failed = true;
      spoken.add(text);
      return Future.error(StateError('motor hatası'));
    }

    final future = super.speak(text);
    finishCurrent();

    return future;
  }
}
