import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/vision_distance_estimator.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

import '../../fakes/fakes.dart';

Detection _box(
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
  group('BoxDistanceModel', () {
    const model = BoxDistanceModel();

    test(
      'pinhole modeli: görüntü genişliğinin 1/4\'ü kaplayan insan ≈ 1,7 m',
      () {
        expect(
          model.estimateMm(_box('person', 0.0, 0.25)),
          inInclusiveRange(1731, 1733),
        );
      },
    );

    test('nesne büyüdükçe mesafe küçülür', () {
      final far = model.estimateMm(_box('person', 0.0, 0.2))!;
      final near = model.estimateMm(_box('person', 0.0, 0.6))!;

      expect(near, lessThan(far));
    });

    test(
      'sınıfın tipik genişliği kullanılır; bilinmeyen sınıf varsayılanı alır',
      () {
        final car = model.estimateMm(_box('car', 0.0, 0.5))!;
        final person = model.estimateMm(_box('person', 0.0, 0.5))!;
        final unknown = model.estimateMm(_box('kite', 0.0, 0.5))!;

        expect(car, greaterThan(person));
        expect(unknown, person);
      },
    );

    test('çok yakın nesne alt sınıra, çok uzak olan üst sınıra kırpılır', () {
      expect(model.estimateMm(_box('person', 0.0, 1.0)), 433);
      expect(model.estimateMm(_box('person', 0.0, 0.05)), 4000);
      expect(
        model.estimateMm(_box('person', 0.0, 1.0))!,
        greaterThanOrEqualTo(300),
      );
    });

    test('çok dar kutu yok sayılır', () {
      expect(model.estimateMm(_box('person', 0.4, 0.42)), isNull);
    });
  });

  group('VisionBasedDistanceEstimator', () {
    final fixedNow = DateTime(2026, 1, 1, 12);
    late FakeDetector inner;
    late VisionBasedDistanceEstimator estimator;
    late List<DistanceReading> readings;

    setUp(() {
      inner = FakeDetector();
      estimator = VisionBasedDistanceEstimator(
        inner: inner,
        clock: () => fixedNow,
      );
      readings = [];

      estimator.readings.listen(readings.add);
    });

    tearDown(() => estimator.dispose());

    Future<void> detect(List<Detection> detections) async {
      inner.autoResult = detections;
      await estimator.detect(Uint8List.fromList([1]));
    }

    DistanceReading side(TofSide side) =>
        readings.lastWhere((reading) => reading.side == side);

    test('yalnız sol bölgedeki nesne: sol tahmin, sağ "boş"', () async {
      await detect([_box('person', 0.0, 0.25)]);

      expect(readings.map((r) => r.side), [TofSide.left, TofSide.right]);
      expect(side(TofSide.left).distanceMm, inInclusiveRange(1731, 1733));
      expect(side(TofSide.right).distanceMm, 4000);
      expect(readings.every((r) => r.status == RangeStatus.valid), isTrue);
      expect(readings.every((r) => r.timestamp == fixedNow), isTrue);
    });

    test('iki bölgeyi kaplayan nesne her iki tarafa da mesafe verir', () async {
      await detect([_box('person', 0.2, 0.8)]);

      expect(side(TofSide.left).distanceMm, side(TofSide.right).distanceMm);
      expect(side(TofSide.left).distanceMm, lessThan(4000));
    });

    test('bölgedeki en yakın nesne seçilir', () async {
      await detect([_box('person', 0.0, 0.1), _box('person', 0.1, 0.4)]);

      final nearer = const BoxDistanceModel().estimateMm(
        _box('person', 0.1, 0.4),
      );

      expect(side(TofSide.left).distanceMm, nearer);
    });

    test(
      'düşük güvenli tespit yok sayılır; tespit yoksa iki taraf da boş',
      () async {
        await detect([_box('person', 0.0, 0.5, confidence: 0.1)]);

        expect(readings.map((r) => r.distanceMm), [4000, 4000]);

        readings.clear();
        await detect([]);

        expect(readings.map((r) => r.distanceMm), [4000, 4000]);
      },
    );

    test(
      'okumalar sonuç dönmeden önce yayınlanır (füzyon aynı kareyi kullanır)',
      () async {
        final order = <String>[];

        estimator.readings.listen((_) => order.add('okuma'));
        inner.autoResult = [_box('person', 0.0, 0.25)];

        await estimator.detect(Uint8List.fromList([1]));
        order.add('sonuç');

        expect(order, ['okuma', 'okuma', 'sonuç']);
      },
    );

    test('dedektör meşgulse (null) okuma üretilmez', () async {
      final result = estimator.detect(Uint8List.fromList([1]));

      inner.calls.single.complete(null);

      expect(await result, isNull);
      expect(readings, isEmpty);
    });

    test('dedektör hata verirse hata iletilir, okuma üretilmez', () async {
      final result = estimator.detect(Uint8List.fromList([1]));

      inner.calls.single.completeError(StateError('model çöktü'));

      await expectLater(result, throwsStateError);
      expect(readings, isEmpty);
    });

    test('initialize ve ad iç dedektöre devredilir', () async {
      await estimator.initialize();

      expect(inner.initializeCount, 1);
      expect(estimator.name, contains('fake'));
    });

    test('füzyonla uçtan uca: yakın insan tek "center" tehlike olur', () async {
      final person = _box('person', 0.0, 1.0);

      await detect([person]);

      final obstacles = SensorFusionEvaluator().evaluate(
        now: fixedNow,
        left: side(TofSide.left),
        right: side(TofSide.right),
        detections: [person],
      );

      expect(obstacles, hasLength(1));
      expect(obstacles.single.direction, Direction.center);
      expect(obstacles.single.level, ThreatLevel.danger);
      expect(obstacles.single.source, ObstacleSource.fused);
      expect(obstacles.single.className, 'person');
    });
  });
}
