import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/obstacle_pipeline.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';

import '../fakes/fakes.dart';

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late FakeFrameSource frames;
  late FakeDistanceSensor sensors;
  late FakeDetector detector;
  late ObstaclePipeline pipeline;
  late List<ObstacleReport> reports;
  late List<PipelineFailure> failures;

  DistanceReading reading(TofSide side, int mm, DateTime at) {
    return DistanceReading(
      side: side,
      status: RangeStatus.valid,
      distanceMm: mm,
      timestamp: at,
    );
  }

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    frames = FakeFrameSource();
    sensors = FakeDistanceSensor();
    detector = FakeDetector();
    reports = [];
    failures = [];

    pipeline = ObstaclePipeline(
      frames: frames,
      sensors: sensors,
      detector: detector,
      clock: () => now,
    )..start();

    pipeline.reports.listen(reports.add);
    pipeline.failures.listen(failures.add);
  });

  tearDown(() => pipeline.stop());

  test(
    'kare → tespit → fusion: sınıflı vision raporu, kare onaylanır',
    () async {
      frames.controller.add(frameAt(1, now, tofLeftMm: 400));
      await pumpEventQueue();

      expect(detector.calls, hasLength(1));

      detector.completeWith(0, [detectionAt('chair', 0.05, 0.4)]);
      await pumpEventQueue();

      expect(reports, hasLength(1));

      final report = reports.single;

      expect(report.kind, ReportKind.vision);
      expect(report.frameSequence, 1);
      expect(report.triggeredAt, now);
      expect(report.detections.single.className, 'chair');
      expect(report.obstacles.single.direction, Direction.left);
      expect(report.obstacles.single.level, ThreatLevel.danger);
      expect(report.obstacles.single.source, ObstacleSource.fused);
      expect(report.obstacles.single.className, 'chair');
      expect(report.timings?.inference, const Duration(milliseconds: 150));
      expect(frames.acknowledged, [1]);
      expect(pipeline.processedFrames, 1);
    },
  );

  test('kare fırtınası: dedektöre yalnızca en güncel kare gider', () async {
    frames.controller
      ..add(frameAt(1, now))
      ..add(frameAt(2, now))
      ..add(frameAt(3, now));
    await pumpEventQueue();

    // 1 işleniyor; 2 ve 3 kutuya girdi, 3 ikisinin yerine geçti.
    expect(detector.calls, hasLength(1));

    detector.completeWith(0);
    await pumpEventQueue();

    expect(detector.calls, hasLength(2));
    expect(detector.seenBytes.map((b) => b.single), [1, 3]);

    detector.completeWith(1);
    await pumpEventQueue();

    expect(pipeline.slot.overwritten, 1);
    expect(frames.acknowledged, unorderedEquals([1, 2, 3]));
    expect(pipeline.processedFrames, 2);
  });

  test('beklerken bayatlayan kare dedektöre gitmez ama onaylanır', () async {
    frames.controller
      ..add(frameAt(1, now))
      ..add(frameAt(2, now));
    await pumpEventQueue();

    now = now.add(const Duration(seconds: 1));
    detector.completeWith(0);
    await pumpEventQueue();

    expect(detector.calls, hasLength(1));
    expect(pipeline.slot.stale, 1);
    expect(frames.acknowledged, unorderedEquals([1, 2]));
  });

  test(
    'akıştan gelen daha yeni ToF, kareye iliştirilen eski değeri geçersiz kılar',
    () async {
      final capturedAt = now;

      frames.controller.add(frameAt(1, capturedAt, tofLeftMm: 400));
      await pumpEventQueue();

      // Çıkarım sürerken engel uzaklaştı.
      now = capturedAt.add(const Duration(milliseconds: 150));
      sensors.controller.add(reading(TofSide.left, 3000, now));
      await pumpEventQueue();

      detector.completeWith(0, [detectionAt('chair', 0.05, 0.4)]);
      await pumpEventQueue();

      final vision = reports.where((r) => r.kind == ReportKind.vision).single;

      expect(vision.obstacles, isEmpty);
    },
  );

  test(
    'dedektör hata verirse failure yayılır, kare onaylanır, hat devam eder',
    () async {
      frames.controller.add(frameAt(1, now));
      await pumpEventQueue();

      detector.failWith(0, StateError('model çöktü'));
      await pumpEventQueue();

      expect(failures.single.frameSequence, 1);
      expect(frames.acknowledged, [1]);
      expect(pipeline.failedFrames, 1);

      frames.controller.add(frameAt(2, now));
      await pumpEventQueue();

      expect(detector.calls, hasLength(2));

      detector.completeWith(1);
      await pumpEventQueue();

      expect(pipeline.processedFrames, 1);
    },
  );

  test(
    'ToF okuması anında sensor raporu üretir; boş sonuç yalnızca geçişte',
    () async {
      sensors.controller.add(reading(TofSide.left, 3000, now));
      await pumpEventQueue();

      expect(reports, isEmpty);

      sensors.controller.add(reading(TofSide.left, 300, now));
      await pumpEventQueue();

      expect(reports, hasLength(1));
      expect(reports.single.kind, ReportKind.sensor);
      expect(reports.single.obstacles.single.source, ObstacleSource.tofOnly);
      expect(reports.single.obstacles.single.level, ThreatLevel.danger);

      sensors.controller.add(reading(TofSide.left, 3000, now));
      sensors.controller.add(reading(TofSide.left, 3200, now));
      await pumpEventQueue();

      expect(reports, hasLength(2));
      expect(reports.last.obstacles, isEmpty);
    },
  );
}
