import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/application/pipeline/obstacle_reporter.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_policy.dart';

import '../fakes/fakes.dart';

FusedObstacle _obstacle(Direction d, ThreatLevel level, int mm) =>
    FusedObstacle(
      direction: d,
      level: level,
      source: ObstacleSource.tofOnly,
      distanceMm: mm,
    );

ObstacleReport _vision(List<FusedObstacle> obstacles) => ObstacleReport(
  kind: ReportKind.vision,
  obstacles: obstacles,
  frameSequence: 1,
);

ObstacleReport _sensor(List<FusedObstacle> obstacles) =>
    ObstacleReport(kind: ReportKind.sensor, obstacles: obstacles);

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late StreamController<ObstacleReport> reports;
  late FakeTts tts;
  late AnnouncementQueue queue;

  ObstacleReporter build({required bool withPolicy}) => ObstacleReporter(
    reports: reports.stream,
    haptic: FakeHaptic(),
    announcements: queue,
    announcementPolicy: withPolicy ? ObstacleAnnouncementPolicy() : null,
    clock: () => now,
  )..start();

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    reports = StreamController<ObstacleReport>.broadcast();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts, clock: () => now);
  });

  tearDown(() => reports.close());

  test(
    'the bug: without a policy an unchanged obstacle is spoken again every time the TTS ends',
    () async {
      final reporter = build(withPolicy: false);
      final report = _vision([
        _obstacle(Direction.left, ThreatLevel.info, 1500),
      ]);

      for (var i = 0; i < 3; i++) {
        reports.add(report);
        await pumpEventQueue();
        tts.finishCurrent();
        await pumpEventQueue();
        now = now.add(
          const Duration(seconds: 5),
        ); // past the queue's 4 s cooldown
      }

      expect(tts.spoken.length, 3);
      await reporter.stop();
    },
  );

  test(
    'with the policy the same stream is spoken once, then once per interval',
    () async {
      final reporter = build(withPolicy: true);
      final report = _vision([
        _obstacle(Direction.left, ThreatLevel.info, 1500),
      ]);

      for (var i = 0; i < 12; i++) {
        reports.add(report);
        await pumpEventQueue();
        tts.finishCurrent();
        await pumpEventQueue();
        now = now.add(const Duration(seconds: 5));
      }

      expect(tts.spoken.length, 6, reason: '60 s at one interval of 10 s');
      await reporter.stop();
    },
  );

  test(
    'announcements arriving while the TTS is busy are dropped, not queued',
    () async {
      final reporter = build(withPolicy: true);

      reports.add(_vision([_obstacle(Direction.left, ThreatLevel.info, 1500)]));
      await pumpEventQueue();
      expect(tts.spoken, hasLength(1));

      // The engine is still speaking: a closer band (warning) and a new side arrive.
      reports.add(
        _vision([
          _obstacle(Direction.left, ThreatLevel.warning, 800),
          _obstacle(Direction.right, ThreatLevel.info, 1500),
        ]),
      );
      await pumpEventQueue();

      expect(
        queue.pendingCount,
        0,
        reason: 'nothing was queued behind the running utterance',
      );
      expect(tts.spoken, hasLength(1));

      tts.finishCurrent();
      await pumpEventQueue();
      expect(
        tts.spoken,
        hasLength(1),
        reason: 'and nothing stale is spoken afterwards',
      );

      // The next fresh report is announced because the dropped ones were never marked as spoken.
      reports.add(
        _vision([
          _obstacle(Direction.left, ThreatLevel.warning, 800),
          _obstacle(Direction.right, ThreatLevel.info, 1500),
        ]),
      );
      await pumpEventQueue();

      expect(tts.spoken.length, greaterThan(1));
      expect(tts.spoken.any((t) => t.startsWith('Solda')), isTrue);
      await reporter.stop();
    },
  );

  test('Danger still interrupts a running utterance', () async {
    final reporter = build(withPolicy: true);

    reports.add(_vision([_obstacle(Direction.left, ThreatLevel.info, 1500)]));
    await pumpEventQueue();

    reports.add(_vision([_obstacle(Direction.left, ThreatLevel.danger, 400)]));
    await pumpEventQueue();

    expect(tts.stopCount, greaterThan(0));
    expect(tts.spoken.last, startsWith('Dikkat!'));
    await reporter.stop();
  });

  test(
    'a sensor-only "clear" report resets the obstacle, so it is announced again',
    () async {
      final reporter = build(withPolicy: true);

      reports.add(_vision([_obstacle(Direction.left, ThreatLevel.info, 1500)]));
      await pumpEventQueue();
      tts.finishCurrent();
      await pumpEventQueue();

      now = now.add(const Duration(seconds: 1));
      reports.add(_sensor(const []));
      await pumpEventQueue();
      now = now.add(
        const Duration(seconds: 3),
      ); // past the queue cooldown, before the 10 s interval
      reports.add(_sensor(const []));
      reports.add(_vision([_obstacle(Direction.left, ThreatLevel.info, 1500)]));
      await pumpEventQueue();

      expect(tts.spoken, hasLength(2));
      await reporter.stop();
    },
  );
}
