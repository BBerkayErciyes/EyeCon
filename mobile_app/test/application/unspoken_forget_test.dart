import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/application/pipeline/obstacle_reporter.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_policy.dart';

import '../fakes/fakes.dart';

/// The policy marks an obstacle as announced when it selects it; the queue may
/// still never speak it (cooldown, stale, dropPending). Every such case must make
/// the reporter forget that side.
FusedObstacle _left(String className, {int mm = 800}) => FusedObstacle(
  direction: Direction.left,
  level: ThreatLevel.warning,
  source: ObstacleSource.fused,
  className: className,
  distanceMm: mm,
);

void main() {
  var now = DateTime(2026, 11, 8, 12);
  late StreamController<ObstacleReport> reports;
  late FakeTts tts;
  late AnnouncementQueue queue;
  late ObstacleReporter reporter;

  setUp(() {
    now = DateTime(2026, 11, 8, 12);
    reports = StreamController<ObstacleReport>.broadcast();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts, clock: () => now);
  });

  tearDown(() async {
    await reporter.stop();
    await reports.close();
  });

  ObstacleReporter build(ObstacleAnnouncementPolicy policy) =>
      reporter = ObstacleReporter(
        reports: reports.stream,
        haptic: FakeHaptic(),
        announcements: queue,
        announcementPolicy: policy,
        clock: () => now,
      )..start();

  Future<void> push(FusedObstacle obstacle) async {
    reports.add(
      ObstacleReport(
        kind: ReportKind.vision,
        obstacles: [obstacle],
        frameSequence: 1,
      ),
    );
    await pumpEventQueue();
    tts.finishCurrent();
    await pumpEventQueue();
  }

  void advance(int ms) => now = now.add(Duration(milliseconds: ms));

  test(
    'class change swallowed by the 4 s queue cooldown is spoken after the cooldown',
    () async {
      // 1 s class interval (shorter than the 4 s cooldown) to reach the cooldown.
      build(
        ObstacleAnnouncementPolicy(
          classChangeInterval: const Duration(seconds: 1),
        ),
      );

      await push(_left('chair'));
      advance(1500);
      await push(_left('person'));
      expect(tts.spoken, [
        'Solda sandalye, 80 santim',
        'Solda insan, 80 santim',
      ]);

      // Back to chair 3 s after "sandalye" was queued: the cooldown swallows it.
      advance(1500);
      await push(_left('chair'));
      expect(queue.suppressedByCooldown, 1);
      expect(tts.spoken, hasLength(2));

      // Before the fix the policy believed "sandalye" was spoken and stayed silent
      // until the 10 s repeat. Now it forgets and retries; after the cooldown it speaks.
      for (var i = 0; i < 6; i++) {
        advance(200);
        await push(_left('chair'));
      }

      expect(tts.spoken, hasLength(3));
      expect(tts.spoken.last, 'Solda sandalye, 80 santim');
      expect(
        now.difference(DateTime(2026, 11, 8, 12)).inMilliseconds,
        lessThan(10000),
      );
    },
  );

  test(
    'stale drop (existing path): the side is forgotten and spoken on the next report',
    () async {
      build(ObstacleAnnouncementPolicy());

      final right = FusedObstacle(
        direction: Direction.right,
        level: ThreatLevel.warning,
        source: ObstacleSource.tofOnly,
        distanceMm: 800,
      );

      reports.add(
        ObstacleReport(
          kind: ReportKind.vision,
          obstacles: [_left('chair'), right],
          frameSequence: 1,
        ),
      );
      await pumpEventQueue();
      expect(queue.pendingCount, 1);

      advance(3200);
      tts.finishCurrent();
      await pumpEventQueue();
      expect(queue.droppedStale, 1);

      reports.add(
        ObstacleReport(
          kind: ReportKind.vision,
          obstacles: [_left('chair'), right],
          frameSequence: 2,
        ),
      );
      await pumpEventQueue();

      expect(tts.spoken.last, 'Sağda engel, 80 santim');
    },
  );

  test(
    'queue: an item removed by dropPending leaves no cooldown record and is reported',
    () async {
      final dropped = <Announcement>[];
      queue.dropped.listen(dropped.add);
      reporter = ObstacleReporter(
        reports: reports.stream,
        haptic: FakeHaptic(),
        announcements: queue,
      );

      const first = Announcement(
        key: 'a',
        text: 'first',
        priority: AnnouncementPriority.high,
      );
      const waiting = Announcement(
        key: 'b',
        text: 'waiting',
        priority: AnnouncementPriority.high,
      );

      queue.enqueue(first);
      queue.enqueue(waiting);
      await pumpEventQueue();
      expect(queue.dropPending((a) => false), 1);
      await pumpEventQueue();
      expect(dropped.map((a) => a.key), ['b']);

      tts.finishCurrent();
      await pumpEventQueue();

      advance(500);
      queue.enqueue(waiting);
      await pumpEventQueue();

      expect(tts.spoken, [
        'first',
        'waiting',
      ], reason: 'no cooldown for the never-spoken "b"');
    },
  );
}
