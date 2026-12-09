import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_formatter.dart';
import 'package:mobile_app/domain/services/obstacle_detection_filter.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

final _now = DateTime(2026, 1, 1, 12);

const _newClasses = [
  'stairs_up',
  'stairs_down',
  'curb',
  'pole',
  'sign',
  'pothole',
  'open_manhole',
  'barrier_bollard',
  'trash_bin',
];

const _hazards = ['stairs_down', 'open_manhole', 'pothole'];

/// Box whose centre is in the lower half (top 0.55..bottom 0.95) unless [top]
/// and [bottom] say otherwise.
Detection _det(
  String name,
  double confidence, {
  double top = 0.55,
  double bottom = 0.95,
  double left = 0.4,
  double right = 0.6,
}) => Detection(
  className: name,
  confidence: confidence,
  box: BoundingBox(left: left, top: top, right: right, bottom: bottom),
);

Detection? _only(List<Detection> list, String name) {
  final found = list.where((d) => d.className == name).toList();

  return found.isEmpty ? null : found.single;
}

DistanceReading _tof(TofSide side, int mm) => DistanceReading(
  side: side,
  status: RangeStatus.valid,
  timestamp: _now,
  distanceMm: mm,
);

void main() {
  group('hazard rules (ObstacleDetectionFilter)', () {
    late ObstacleDetectionFilter filter;

    setUp(() => filter = ObstacleDetectionFilter());

    test('Danger: >= high, lower half, seen in 2 of 3 frames', () {
      // 0.55 >= open_manhole high (0.50) but < instant (0.60): needs the history.
      final first = filter.apply([_det('open_manhole', 0.55)]);

      expect(first, isEmpty, reason: 'one frame at 0.55 is not enough');

      final second = filter.apply([_det('open_manhole', 0.55)]);

      expect(second.single.hazardLevel, ThreatLevel.danger);
      expect(second.single.nameMode, NameMode.named);
    });

    test('Danger immediately at very high confidence', () {
      final out = filter.apply([_det('pothole', 0.85)]);

      expect(out.single.hazardLevel, ThreatLevel.danger);
    });

    test('0.60..0.80 single frame passes but is only Warning', () {
      final out = filter.apply([_det('stairs_down', 0.70)]);

      expect(out.single.hazardLevel, ThreatLevel.warning);
      expect(out.single.nameMode, NameMode.named);
    });

    test('box centre in the upper half is never Danger', () {
      final out = filter.apply([
        _det('open_manhole', 0.90, top: 0.05, bottom: 0.45),
      ]);

      expect(out.single.hazardLevel, ThreatLevel.warning);
    });

    test('the lower-half limit is the box centre at 0.5', () {
      final at = ObstacleDetectionFilter().apply([
        _det('pothole', 0.90, top: 0.4, bottom: 0.6),
      ]);
      final above = ObstacleDetectionFilter().apply([
        _det('pothole', 0.90, top: 0.3, bottom: 0.69),
      ]);

      expect(at.single.hazardLevel, ThreatLevel.danger);
      expect(above.single.hazardLevel, ThreatLevel.warning);
    });

    test('medium confidence: Warning with a hedged name, after 2 of 3', () {
      expect(filter.apply([_det('pothole', 0.45)]), isEmpty);

      final out = filter.apply([_det('pothole', 0.45)]);

      expect(out.single.hazardLevel, ThreatLevel.warning);
      expect(out.single.nameMode, NameMode.hedged);
    });

    test('a hazard stays hedged (not anonymous) with mediumStyle generic', () {
      final generic = ObstacleDetectionFilter(
        const DetectionPolicy(mediumStyle: MediumStyle.generic),
      )..apply([_det('open_manhole', 0.45)]);
      final out = generic.apply([_det('open_manhole', 0.45)]);

      expect(out.single.nameMode, NameMode.hedged);
    });

    test('below medium confidence: dropped', () {
      filter.apply([_det('open_manhole', 0.30)]);

      expect(filter.apply([_det('open_manhole', 0.30)]), isEmpty);
    });

    test('a distance estimate does not skip the confirmation for a hazard', () {
      final near = ObstacleDetectionFilter(
        DetectionPolicy.defaults,
        (_) => 300,
      );

      expect(near.apply([_det('pothole', 0.55)]), isEmpty);
    });

    test('non-hazard classes never get a hazardLevel', () {
      final out = filter.apply([
        _det('chair', 0.90),
        _det('pole', 0.90, left: 0.0, right: 0.2),
        _det('curb', 0.90, left: 0.7, right: 0.9),
      ]);

      expect(out, hasLength(3));
      expect(out.every((d) => d.hazardLevel == null), isTrue);
    });
  });

  group('hazard fusion (SensorFusionEvaluator)', () {
    late SensorFusionEvaluator evaluator;

    setUp(() => evaluator = SensorFusionEvaluator());

    Detection hazard(
      String name,
      ThreatLevel level, {
      NameMode mode = NameMode.named,
      double left = 0.4,
      double right = 0.6,
      double confidence = 0.8,
    }) => Detection(
      className: name,
      confidence: confidence,
      box: BoundingBox(left: left, top: 0.55, right: right, bottom: 0.95),
      nameMode: mode,
      hazardLevel: level,
    );

    test('Danger without distance or band, even with no ToF at all', () {
      final result = evaluator.evaluate(
        now: _now,
        detections: [hazard('open_manhole', ThreatLevel.danger)],
      );

      expect(result, hasLength(1));
      expect(result.single.level, ThreatLevel.danger);
      expect(result.single.source, ObstacleSource.visionOnly);
      expect(result.single.className, 'open_manhole');
      expect(result.single.distanceMm, isNull);
      expect(result.single.estimatedBand, isNull);
      expect(result.single.direction, Direction.center);
    });

    test('a "clear" ToF reading does not suppress the hazard', () {
      final result = evaluator.evaluate(
        now: _now,
        left: _tof(TofSide.left, 3000),
        right: _tof(TofSide.right, 3000),
        detections: [hazard('stairs_down', ThreatLevel.danger)],
      );

      expect(result.single.level, ThreatLevel.danger);
      expect(result.single.className, 'stairs_down');
    });

    test('the ToF reading ahead is not named after the hazard', () {
      final result = evaluator.evaluate(
        now: _now,
        left: _tof(TofSide.left, 400),
        detections: [
          hazard('pothole', ThreatLevel.warning, left: 0.05, right: 0.3),
        ],
      );
      final tof = result.where((o) => o.source == ObstacleSource.tofOnly);

      expect(tof, hasLength(1));
      expect(tof.single.className, isNull);
      expect(tof.single.distanceMm, 400);
      expect(
        result.where((o) => o.className == 'pothole'),
        hasLength(1),
        reason: 'the hazard is reported on its own',
      );
    });

    test('medium confidence: Warning, hedged', () {
      final result = evaluator.evaluate(
        now: _now,
        detections: [
          hazard(
            'pothole',
            ThreatLevel.warning,
            mode: NameMode.hedged,
            confidence: 0.45,
          ),
        ],
      );

      expect(result.single.level, ThreatLevel.warning);
      expect(result.single.hedged, isTrue);
    });

    test('direction comes from the box position', () {
      final result = evaluator.evaluate(
        now: _now,
        detections: [
          hazard('pothole', ThreatLevel.danger, left: 0.0, right: 0.2),
        ],
      );

      expect(result.single.direction, Direction.left);
    });
  });

  group('hazard wording', () {
    const formatter = ObstacleAnnouncementFormatter();

    FusedObstacle obstacle(
      String name,
      ThreatLevel level, {
      Direction direction = Direction.center,
      bool hedged = false,
    }) => FusedObstacle(
      direction: direction,
      level: level,
      source: ObstacleSource.visionOnly,
      className: name,
      hedged: hedged,
    );

    test('Danger: "Dikkat! Önde açık rögar", no distance', () {
      final text = formatter
          .format(obstacle('open_manhole', ThreatLevel.danger))!
          .text;

      expect(text, 'Dikkat! Önde açık rögar');
    });

    test('Warning, hedged: "Önde muhtemelen çukur"', () {
      final text = formatter
          .format(obstacle('pothole', ThreatLevel.warning, hedged: true))!
          .text;

      expect(text, 'Önde muhtemelen çukur');
    });

    test('side wording', () {
      expect(
        formatter
            .format(
              obstacle(
                'stairs_down',
                ThreatLevel.danger,
                direction: Direction.left,
              ),
            )!
            .text,
        'Dikkat! Solda merdiven aşağı',
      );
    });

    test('the 9 spoken names', () {
      const expected = {
        'stairs_up': 'merdiven yukarı',
        'stairs_down': 'merdiven aşağı',
        'curb': 'kaldırım kenarı',
        'pole': 'direk',
        'sign': 'tabela',
        'pothole': 'çukur',
        'open_manhole': 'açık rögar',
        'barrier_bollard': 'bariyer',
        'trash_bin': 'çöp kutusu',
      };

      for (final e in expected.entries) {
        expect(formatter.labelForClass(e.key), e.value);
      }
    });

    test('absence is never spoken: no obstacle, no assurance wording', () {
      expect(
        formatter.format(obstacle('pothole', ThreatLevel.none)),
        isNull,
        reason: 'level none produces no announcement',
      );

      final evaluator = SensorFusionEvaluator();

      expect(evaluator.evaluate(now: _now), isEmpty);

      for (final name in _newClasses) {
        final text = formatter.labelForClass(name);

        expect(text, isNot(contains('güvenli')));
        expect(text, isNot(contains('yok')));
        expect(text, isNot(contains('açık yol')));
      }
    });
  });

  group('policy entries for the 89-class model', () {
    test('9 classes are allowed with a placeholder high threshold', () {
      const policy = DetectionPolicy.defaults;

      for (final name in _newClasses) {
        expect(policy.isObstacleClass(name), isTrue, reason: name);
        expect(policy.classHighConfidence.containsKey(name), isTrue);
      }

      expect(policy.hazardClasses, _hazards.toSet());
      expect(_hazards.every(policy.isHazardClass), isTrue);
      expect(policy.isHazardClass('curb'), isFalse);
      expect(policy.isHazardClass('chair'), isFalse);
    });

    test('JSON file matches the compiled hazard defaults', () {
      final fromFile = DetectionPolicy.fromJsonString(
        File('assets/config/detection_policy.json').readAsStringSync(),
      );
      const defaults = DetectionPolicy.defaults;

      expect(fromFile.hazardClasses, defaults.hazardClasses);
      expect(
        fromFile.hazardInstantConfidence,
        defaults.hazardInstantConfidence,
      );
      expect(fromFile.hazardMinCenterY, defaults.hazardMinCenterY);
    });

    test('forProfile keeps the hazard settings', () {
      const policy = DetectionPolicy(
        hazardClasses: {'pothole'},
        hazardInstantConfidence: 0.9,
        hazardMinCenterY: 0.6,
        modelProfiles: {
          ModelProfile.balanced: ModelProfileConfig(
            label: 'x',
            modelPath: 'assets/models/variants/x.tflite',
            overrides: {'highConfidence': 0.7},
          ),
        },
      );
      final effective = policy.forProfile(ModelProfile.balanced);

      expect(effective.highConfidence, 0.7);
      expect(effective.hazardClasses, {'pothole'});
      expect(effective.hazardInstantConfidence, 0.9);
      expect(effective.hazardMinCenterY, 0.6);
    });
  });

  group('inert for COCO-only (baseline) detections', () {
    // Everything the baseline yolo26n_w8a32 can output has no hazard class, so
    // the hazard code must change nothing.
    const baselineNames = [
      'person',
      'chair',
      'laptop',
      'backpack',
      'couch',
      'dining table',
      'bottle',
      'microwave',
      'tv',
      'bench',
    ];

    List<Detection> frame(double confidence) => [
      for (var i = 0; i < baselineNames.length; i++)
        _det(
          baselineNames[i],
          confidence,
          left: i * 0.09,
          right: i * 0.09 + 0.08,
        ),
    ];

    test('the filter yields the same detections with or without hazards', () {
      final withHazards = ObstacleDetectionFilter();
      final without = ObstacleDetectionFilter(
        const DetectionPolicy(hazardClasses: {}),
      );

      for (final confidence in [0.30, 0.45, 0.55, 0.65, 0.90]) {
        for (var repeat = 0; repeat < 3; repeat++) {
          final a = withHazards.apply(frame(confidence));
          final b = without.apply(frame(confidence));

          expect(
            a.map((d) => '${d.className}:${d.nameMode.name}').toList(),
            b.map((d) => '${d.className}:${d.nameMode.name}').toList(),
          );
          expect(a.every((d) => d.hazardLevel == null), isTrue);
        }
      }
    });

    test('the evaluator reports no hazard obstacle for them', () {
      final filter = ObstacleDetectionFilter();
      final evaluator = SensorFusionEvaluator();

      filter.apply(frame(0.9));

      final kept = filter.apply(frame(0.9));
      final result = evaluator.evaluate(now: _now, detections: kept);

      expect(kept, isNotEmpty);
      expect(result.where((o) => _hazards.contains(o.className)), isEmpty);
      expect(
        result.every((o) => o.level == ThreatLevel.info),
        isTrue,
        reason: 'vision-only baseline detections stay Info',
      );
      expect(_only(kept, 'person'), isNotNull);
    });
  });
}
