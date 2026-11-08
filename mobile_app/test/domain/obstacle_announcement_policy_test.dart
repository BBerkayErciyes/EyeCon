import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_policy.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

/// Drives the real fusion evaluator and the policy with a fake clock, the way the
/// pipeline does for a 10 fps stream with a ToF reading per side.
class _Rig {
  final policy = ObstacleAnnouncementPolicy();
  final evaluator = SensorFusionEvaluator();
  DateTime now = DateTime(2026, 1, 1, 12);

  /// (elapsed ms, direction, level) of every announcement.
  final List<(int, Direction, ThreatLevel)> announced = [];
  final DateTime start = DateTime(2026, 1, 1, 12);

  /// Distance in mm, or null for "no reading" (out of range).
  void step({int? left, int? right, bool busy = false}) {
    DistanceReading? reading(TofSide side, int? mm) => DistanceReading(
      side: side,
      status: mm == null ? RangeStatus.outOfRange : RangeStatus.valid,
      distanceMm: mm,
      timestamp: now,
    );

    final obstacles = evaluator.evaluate(
      now: now,
      left: reading(TofSide.left, left),
      right: reading(TofSide.right, right),
    );

    for (final o in policy.select(obstacles, now, busy: busy)) {
      announced.add((
        now.difference(start).inMilliseconds,
        o.direction,
        o.level,
      ));
    }
  }

  /// Repeats [step] every 100 ms for [seconds].
  void run(double seconds, {int? left, int? right, bool busy = false}) {
    for (var i = 0; i < (seconds * 10).round(); i++) {
      now = now.add(const Duration(milliseconds: 100));
      step(left: left, right: right, busy: busy);
    }
  }

  List<ThreatLevel> levels(Direction d) => [
    for (final a in announced)
      if (a.$2 == d) a.$3,
  ];
}

void main() {
  test('the proposed repeat interval is 10 s', () {
    expect(kObstacleRepeatInterval, const Duration(seconds: 10));
  });

  test(
    'constant 1500 mm for 60 s: one announcement in the first 10 s, then at most one per interval',
    () {
      final rig = _Rig()..run(60, left: 1500);

      final maxCount = (60 / kObstacleRepeatInterval.inSeconds).ceil();

      expect(rig.announced.where((a) => a.$1 <= 10000).length, 1);
      expect(rig.announced.length, lessThanOrEqualTo(maxCount));
      expect(
        rig.announced.length,
        greaterThan(1),
        reason: 'a persistent obstacle is still repeated',
      );

      for (var i = 1; i < rig.announced.length; i++) {
        expect(
          rig.announced[i].$1 - rig.announced[i - 1].$1,
          greaterThanOrEqualTo(kObstacleRepeatInterval.inMilliseconds),
        );
      }
    },
  );

  test('approach 1500 -> 800 -> 400: every band crossing announces once', () {
    final rig = _Rig()
      ..run(3, left: 1500)
      ..run(3, left: 800)
      ..run(3, left: 400);

    expect(rig.levels(Direction.left), [
      ThreatLevel.info,
      ThreatLevel.warning,
      ThreatLevel.danger,
    ]);
  });

  test('jitter around a threshold does not repeat the announcement', () {
    final rig = _Rig()
      ..run(2, left: 1500)
      ..run(1, left: 990);

    final before = rig.announced.length;

    // 1010 <-> 990 around the 1000 mm boundary, then 510 <-> 490 around 500 mm.
    for (var i = 0; i < 20; i++) {
      rig.run(0.1, left: i.isEven ? 1010 : 990);
    }

    expect(
      rig.announced.length,
      before,
      reason: 'still the warning band, hysteresis holds it',
    );
    expect(rig.levels(Direction.left), [ThreatLevel.info, ThreatLevel.warning]);

    rig.run(0.5, left: 490);
    final inDanger = rig.announced.length;
    for (var i = 0; i < 20; i++) {
      rig.run(0.1, left: i.isEven ? 510 : 490);
    }

    expect(
      rig.announced.length,
      inDanger,
      reason: 'danger band holds until 600 mm',
    );
    expect(rig.levels(Direction.left).last, ThreatLevel.danger);
  });

  test('moving away is silent, coming closer again announces', () {
    final rig = _Rig()
      ..run(2, left: 400)
      ..run(2, left: 1200)
      ..run(2, left: 400);

    expect(rig.levels(Direction.left), [
      ThreatLevel.danger,
      ThreatLevel.danger,
    ]);
  });

  test('left then right: both announce, and neither repeats the other', () {
    final rig = _Rig()
      ..run(2, left: 1500)
      ..run(2, left: 1500, right: 1500);

    expect(rig.levels(Direction.left), [ThreatLevel.info]);
    expect(rig.levels(Direction.right), [ThreatLevel.info]);
  });

  test(
    'obstacle -> none -> obstacle announces again; a blink shorter than the hold does not',
    () {
      final rig = _Rig()
        ..run(2, left: 1500)
        ..run(0.5, left: null) // blink
        ..run(2, left: 1500);

      expect(rig.levels(Direction.left), [ThreatLevel.info]);

      rig
        ..run(2, left: null) // clear for longer than kObstacleClearHold
        ..run(2, left: 1500);

      expect(rig.levels(Direction.left), [ThreatLevel.info, ThreatLevel.info]);
      expect(
        rig.announced.last.$1,
        lessThan(kObstacleRepeatInterval.inMilliseconds),
        reason:
            'announced because it was clear, not because the interval passed',
      );
    },
  );

  test('observe() lets reports that are never spoken clear the track', () {
    final policy = ObstacleAnnouncementPolicy();
    final t0 = DateTime(2026, 1, 1);
    const obstacle = FusedObstacle(
      direction: Direction.left,
      level: ThreatLevel.info,
      source: ObstacleSource.tofOnly,
      distanceMm: 1500,
    );

    expect(policy.select([obstacle], t0, busy: false), hasLength(1));

    policy
      ..observe(const [], t0.add(const Duration(seconds: 1)))
      ..observe(const [], t0.add(const Duration(seconds: 3)));

    expect(
      policy.select(
        [obstacle],
        t0.add(const Duration(seconds: 4)),
        busy: false,
      ),
      hasLength(1),
    );
  });

  test(
    'busy: non-danger is dropped and not marked as spoken; it goes out once the engine is free',
    () {
      final rig = _Rig()..run(2, left: 1500, busy: true);
      expect(rig.announced, isEmpty);

      // The very next report after the engine became free is announced: nothing was queued.
      rig.run(0.1, left: 1500);
      expect(rig.levels(Direction.left), [ThreatLevel.info]);
    },
  );

  test('busy: Danger still passes', () {
    final rig = _Rig()
      ..run(0.3, left: 1500)
      ..run(1, left: 400, busy: true);

    expect(rig.levels(Direction.left).last, ThreatLevel.danger);
  });

  test('limit caps the number of announcements per report', () {
    final policy = ObstacleAnnouncementPolicy();
    final t0 = DateTime(2026, 1, 1);
    const left = FusedObstacle(
      direction: Direction.left,
      level: ThreatLevel.danger,
      source: ObstacleSource.tofOnly,
    );
    const right = FusedObstacle(
      direction: Direction.right,
      level: ThreatLevel.danger,
      source: ObstacleSource.tofOnly,
    );

    expect(policy.select([left, right], t0, busy: false, limit: 1), [left]);
    expect(
      policy.select([left, right], t0, busy: false, limit: 1),
      [right],
      reason: 'the capped one was not marked as spoken',
    );
  });
}
