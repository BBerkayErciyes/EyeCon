import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/vision_distance_estimator.dart';
import 'package:mobile_app/data/vision/policy_detector.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';

import '../../fakes/fakes.dart';

void main() {
  Detection det(String name, double confidence) => Detection(
        className: name,
        confidence: confidence,
        box: const BoundingBox(left: 0.1, top: 0.1, right: 0.9, bottom: 0.9),
      );

  late FakeDetector raw;
  late VisionBasedDistanceEstimator estimator;
  late List<DistanceReading> readings;

  setUp(() {
    raw = FakeDetector();
    estimator = VisionBasedDistanceEstimator(
      inner: PolicyDetector(raw, DetectionPolicy.defaults),
    );
    readings = [];

    estimator.readings.listen(readings.add);
  });

  bool hasObstacleReading() =>
      readings.any((r) => r.distanceMm != null && r.distanceMm! < 4000);

  final jpeg = Uint8List.fromList([1]);

  test('telefon modu: yasaklı sınıf (mikrodalga) genel engel olarak mesafe '
      'okuması üretir, sessizce atılmaz', () async {
    raw.autoResult = [det('microwave', 0.95)];

    final result = (await estimator.detect(jpeg))!;

    expect(result.detections.single.className, 'microwave');
    expect(result.obstacleDetections.single.nameMode, NameMode.anonymous);
    expect(hasObstacleReading(), isTrue, reason: 'titreşim hattı beslenir');
  });

  test('telefon modu: düşük güvenli yasaklı sınıf gürültü sayılır', () async {
    raw.autoResult = [det('microwave', 0.30)];

    await estimator.detect(jpeg);

    expect(hasObstacleReading(), isFalse);
  });

  test('telefon modu: insan mesafe okuması üretir', () async {
    raw.autoResult = [det('person', 0.9)];

    await estimator.detect(jpeg);

    expect(hasObstacleReading(), isTrue);
  });
}
