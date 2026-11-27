import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/assistant/reconnect_guidance.dart';
import 'package:mobile_app/domain/entities/announcement.dart';

class _Spoken {
  final String key;
  final String text;
  final AnnouncementPriority priority;

  _Spoken(this.key, this.text, this.priority);
}

void main() {
  late List<_Spoken> spoken;
  late ReconnectGuidance guidance;

  void say(
    String key,
    String text,
    AnnouncementPriority priority, {
    bool interruptible = false,
  }) => spoken.add(_Spoken(key, text, priority));

  setUp(() {
    spoken = [];
    guidance = ReconnectGuidance(say: say);
  });

  tearDown(() => guidance.reset());

  test('one failed attempt says nothing', () {
    fakeAsync((async) {
      guidance.onJoinFailureStreak(1);
      async.elapse(const Duration(minutes: 2));

      expect(spoken, isEmpty);
    });
  });

  test('the second failed attempt says the sentence once, critical', () {
    fakeAsync((async) {
      guidance.onJoinFailureStreak(1);
      guidance.onJoinFailureStreak(2);

      expect(spoken, hasLength(1));
      expect(spoken.single.text, 'Gözlüğe bağlanılamıyor. Gözlüğü açın.');
      expect(spoken.single.priority, AnnouncementPriority.critical);
    });
  });

  test('further failures do not add sentences on their own', () {
    fakeAsync((async) {
      for (var i = 1; i <= 6; i++) {
        guidance.onJoinFailureStreak(i);
      }

      expect(spoken, hasLength(1));
    });
  });

  test('repeats every 60 s, at most 5 times, then stays silent', () {
    fakeAsync((async) {
      guidance.onJoinFailureStreak(2);
      expect(spoken, hasLength(1));

      async.elapse(const Duration(seconds: 59));
      expect(spoken, hasLength(1));

      async.elapse(const Duration(seconds: 1));
      expect(spoken, hasLength(2));

      async.elapse(const Duration(minutes: 4));
      expect(spoken, hasLength(6), reason: 'first + 5 repeats');

      async.elapse(const Duration(minutes: 30));
      expect(spoken, hasLength(6));
      expect(guidance.gaveUp, isTrue);
    });
  });

  test(
    'the repeats use a key that differs per round, so the queue keeps them',
    () {
      fakeAsync((async) {
        guidance.onJoinFailureStreak(2);
        async.elapse(const Duration(minutes: 3));

        expect(spoken.map((s) => s.key).toSet(), hasLength(spoken.length));
      });
    },
  );

  test('a recovery (streak 0) stops the repeats and resets the round', () {
    fakeAsync((async) {
      guidance.onJoinFailureStreak(2);
      async.elapse(const Duration(seconds: 61));
      expect(spoken, hasLength(2));

      guidance.onJoinFailureStreak(0);
      async.elapse(const Duration(minutes: 10));
      expect(spoken, hasLength(2));
      expect(guidance.gaveUp, isFalse);

      // A later outage starts from the beginning.
      guidance.onJoinFailureStreak(2);
      expect(spoken, hasLength(3));
    });
  });

  test('reset cancels pending repeats', () {
    fakeAsync((async) {
      guidance.onJoinFailureStreak(2);
      guidance.reset();
      async.elapse(const Duration(minutes: 10));

      expect(spoken, hasLength(1));
    });
  });

  test('onSpoke is told when the first sentence is said', () {
    fakeAsync((async) {
      var told = 0;
      final g = ReconnectGuidance(say: say, onFirstSentence: () => told++);

      g.onJoinFailureStreak(2);
      async.elapse(const Duration(minutes: 3));

      expect(told, 1, reason: 'once per outage, not per repeat');
      g.reset();
    });
  });

  test('the sentence never promises that the glasses are fine', () {
    fakeAsync((async) {
      guidance.onJoinFailureStreak(2);

      final text = spoken.single.text.toLowerCase();

      expect(text, isNot(contains('güvenli')));
      expect(text, isNot(contains('sorun yok')));
    });
  });
}
