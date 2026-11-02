import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/vision/policy_detector.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_formatter.dart';
import 'package:mobile_app/domain/services/obstacle_detection_filter.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

import '../fakes/fakes.dart';

Detection det(String name, double confidence, {double left = 0.1, double right = 0.5}) =>
    Detection(
      className: name,
      confidence: confidence,
      box: BoundingBox(left: left, top: 0.1, right: right, bottom: 0.9),
    );

List<String> names(List<Detection> list) => list.map((d) => d.className).toList();

NameMode? modeOf(List<Detection> list, String name) {
  for (final d in list) {
    if (d.className == name) return d.nameMode;
  }

  return null;
}

void main() {
  group('DetectionPolicy', () {
    test('assets/config/detection_policy.json derlenmiş varsayılanlarla aynıdır',
        () {
      final file = File('assets/config/detection_policy.json');
      final fromFile = DetectionPolicy.fromJsonString(file.readAsStringSync());
      const defaults = DetectionPolicy.defaults;

      expect(fromFile.modelConfidence, defaults.modelConfidence);
      expect(fromFile.mediumConfidence, defaults.mediumConfidence);
      expect(fromFile.highConfidence, defaults.highConfidence);
      expect(fromFile.mediumStyle, defaults.mediumStyle);
      expect(fromFile.genericMinConfidence, defaults.genericMinConfidence);
      expect(fromFile.visionOnlyMinConfidence, defaults.visionOnlyMinConfidence);
      expect(fromFile.dangerBypassMm, defaults.dangerBypassMm);
      expect(fromFile.classHighConfidence, defaults.classHighConfidence);
      expect(fromFile.obstacleClasses, defaults.obstacleClasses);
      expect(fromFile.ignoredClasses, defaults.ignoredClasses);
      expect(fromFile.smoothingWindow, defaults.smoothingWindow);
      expect(fromFile.smoothingRequired, defaults.smoothingRequired);
      expect(fromFile.instantConfidence, defaults.instantConfidence);
      expect(fromFile.defaultModelProfile, defaults.defaultModelProfile);

      for (final profile in ModelProfile.values) {
        expect(fromFile.modelPathFor(profile), defaults.modelPathFor(profile));
        expect(
          fromFile.modelProfiles[profile]!.overrides,
          defaults.modelProfiles[profile]!.overrides,
        );
      }
    });

    test('model profilleri: varsayılan fast = yolo26n; balanced = yolo26s', () {
      const policy = DetectionPolicy.defaults;

      expect(policy.defaultModelProfile, ModelProfile.fast);
      expect(policy.modelPathFor(ModelProfile.fast), contains('yolo26n'));
      expect(policy.modelPathFor(ModelProfile.balanced), contains('yolo26s'));
    });

    test('profil geçersiz kılmaları eşikleri değiştirir, geri kalanı korur', () {
      final policy = DetectionPolicy.fromJson({
        'modelProfiles': {
          'balanced': {
            'modelPath': 'assets/models/variants/x.tflite',
            'overrides': {'highConfidence': 0.62, 'mediumConfidence': 0.40},
          },
        },
      });
      final balanced = policy.forProfile(ModelProfile.balanced);

      expect(balanced.highConfidence, 0.62);
      expect(balanced.mediumConfidence, 0.40);
      expect(balanced.obstacleClasses, policy.obstacleClasses);
      expect(policy.forProfile(ModelProfile.fast), same(policy));
      expect(policy.modelPathFor(ModelProfile.balanced), 'assets/models/variants/x.tflite');
    });

    test('mikrodalga adı söylenemez, sandalye söylenebilir', () {
      const policy = DetectionPolicy.defaults;

      expect(policy.isObstacleClass('microwave'), isFalse);
      expect(policy.isObstacleClass('chair'), isTrue);
      expect(policy.isObstacleClass('banana'), isFalse, reason: 'izin listesinde yok');
    });

    test('yasak listesi izin listesine baskındır', () {
      const policy = DetectionPolicy(
        obstacleClasses: {'tv', 'clock'},
        ignoredClasses: {'clock'},
      );

      expect(policy.isObstacleClass('tv'), isTrue);
      expect(policy.isObstacleClass('clock'), isFalse);
    });

    test('sınıfa özel yüksek eşik yoksa genel yüksek eşik kullanılır', () {
      const policy = DetectionPolicy.defaults;

      expect(policy.highFor('person'), 0.55);
      expect(policy.highFor('chair'), policy.highConfidence);
    });

    test('eksik JSON alanları varsayılana düşer; mediumStyle okunur; bozuk JSON atar',
        () {
      final policy = DetectionPolicy.fromJson({
        'smoothingRequired': 1,
        'mediumStyle': 'generic',
      });

      expect(policy.smoothingRequired, 1);
      expect(policy.mediumStyle, MediumStyle.generic);
      expect(policy.obstacleClasses, DetectionPolicy.defaults.obstacleClasses);
      expect(() => DetectionPolicy.fromJsonString('{bozuk'), throwsFormatException);
    });

    test('füzyon eşikleri politikadan türetilir (Danger bandı dahil)', () {
      final fusion = const DetectionPolicy(
        mediumConfidence: 0.31,
        visionOnlyMinConfidence: 0.52,
        dangerBypassMm: 450,
      ).toFusionConfig();

      expect(fusion.minDetectionConfidence, 0.31);
      expect(fusion.visionOnlyMinConfidence, 0.52);
      expect(fusion.dangerMm, 450);
    });
  });

  group('güven katmanları (ObstacleDetectionFilter)', () {
    late ObstacleDetectionFilter filter;

    List<Detection> twice(List<Detection> frame) {
      filter.apply(frame);

      return filter.apply(frame);
    }

    setUp(() => filter = ObstacleDetectionFilter());

    test('yüksek güven: sınıf adı söylenir', () {
      expect(modeOf(twice([det('chair', 0.52)]), 'chair'), NameMode.named);
    });

    test('orta güven: "muhtemelen" (hedged)', () {
      expect(modeOf(twice([det('chair', 0.40)]), 'chair'), NameMode.hedged);
    });

    test('orta güven, mediumStyle=generic: sınıf adsız', () {
      filter = ObstacleDetectionFilter(
        const DetectionPolicy(mediumStyle: MediumStyle.generic),
      );

      expect(modeOf(twice([det('chair', 0.40)]), 'chair'), NameMode.anonymous);
    });

    test('medium altında: ad yok ve tespit engel sayılmaz', () {
      expect(twice([det('chair', 0.30)]), isEmpty);
    });

    test('sınıfa özel yüksek eşik: insan 0.52 yalnızca "muhtemelen"', () {
      expect(modeOf(twice([det('person', 0.52)]), 'person'), NameMode.hedged);
      expect(modeOf(twice([det('person', 0.57)]), 'person'), NameMode.named);
    });

    test('yasaklı sınıf (mikrodalga) genel "engel" olur, sessizce atılmaz', () {
      final out = twice([det('microwave', 0.80)]);

      expect(names(out), ['microwave'], reason: 'mesafe/titreşim için korunur');
      expect(out.single.nameMode, NameMode.anonymous);
    });

    test('yasaklı sınıf düşük güvenle (genericMin altı) atılır', () {
      expect(twice([det('microwave', 0.40)]), isEmpty);
    });

    test('zamansal doğrulama: tek karelik orta güven geçmez, ikinci karede geçer',
        () {
      expect(filter.apply([det('chair', 0.40)]), isEmpty);
      expect(names(filter.apply([det('chair', 0.40)])), ['chair']);
    });

    test('çok yüksek güven doğrulamayı beklemez', () {
      expect(names(filter.apply([det('person', 0.70)])), ['person']);
    });

    test('Danger bandı (<= 500 mm) doğrulamayı atlar; uzak olan beklemek zorunda',
        () {
      filter = ObstacleDetectionFilter(
        DetectionPolicy.defaults,
        (d) => d.className == 'chair' ? 400 : 1500,
      );

      final out = filter.apply([det('chair', 0.40), det('couch', 0.40)]);

      expect(names(out), ['chair'], reason: 'yakın olan hemen, uzak olan sonra');
    });

    test('Danger bandı sınırı dahil (tam 500 mm)', () {
      filter = ObstacleDetectionFilter(DetectionPolicy.defaults, (_) => 500);

      expect(filter.apply([det('chair', 0.40)]), isNotEmpty);
    });

    test('pencere kayar ve reset geçmişi siler', () {
      filter.apply([det('chair', 0.5)]);
      expect(names(filter.apply([det('chair', 0.5)])), ['chair']);

      filter.reset();

      expect(filter.apply([det('chair', 0.5)]), isEmpty);
    });
  });

  group('füzyon ve anons metni', () {
    final now = DateTime(2026, 1, 1, 12);
    const formatter = ObstacleAnnouncementFormatter();

    DistanceReading tof(TofSide side, int mm) => DistanceReading(
          side: side,
          status: RangeStatus.valid,
          timestamp: now,
          distanceMm: mm,
        );

    test('adlı tespit: "Solda sandalye"', () {
      final result = SensorFusionEvaluator().evaluate(
        now: now,
        left: tof(TofSide.left, 450),
        detections: [det('chair', 0.6, left: 0.0, right: 0.3)],
      );
      final text = formatter.format(result.single)!.text;

      expect(text, contains('sandalye'));
      expect(text, isNot(contains('muhtemelen')));
    });

    test('hedged tespit: "muhtemelen sandalye"', () {
      final result = SensorFusionEvaluator().evaluate(
        now: now,
        left: tof(TofSide.left, 450),
        detections: [det('chair', 0.4, left: 0.0, right: 0.3).withNameMode(NameMode.hedged)],
      );

      expect(result.single.hedged, isTrue);
      expect(formatter.format(result.single)!.text, contains('muhtemelen sandalye'));
    });

    test('anonim tespit ve ToF-only: yalnızca "engel"', () {
      final fused = SensorFusionEvaluator().evaluate(
        now: now,
        left: tof(TofSide.left, 450),
        detections: [det('microwave', 0.9, left: 0.0, right: 0.3).withNameMode(NameMode.anonymous)],
      );
      final tofOnly = SensorFusionEvaluator().evaluate(
        now: now,
        left: tof(TofSide.left, 450),
      );

      for (final obstacle in [fused.single, tofOnly.single]) {
        expect(obstacle.className, isNull);

        final text = formatter.format(obstacle)!.text;

        expect(text, contains('engel'));
        expect(text, isNot(contains('mikrodalga')));
        expect(text, isNot(contains('microwave')));
      }

      expect(tofOnly.single.source, ObstacleSource.tofOnly);
      expect(fused.single.level, ThreatLevel.danger);
      expect(fused.single.direction, Direction.left);
    });
  });

  group('PolicyDetector', () {
    test('ham tespitler korunur, obstacleDetections katmanlara ayrılır', () async {
      final inner = FakeDetector()
        ..autoResult = [det('microwave', 0.9), det('person', 0.8)];
      final detector = PolicyDetector(inner, DetectionPolicy.defaults);

      final result = (await detector.detect(Uint8List.fromList([1])))!;

      expect(names(result.detections), ['microwave', 'person']);
      expect(modeOf(result.obstacleDetections, 'person'), NameMode.named);
      expect(modeOf(result.obstacleDetections, 'microwave'), NameMode.anonymous);
    });

    test('DetectionResult: politika yoksa obstacleDetections ham listedir', () {
      final raw = [det('microwave', 0.9)];
      final result = DetectionResult(
        detections: raw,
        timings: const StageTimings(inference: Duration.zero),
      );

      expect(result.obstacleDetections, same(raw));
    });
  });
}
