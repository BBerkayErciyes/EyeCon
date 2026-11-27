import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/services/item_finder.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

final _now = DateTime(2026, 1, 1, 12);

Detection _box(double left, double right, {String className = 'chair'}) =>
    Detection(
      className: className,
      confidence: 0.8,
      box: BoundingBox(left: left, top: 0.2, right: right, bottom: 0.9),
    );

DistanceReading _reading(TofSide side, int mm) => DistanceReading(
  side: side,
  status: RangeStatus.valid,
  timestamp: _now,
  distanceMm: mm,
);

// The mapping has no per-source branch: the glasses (JPEG over the socket, no
// ToF) and the phone camera (box-derived readings) feed the same domain code.
// Each group pins the rule for one source so a future source-specific change
// cannot silently swap left and right.
void main() {
  group('glasses source (frame only, no ToF): box centre -> side', () {
    late SensorFusionEvaluator evaluator;

    setUp(() => evaluator = SensorFusionEvaluator());

    Direction directionOf(Detection detection) =>
        evaluator.evaluate(now: _now, detections: [detection]).single.direction;

    test('centre in the left third says left', () {
      expect(directionOf(_box(0.05, 0.25)), Direction.left);
    });

    test('centre in the right third says right', () {
      expect(directionOf(_box(0.75, 0.95)), Direction.right);
    });

    test('centre in the middle third says ahead', () {
      expect(directionOf(_box(0.4, 0.6)), Direction.center);
    });
  });

  group('phone source (box-derived left/right readings): side of the box', () {
    late SensorFusionEvaluator evaluator;

    setUp(() => evaluator = SensorFusionEvaluator());

    test('a near box in the left third is reported on the left', () {
      final result = evaluator.evaluate(
        now: _now,
        left: _reading(TofSide.left, 400),
        right: _reading(TofSide.right, 4000),
        detections: [_box(0.05, 0.25)],
      );

      expect(result.single.direction, Direction.left);
    });

    test('a near box in the right third is reported on the right', () {
      final result = evaluator.evaluate(
        now: _now,
        left: _reading(TofSide.left, 4000),
        right: _reading(TofSide.right, 400),
        detections: [_box(0.75, 0.95)],
      );

      expect(result.single.direction, Direction.right);
    });
  });

  group('item finder (both sources)', () {
    const finder = ItemFinder();

    Direction? directionOf(double left, double right) => finder.find([
      _box(left, right, className: 'bottle'),
    ], 'bottle')?.direction;

    test('left third, middle third and right third', () {
      expect(directionOf(0.05, 0.25), Direction.left);
      expect(directionOf(0.4, 0.6), Direction.center);
      expect(directionOf(0.75, 0.95), Direction.right);
    });
  });
}
