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

  test('telefon modu: mikrodalga mesafe okuması/titreşim üretmez, insan üretir',
      () async {
    final raw = FakeDetector()..autoResult = [det('microwave', 0.95)];
    final estimator = VisionBasedDistanceEstimator(
      inner: PolicyDetector(raw, DetectionPolicy.defaults),
    );
    final readings = <DistanceReading>[];

    estimator.readings.listen(readings.add);

    final result = (await estimator.detect(Uint8List.fromList([1])))!;

    expect(result.detections, hasLength(1), reason: 'ham tespit overlay için kalır');
    expect(
      readings.where((r) => r.distanceMm != null && r.distanceMm! < 4000),
      isEmpty,
      reason: 'mikrodalga engel sayılmamalı',
    );

    raw.autoResult = [det('person', 0.9)];
    await estimator.detect(Uint8List.fromList([1]));

    expect(readings.any((r) => r.distanceMm != null && r.distanceMm! < 4000), isTrue);
  });
}
