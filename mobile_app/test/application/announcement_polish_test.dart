import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/application/pipeline/obstacle_reporter.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_formatter.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_policy.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

import '../fakes/fakes.dart';

FusedObstacle _obstacle(
  Direction direction,
  ThreatLevel level, {
  String? className,
  int? distanceMm = 400,
  ObstacleSource? source,
}) => FusedObstacle(
  direction: direction,
  level: level,
  source:
      source ??
      (className == null ? ObstacleSource.tofOnly : ObstacleSource.fused),
  className: className,
  distanceMm: distanceMm,
);

ObstacleReport _vision(List<FusedObstacle> obstacles) => ObstacleReport(
  kind: ReportKind.vision,
  obstacles: obstacles,
  frameSequence: 1,
);

void main() {
  const formatter = ObstacleAnnouncementFormatter();

  group('1. distance wording', () {
    test('below 1 m: 10 cm steps', () {
      expect(formatter.distanceText(0), '10 santim');
      expect(formatter.distanceText(140), '10 santim');
      expect(formatter.distanceText(150), '20 santim');
      expect(formatter.distanceText(800), '80 santim');
      expect(formatter.distanceText(940), '90 santim');
      expect(formatter.distanceText(950), '1 metre');
    });

    test('from 1 m: 0.5 m steps with a Turkish decimal comma', () {
      expect(formatter.distanceText(1000), '1 metre');
      expect(formatter.distanceText(1249), '1 metre');
      expect(formatter.distanceText(1250), '1,5 metre');
      expect(formatter.distanceText(1749), '1,5 metre');
      expect(formatter.distanceText(1750), '2 metre');
      expect(formatter.distanceText(3600), '3,5 metre');
      expect(formatter.distanceText(12000), '12 metre');
    });

    test('Danger keeps the "Dikkat!" prefix, other bands do not', () {
      expect(
        formatter.format(_obstacle(Direction.left, ThreatLevel.danger))!.text,
        'Dikkat! Solda engel, 40 santim',
      );
      expect(
        formatter
            .format(
              _obstacle(Direction.right, ThreatLevel.warning, distanceMm: 1300),
            )!
            .text,
        'Sağda engel, 1,5 metre',
      );
    });
  });

  var now = DateTime(2026, 1, 1, 12);
  late StreamController<ObstacleReport> reports;
  late FakeTts tts;
  late AnnouncementQueue queue;
  ObstacleReporter? reporter;

  ObstacleReporter build({ObstacleAnnouncementPolicy? policy}) =>
      reporter = ObstacleReporter(
        reports: reports.stream,
        haptic: FakeHaptic(),
        announcements: queue,
        announcementPolicy: policy,
        clock: () => now,
      )..start();

  Future<void> push(List<FusedObstacle> obstacles) async {
    reports.add(_vision(obstacles));
    await pumpEventQueue();
  }

  Future<void> finish() async {
    tts.finishCurrent();
    await pumpEventQueue();
  }

  void advance(Duration d) => now = now.add(d);

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    reports = StreamController<ObstacleReport>.broadcast();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts, clock: () => now);
  });

  tearDown(() async {
    await reporter?.stop();
    reporter = null;
    await reports.close();
  });

  group('2. Danger merge', () {
    for (final withPolicy in [true, false]) {
      test(
        'left and right Danger in one report: one utterance, nearer distance '
        '(policy: $withPolicy)',
        () async {
          build(policy: withPolicy ? ObstacleAnnouncementPolicy() : null);

          await push([
            _obstacle(Direction.right, ThreatLevel.danger, distanceMm: 300),
            _obstacle(Direction.left, ThreatLevel.danger, distanceMm: 450),
          ]);
          await finish();

          expect(tts.spoken, ['Dikkat! Solda ve sağda engel, 30 santim']);
          expect(tts.stopCount, 0, reason: 'no Danger interrupted another one');
          expect(queue.pendingCount, 0);
        },
      );
    }

    test('the merged Danger still interrupts a running Warning', () async {
      build(policy: ObstacleAnnouncementPolicy());

      await push([
        _obstacle(Direction.left, ThreatLevel.warning, distanceMm: 800),
      ]);
      expect(tts.spoken, ['Solda engel, 80 santim']);

      advance(const Duration(milliseconds: 500));
      await push([
        _obstacle(Direction.left, ThreatLevel.danger, distanceMm: 400),
        _obstacle(Direction.right, ThreatLevel.danger, distanceMm: 400),
      ]);
      await finish();

      expect(tts.stopCount, 1);
      expect(tts.spoken.last, 'Dikkat! Solda ve sağda engel, 40 santim');
    });

    test('Danger on one side only keeps the single-side wording', () async {
      build(policy: ObstacleAnnouncementPolicy());

      await push([
        _obstacle(Direction.left, ThreatLevel.danger, distanceMm: 400),
        _obstacle(Direction.right, ThreatLevel.warning, distanceMm: 800),
      ]);
      await finish();
      await finish();

      expect(tts.spoken, [
        'Dikkat! Solda engel, 40 santim',
        'Sağda engel, 80 santim',
      ]);
    });

    test(
      'a stale merged Danger is forgotten for both sides and spoken again',
      () async {
        build(policy: ObstacleAnnouncementPolicy());

        // A long Warning is speaking; Danger interrupts it, so make the queue hold
        // the merged one past maxAge by having a critical utterance already running.
        await push([
          _obstacle(Direction.center, ThreatLevel.danger, distanceMm: 300),
        ]);
        advance(const Duration(milliseconds: 100));
        await push([
          _obstacle(Direction.center, ThreatLevel.danger, distanceMm: 300),
          _obstacle(Direction.left, ThreatLevel.danger, distanceMm: 400),
          _obstacle(Direction.right, ThreatLevel.danger, distanceMm: 400),
        ]);
        expect(
          queue.pendingCount,
          1,
          reason: 'merged Danger waits behind the center Danger',
        );

        advance(const Duration(milliseconds: 3200));
        await finish();
        expect(queue.droppedStale, 1);

        await push([
          _obstacle(Direction.center, ThreatLevel.danger, distanceMm: 300),
          _obstacle(Direction.left, ThreatLevel.danger, distanceMm: 400),
          _obstacle(Direction.right, ThreatLevel.danger, distanceMm: 400),
        ]);

        expect(tts.spoken.last, 'Dikkat! Solda ve sağda engel, 40 santim');
      },
    );
  });

  group('3. policy in phone mode', () {
    ObstacleAnnouncementPolicy phonePolicy() => ObstacleAnnouncementPolicy(
      classChangeInterval: kObstacleClassChangeMinInterval,
    );

    test(
      'vision-only obstacles from the real evaluator are announced once, then '
      'repeated after 10 s',
      () async {
        build(policy: phonePolicy());
        final evaluator = SensorFusionEvaluator();

        Future<void> frame() async {
          final obstacles = evaluator.evaluate(
            now: now,
            detections: [detectionAt('chair', 0.4, 0.6)],
          );

          expect(obstacles.single.source, ObstacleSource.visionOnly);
          expect(obstacles.single.distanceMm, isNull);
          await push(obstacles);
          await finish();
        }

        for (var i = 0; i < 10; i++) {
          await frame();
          advance(const Duration(milliseconds: 900));
        }

        expect(tts.spoken, ['Önde sandalye'], reason: '9 s: no repeat yet');

        advance(const Duration(seconds: 2));
        await frame();

        expect(tts.spoken, ['Önde sandalye', 'Önde sandalye']);
      },
    );

    test(
      'a new class on the same side and band: at most once per 3 s',
      () async {
        build(policy: phonePolicy());

        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'chair',
            distanceMm: 800,
          ),
        ]);
        await finish();
        expect(tts.spoken, ['Solda sandalye, 80 santim']);

        advance(const Duration(seconds: 1));
        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'person',
            distanceMm: 800,
          ),
        ]);
        await finish();
        expect(
          tts.spoken,
          hasLength(1),
          reason: 'class change after 1 s: too soon',
        );

        advance(const Duration(seconds: 2));
        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'person',
            distanceMm: 800,
          ),
        ]);
        await finish();
        expect(tts.spoken.last, 'Solda insan, 80 santim');

        advance(const Duration(seconds: 2));
        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'chair',
            distanceMm: 800,
          ),
        ]);
        await finish();
        expect(
          tts.spoken,
          hasLength(2),
          reason: '2 s after the last one: too soon',
        );

        advance(const Duration(seconds: 1));
        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'person',
            distanceMm: 800,
          ),
        ]);
        await finish();
        expect(
          tts.spoken,
          hasLength(2),
          reason: 'same class as last spoken: not news',
        );
      },
    );

    test(
      'class change while the obstacle moves farther stays silent',
      () async {
        build(policy: phonePolicy());

        await push([
          _obstacle(
            Direction.right,
            ThreatLevel.warning,
            className: 'chair',
            distanceMm: 800,
          ),
        ]);
        await finish();

        advance(const Duration(seconds: 4));
        await push([
          _obstacle(
            Direction.right,
            ThreatLevel.info,
            className: 'person',
            distanceMm: 1500,
          ),
        ]);
        await finish();

        expect(tts.spoken, ['Sağda sandalye, 80 santim']);
      },
    );

    test(
      'device mode (no class interval): a class change is not news',
      () async {
        build(policy: ObstacleAnnouncementPolicy());

        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'chair',
            distanceMm: 800,
          ),
        ]);
        await finish();

        advance(const Duration(seconds: 4));
        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'person',
            distanceMm: 800,
          ),
        ]);
        await finish();

        expect(tts.spoken, ['Solda sandalye, 80 santim']);
      },
    );

    test(
      'a class change is dropped while speech is busy and spoken when free',
      () async {
        build(policy: phonePolicy());

        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'chair',
            distanceMm: 800,
          ),
        ]);

        advance(const Duration(seconds: 4));
        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'person',
            distanceMm: 800,
          ),
        ]);
        expect(
          tts.spoken,
          hasLength(1),
          reason: 'still speaking the first one',
        );

        await finish();
        await push([
          _obstacle(
            Direction.left,
            ThreatLevel.warning,
            className: 'person',
            distanceMm: 800,
          ),
        ]);

        expect(tts.spoken.last, 'Solda insan, 80 santim');
      },
    );
  });
}
