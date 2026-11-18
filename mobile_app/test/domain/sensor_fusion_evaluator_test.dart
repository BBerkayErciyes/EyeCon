import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

final _now = DateTime(2026, 1, 1, 12);

DistanceReading _reading(
  TofSide side,
  int? mm, {
  RangeStatus status = RangeStatus.valid,
  DateTime? at,
}) {
  return DistanceReading(
    side: side,
    status: status,
    timestamp: at ?? _now,
    distanceMm: mm,
  );
}

Detection _detection(
  String className,
  double left,
  double right, {
  double confidence = 0.8,
}) {
  return Detection(
    className: className,
    confidence: confidence,
    box: BoundingBox(left: left, top: 0.2, right: right, bottom: 0.9),
  );
}

void main() {
  late SensorFusionEvaluator evaluator;

  setUp(() {
    evaluator = SensorFusionEvaluator();
  });

  test('ToF yakın + YOLO nesnesi: sınıflı, yönlü tehdit', () {
    final result = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 400),
      detections: [_detection('chair', 0.05, 0.4)],
    );

    expect(result, hasLength(1));
    expect(result.single.direction, Direction.left);
    expect(result.single.level, ThreatLevel.danger);
    expect(result.single.source, ObstacleSource.fused);
    expect(result.single.className, 'chair');
    expect(result.single.distanceMm, 400);
  });

  test('ToF yakın + YOLO boş (cam): sınıfsız engel, iki taraf ayrı', () {
    final result = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 450),
      right: _reading(TofSide.right, 450),
    );

    expect(
      result.map((o) => o.direction),
      containsAll([Direction.left, Direction.right]),
    );
    expect(result.every((o) => o.source == ObstacleSource.tofOnly), isTrue);
    expect(result.every((o) => o.className == null), isTrue);
  });

  test('iki koniyi kaplayan tek nesne: tek "center" engel', () {
    final person = _detection('person', 0.3, 0.7);

    final result = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 300),
      right: _reading(TofSide.right, 450),
      detections: [person],
    );

    expect(result, hasLength(1));
    expect(result.single.direction, Direction.center);
    expect(result.single.distanceMm, 300);
    expect(result.single.className, 'person');
  });

  test('güvenilir ToF boş derken YOLO tespiti bastırılır', () {
    final result = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 3500),
      right: _reading(TofSide.right, 3500),
      detections: [_detection('person', 0.3, 0.7)],
    );

    expect(result, isEmpty);
  });

  test('ToF geçersiz: yalnız görüntüye düşer, seviye info', () {
    final result = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, null, status: RangeStatus.invalid),
      right: _reading(TofSide.right, null, status: RangeStatus.invalid),
      detections: [_detection('person', 0.6, 0.95)],
    );

    expect(result, hasLength(1));
    expect(result.single.source, ObstacleSource.visionOnly);
    expect(result.single.level, ThreatLevel.info);
    expect(result.single.direction, Direction.right);
    expect(result.single.distanceMm, isNull);
  });

  test('bayat okuma kullanılmaz', () {
    final result = evaluator.evaluate(
      now: _now.add(const Duration(seconds: 2)),
      left: _reading(TofSide.left, 300),
    );

    expect(result, isEmpty);
  });

  test('warning 3 okumadan 2\'sinde onaylanır, danger anında geçer', () {
    final first = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 800),
    );
    final second = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 800),
    );

    expect(first, isEmpty);
    expect(second.single.level, ThreatLevel.warning);

    evaluator.reset();

    final danger = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 300),
    );

    expect(danger.single.level, ThreatLevel.danger);
  });

  test('sıralama: önce seviye, sonra mesafe', () {
    final result = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 450),
      right: _reading(TofSide.right, 300),
    );

    expect(result.map((o) => o.direction), [Direction.right, Direction.left]);
  });

  test('histerezis: band sınırında seviye titremez', () {
    evaluator.evaluate(now: _now, left: _reading(TofSide.left, 450));

    final nearBoundary = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 550),
    );
    final beyondHysteresis = evaluator.evaluate(
      now: _now,
      left: _reading(TofSide.left, 700),
    );

    expect(nearBoundary.single.level, ThreatLevel.danger);
    expect(beyondHysteresis.single.level, ThreatLevel.warning);
  });

  test(
    'aynı nesne iki koniyi kapatır: orta engel DAHA ciddi seviyeyi alır',
    () {
      final person = _detection('person', 0.3, 0.7);

      // The right cone is the nearer (more severe) one this time. Warning
      // needs 2 of 3 readings; danger passes at once.
      evaluator.evaluate(
        now: _now,
        left: _reading(TofSide.left, 800),
        right: _reading(TofSide.right, 300),
        detections: [person],
      );

      final result = evaluator.evaluate(
        now: _now,
        left: _reading(TofSide.left, 800),
        right: _reading(TofSide.right, 300),
        detections: [person],
      );

      expect(result, hasLength(1));
      expect(result.single.direction, Direction.center);
      expect(result.single.level, ThreatLevel.danger);
      expect(result.single.distanceMm, 300);
    },
  );

  test('aynı örtüşmede güveni yüksek tespit seçilir (sıra önemsiz)', () {
    final low = _detection('chair', 0.05, 0.4, confidence: 0.6);
    final high = _detection('table', 0.05, 0.4, confidence: 0.9);

    for (final detections in [
      [low, high],
      [high, low],
    ]) {
      final fresh = SensorFusionEvaluator();
      final result = fresh.evaluate(
        now: _now,
        left: _reading(TofSide.left, 400),
        detections: detections,
      );

      expect(result.single.className, 'table');
    }
  });
}
