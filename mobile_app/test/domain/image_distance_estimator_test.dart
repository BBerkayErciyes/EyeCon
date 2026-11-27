import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/distance_band.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/image_distance_estimator.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_formatter.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

final _now = DateTime(2026, 1, 1, 12);

Detection _det(
  String className, {
  double left = 0.3,
  double right = 0.6,
  double top = 0.2,
  double bottom = 0.8,
  double confidence = 0.8,
}) => Detection(
  className: className,
  confidence: confidence,
  box: BoundingBox(left: left, top: top, right: right, bottom: bottom),
);

/// Box height fraction that puts [className] at [meters] for the glasses constant.
double _fractionFor(String className, double meters) =>
    ImageDistanceEstimator.glassesFocalNorm *
    ImageDistanceEstimator.typicalHeightsM[className]! /
    meters;

Detection _at(String className, double meters, {double left = 0.3}) {
  final fraction = _fractionFor(className, meters);
  final top = (1 - fraction) / 2;

  return _det(
    className,
    left: left,
    right: left + 0.3,
    top: top,
    bottom: top + fraction,
  );
}

void main() {
  const estimator = ImageDistanceEstimator();

  group('ImageDistanceEstimator', () {
    test('known input gives the expected distance and band', () {
      // f = 1.155, person 1.7 m, box height 0.6 of the frame: 1.155 * 1.7 / 0.6.
      final e = estimator.estimate(_det('person', top: 0.2, bottom: 0.8))!;

      expect(e.approxMm, closeTo(3273, 1));
      expect(e.band, DistanceBand.medium);
      expect(e.confidence, EstimateConfidence.medium);
    });

    test('each band is reached', () {
      // A tall object near the camera is cut off (no estimate), so the nearest
      // bands are reached by lower objects: table 0.75 m, chair 0.9 m.
      expect(
        estimator.estimate(_at('dining table', 0.95))!.band,
        DistanceBand.veryClose,
      );
      expect(estimator.estimate(_at('chair', 1.5))!.band, DistanceBand.close);
      expect(estimator.estimate(_at('person', 3.0))!.band, DistanceBand.medium);
      expect(estimator.estimate(_at('person', 6.0))!.band, DistanceBand.far);
    });

    test('a nearer object never lands in a farther band', () {
      var previous = DistanceBand.far.index;

      for (final meters in [10.0, 6.0, 3.0, 2.5]) {
        final index = estimator.estimate(_at('person', meters))!.band.index;

        expect(index, lessThanOrEqualTo(previous));
        previous = index;
      }
    });

    test(
      'a person closer than about 2 m is cut off by the frame: no estimate',
      () {
        expect(estimator.estimate(_at('person', 1.5)), isNull);
      },
    );

    test('classes without a stable size give no estimate', () {
      for (final name in ['bottle', 'cup', 'potted plant', 'couch', 'dog']) {
        expect(estimator.estimate(_det(name)), isNull, reason: name);
      }
    });

    test('a box cut off at the top or bottom gives no estimate', () {
      expect(estimator.estimate(_det('person', top: 0.0, bottom: 0.6)), isNull);
      expect(estimator.estimate(_det('person', top: 0.3, bottom: 1.0)), isNull);
    });

    test('a box too small to judge gives no estimate', () {
      expect(
        estimator.estimate(_det('person', top: 0.5, bottom: 0.53)),
        isNull,
      );
    });

    test('touching the left or right edge lowers the confidence', () {
      final side = estimator.estimate(
        _det('person', left: 0.0, right: 0.3, top: 0.25, bottom: 0.75),
      )!;

      expect(side.confidence, EstimateConfidence.low);
      expect(side.band, DistanceBand.medium, reason: 'the band is still given');
    });

    test('close to a band limit lowers the confidence', () {
      final nearLimit = estimator.estimate(_at('person', 2.05))!;

      expect(nearLimit.confidence, EstimateConfidence.low);
      expect(
        estimator.estimate(_at('person', 3.0))!.confidence,
        EstimateConfidence.medium,
      );
    });

    test('the focal constant scales the result', () {
      const wide = ImageDistanceEstimator(focalNorm: 0.6);
      final box = _det('person', top: 0.25, bottom: 0.75);

      expect(
        wide.estimate(box)!.approxMm,
        lessThan(estimator.estimate(box)!.approxMm),
      );
    });
  });

  group('fusion with the image estimate', () {
    final person = _at('person', 3.0); // medium band, centred left

    DistanceReading tof(TofSide side, int mm) => DistanceReading(
      side: side,
      status: RangeStatus.valid,
      timestamp: _now,
      distanceMm: mm,
    );

    test('no ToF: the vision-only obstacle carries the band', () {
      final result = SensorFusionEvaluator(
        imageDistance: estimator,
      ).evaluate(now: _now, detections: [person]);

      expect(result.single.source, ObstacleSource.visionOnly);
      expect(result.single.estimatedBand, DistanceBand.medium);
      expect(result.single.distanceMm, isNull);
    });

    test('without an estimator nothing changes', () {
      final result = SensorFusionEvaluator().evaluate(
        now: _now,
        detections: [person],
      );

      expect(result.single.estimatedBand, isNull);
    });

    test('a usable ToF wins: the image estimate is not used', () {
      final result = SensorFusionEvaluator(imageDistance: estimator).evaluate(
        now: _now,
        left: tof(TofSide.left, 400),
        right: tof(TofSide.right, 400),
        detections: [person],
      );

      expect(result, isNotEmpty);
      expect(result.every((o) => o.estimatedBand == null), isTrue);
      expect(result.first.distanceMm, 400);
      expect(result.first.source, isNot(ObstacleSource.visionOnly));
    });

    test('a ToF that says clear still suppresses the detection', () {
      final result = SensorFusionEvaluator(imageDistance: estimator).evaluate(
        now: _now,
        left: tof(TofSide.left, 3500),
        right: tof(TofSide.right, 3500),
        detections: [person],
      );

      expect(result.where((o) => o.estimatedBand != null), isEmpty);
    });

    test('a low-confidence estimate is not carried', () {
      final edge = _det(
        'person',
        left: 0.0,
        right: 0.3,
        top: 0.25,
        bottom: 0.75,
      );
      final result = SensorFusionEvaluator(
        imageDistance: estimator,
      ).evaluate(now: _now, detections: [edge]);

      expect(result.single.estimatedBand, isNull);
    });

    test('a class without an estimate keeps today\'s behaviour', () {
      final result = SensorFusionEvaluator(
        imageDistance: estimator,
      ).evaluate(now: _now, detections: [_det('bottle')]);

      expect(result.single.estimatedBand, isNull);
    });
  });

  group('announcement text', () {
    const formatter = ObstacleAnnouncementFormatter();

    FusedObstacle obstacle({DistanceBand? band, int? mm}) => FusedObstacle(
      direction: Direction.left,
      level: ThreatLevel.info,
      source: ObstacleSource.visionOnly,
      className: 'person',
      distanceMm: mm,
      estimatedBand: band,
    );

    test('an estimated band is spoken with "yaklaşık" and as a range', () {
      expect(
        formatter.format(obstacle(band: DistanceBand.veryClose))!.text,
        'Solda insan, yaklaşık 1 metreden yakın',
      );
      expect(
        formatter.format(obstacle(band: DistanceBand.close))!.text,
        'Solda insan, yaklaşık 1 ile 2 metre',
      );
      expect(
        formatter.format(obstacle(band: DistanceBand.medium))!.text,
        'Solda insan, yaklaşık 2 ile 4 metre',
      );
      expect(
        formatter.format(obstacle(band: DistanceBand.far))!.text,
        'Solda insan, yaklaşık 4 metreden uzak',
      );
    });

    test('no band keeps the old sentence', () {
      expect(formatter.format(obstacle())!.text, 'Solda insan');
    });

    test('a measured distance is never replaced by a band', () {
      expect(
        formatter.format(obstacle(mm: 400, band: DistanceBand.far))!.text,
        'Solda insan, 40 santim',
      );
    });

    test('the key does not depend on the band (cooldown rules unchanged)', () {
      expect(
        formatter.format(obstacle(band: DistanceBand.far))!.key,
        formatter.format(obstacle())!.key,
      );
    });

    test('no wording promises safety', () {
      for (final band in DistanceBand.values) {
        final text = formatter.format(obstacle(band: band))!.text.toLowerCase();

        expect(text, isNot(contains('güvenli')));
        expect(text, isNot(contains('temiz')));
      }
    });
  });
}
