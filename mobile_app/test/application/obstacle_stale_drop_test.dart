import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/application/pipeline/obstacle_reporter.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_policy.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

import '../fakes/fakes.dart';

/// Regression: with both sides reporting an obstacle, the second side's
/// announcement waits behind the first utterance. The queue drops pending items
/// older than its maxAge (3 s). The policy had already marked that side as
/// spoken, so it stayed silent until the 10 s repeat (seen on the phone as
/// "right side missing"). A dropped announcement must be announced again.
void main() {
  var now = DateTime(2026, 1, 1, 12);
  late StreamController<ObstacleReport> reports;
  late FakeTts tts;
  late AnnouncementQueue queue;
  late SensorFusionEvaluator evaluator;
  late ObstacleReporter reporter;

  ObstacleReport report(int leftMm, int rightMm) {
    DistanceReading reading(TofSide side, int mm) => DistanceReading(
      side: side,
      status: RangeStatus.valid,
      timestamp: now,
      distanceMm: mm,
    );

    final obstacles = evaluator.evaluate(
      now: now,
      left: reading(TofSide.left, leftMm),
      right: reading(TofSide.right, rightMm),
    );

    return ObstacleReport(
      kind: ReportKind.vision,
      obstacles: obstacles,
      frameSequence: 1,
    );
  }

  Future<void> push(ObstacleReport r) async {
    reports.add(r);
    await pumpEventQueue();
  }

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    reports = StreamController<ObstacleReport>.broadcast();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts, clock: () => now);
    evaluator = SensorFusionEvaluator();
    reporter = ObstacleReporter(
      reports: reports.stream,
      haptic: FakeHaptic(),
      announcements: queue,
      announcementPolicy: ObstacleAnnouncementPolicy(),
      clock: () => now,
    )..start();
  });

  tearDown(() async {
    await reporter.stop();
    await reports.close();
  });

  test(
    'right side dropped as stale behind a long left utterance is announced again',
    () async {
      // 800 mm on both sides: Warning, not Danger (no interrupt).
      for (var i = 0; i < 3; i++) {
        await push(report(800, 800));
        now = now.add(const Duration(milliseconds: 50));
      }

      expect(tts.spoken, ['Solda engel, 80 santim']);
      expect(
        queue.pendingCount,
        1,
        reason: 'the right side waits behind the left utterance',
      );

      // The left utterance runs longer than the queue's maxAge (3 s).
      now = now.add(const Duration(milliseconds: 3200));
      tts.finishCurrent();
      await pumpEventQueue();

      expect(queue.droppedStale, 1);
      expect(tts.spoken, hasLength(1), reason: 'right was dropped as stale');

      // The next fresh report must announce the right side (well before the 10 s repeat).
      await push(report(800, 800));

      expect(tts.spoken.where((t) => t.startsWith('Sağda')), hasLength(1));
    },
  );
}
