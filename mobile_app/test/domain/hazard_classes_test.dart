import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/vision/policy_detector.dart';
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
import 'package:mobile_app/domain/services/spatial_haptic_decider.dart';

import '../fakes/fakes.dart';

final _now = DateTime(2026, 1, 1, 12);

final Map<String, dynamic> _json =
    jsonDecode(File('assets/config/detection_policy.json').readAsStringSync())
        as Map<String, dynamic>;

/// The EyeCon-model classes (trained, untrained, hazard) are data in the JSON:
/// every rule below runs on the policy as the app loads it.
final DetectionPolicy _policy = DetectionPolicy.fromJson(_json);

/// Classes 80-83 of the EyeCon model: the only ones that were trained.
const _trained = ['stairs_up', 'stairs_down', 'curb', 'pole'];

/// Classes 84-88: the model has names for them but saw no training data.
const _untrained = [
  'sign',
  'pothole',
  'open_manhole',
  'barrier_bollard',
  'trash_bin',
];

const _hazards = ['stairs_down'];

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

    setUp(() => filter = ObstacleDetectionFilter(_policy));

    test('Danger: >= high, lower half, seen in 2 of 3 frames', () {
      // stairs_down high = 0.60: the first frame passes but is only Warning.
      final first = filter.apply([_det('stairs_down', 0.65)]);

      expect(first.single.hazardLevel, ThreatLevel.warning);

      final second = filter.apply([_det('stairs_down', 0.65)]);

      expect(second.single.hazardLevel, ThreatLevel.danger);
      expect(second.single.nameMode, NameMode.named);
    });

    test('just below high confidence is never Danger (hedged Warning)', () {
      filter.apply([_det('stairs_down', 0.58)]);

      final out = filter.apply([_det('stairs_down', 0.58)]);

      expect(out.single.hazardLevel, ThreatLevel.warning);
      expect(out.single.nameMode, NameMode.hedged);
    });

    test('Danger immediately at very high confidence', () {
      final out = filter.apply([_det('stairs_down', 0.85)]);

      expect(out.single.hazardLevel, ThreatLevel.danger);
    });

    test('0.60..0.80 single frame passes but is only Warning', () {
      final out = filter.apply([_det('stairs_down', 0.70)]);

      expect(out.single.hazardLevel, ThreatLevel.warning);
      expect(out.single.nameMode, NameMode.named);
    });

    test('box centre in the upper half is never Danger', () {
      final out = filter.apply([
        _det('stairs_down', 0.90, top: 0.05, bottom: 0.45),
      ]);

      expect(out.single.hazardLevel, ThreatLevel.warning);
    });

    test('the lower-half limit is the box centre at 0.5', () {
      final at = ObstacleDetectionFilter(
        _policy,
      ).apply([_det('stairs_down', 0.90, top: 0.4, bottom: 0.6)]);
      final above = ObstacleDetectionFilter(
        _policy,
      ).apply([_det('stairs_down', 0.90, top: 0.3, bottom: 0.69)]);

      expect(at.single.hazardLevel, ThreatLevel.danger);
      expect(above.single.hazardLevel, ThreatLevel.warning);
    });

    test('medium confidence: Warning with a hedged name, after 2 of 3', () {
      expect(filter.apply([_det('stairs_down', 0.45)]), isEmpty);

      final out = filter.apply([_det('stairs_down', 0.45)]);

      expect(out.single.hazardLevel, ThreatLevel.warning);
      expect(out.single.nameMode, NameMode.hedged);
    });

    test('a hazard stays hedged (not anonymous) with mediumStyle generic', () {
      final generic = ObstacleDetectionFilter(
        DetectionPolicy.fromJson({..._json, 'mediumStyle': 'generic'}),
      )..apply([_det('stairs_down', 0.45)]);
      final out = generic.apply([_det('stairs_down', 0.45)]);

      expect(out.single.nameMode, NameMode.hedged);
    });

    test('below medium confidence: dropped', () {
      filter.apply([_det('stairs_down', 0.30)]);

      expect(filter.apply([_det('stairs_down', 0.30)]), isEmpty);
    });

    test('a distance estimate does not skip the confirmation for a hazard', () {
      final near = ObstacleDetectionFilter(_policy, (_) => 300);

      expect(near.apply([_det('stairs_down', 0.45)]), isEmpty);
    });

    test('the other trained classes never get a hazardLevel', () {
      final out = filter.apply([
        _det('chair', 0.90),
        _det('stairs_up', 0.90, left: 0.0, right: 0.2),
        _det('pole', 0.90, left: 0.7, right: 0.8),
        _det('curb', 0.90, left: 0.8, right: 0.95),
      ]);

      expect(out, hasLength(4));
      expect(out.every((d) => d.hazardLevel == null), isTrue);
    });
  });

  group('untrained classes 84-88 (sign ... trash_bin)', () {
    List<Detection> everyUntrained(double confidence, {double top = 0.55}) => [
      for (var i = 0; i < _untrained.length; i++)
        _det(
          _untrained[i],
          confidence,
          top: top,
          left: i * 0.19,
          right: i * 0.19 + 0.18,
        ),
    ];

    test('the filter drops them at any confidence, in any frame count', () {
      final filter = ObstacleDetectionFilter(_policy);

      for (final confidence in [0.30, 0.45, 0.65, 0.99]) {
        for (var frame = 0; frame < 4; frame++) {
          expect(
            filter.apply(everyUntrained(confidence)),
            isEmpty,
            reason: 'confidence $confidence frame $frame',
          );
        }
      }
    });

    test('no generic "engel" either (unlike ignoredClasses)', () {
      // microwave is in ignoredClasses and still becomes anonymous at >= 0.45.
      final filter = ObstacleDetectionFilter(_policy);
      final out = filter.apply([
        _det('microwave', 0.9),
        ..._untrained.map((n) => _det(n, 0.99)),
      ]);

      expect(out.map((d) => d.className), ['microwave']);
      expect(out.single.nameMode, NameMode.anonymous);
    });

    test('they are not allowed, not hazards and have no class threshold', () {
      final policy = _policy;

      for (final name in _untrained) {
        expect(policy.isUntrained(name), isTrue, reason: name);
        expect(policy.isObstacleClass(name), isFalse, reason: name);
        expect(policy.isHazardClass(name), isFalse, reason: name);
        expect(policy.obstacleClasses.contains(name), isFalse, reason: name);
        expect(policy.classHighConfidence.containsKey(name), isFalse);
      }

      expect(policy.untrainedClasses, _untrained.toSet());
    });

    test('PolicyDetector removes them from raw and obstacle lists', () async {
      final inner = FakeDetector()
        ..autoResult = [
          ..._untrained.map((n) => _det(n, 0.99)),
          _det('person', 0.9),
        ];
      final detector = PolicyDetector(inner, _policy);
      final result = (await detector.detect(Uint8List.fromList([1])))!;

      expect(result.detections.map((d) => d.className), ['person']);
      expect(result.obstacleDetections.map((d) => d.className), ['person']);
    });

    test(
      'no obstacle, no announcement and no haptics reach the user',
      () async {
        final inner = FakeDetector()..autoResult = everyUntrained(0.99);
        final detector = PolicyDetector(inner, _policy);
        final evaluator = SensorFusionEvaluator(
          config: _policy.toFusionConfig(),
        );
        const formatter = ObstacleAnnouncementFormatter();

        for (var frame = 0; frame < 4; frame++) {
          final result = (await detector.detect(Uint8List.fromList([1])))!;
          final obstacles = evaluator.evaluate(
            now: _now,
            left: _tof(TofSide.left, 3000),
            right: _tof(TofSide.right, 3000),
            detections: result.obstacleDetections,
          );

          expect(result.detections, isEmpty);
          expect(obstacles, isEmpty);
          expect(obstacles.map(formatter.format), isEmpty);
          expect(const SpatialHapticDecider().decide(obstacles), isEmpty);
        }
      },
    );

    test('they stay silent next to a real ToF obstacle (no naming)', () {
      final evaluator = SensorFusionEvaluator(config: _policy.toFusionConfig());
      final kept = ObstacleDetectionFilter(_policy).apply(everyUntrained(0.99));
      final result = evaluator.evaluate(
        now: _now,
        left: _tof(TofSide.left, 400),
        detections: kept,
      );

      expect(result.single.source, ObstacleSource.tofOnly);
      expect(result.single.className, isNull);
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
        detections: [hazard('stairs_down', ThreatLevel.danger)],
      );

      expect(result, hasLength(1));
      expect(result.single.level, ThreatLevel.danger);
      expect(result.single.source, ObstacleSource.visionOnly);
      expect(result.single.className, 'stairs_down');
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
          hazard('stairs_down', ThreatLevel.warning, left: 0.05, right: 0.3),
        ],
      );
      final tof = result.where((o) => o.source == ObstacleSource.tofOnly);

      expect(tof, hasLength(1));
      expect(tof.single.className, isNull);
      expect(tof.single.distanceMm, 400);
      expect(
        result.where((o) => o.className == 'stairs_down'),
        hasLength(1),
        reason: 'the hazard is reported on its own',
      );
    });

    test('medium confidence: Warning, hedged', () {
      final result = evaluator.evaluate(
        now: _now,
        detections: [
          hazard(
            'stairs_down',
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
          hazard('stairs_down', ThreatLevel.danger, left: 0.0, right: 0.2),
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

    test('Danger: "Dikkat! Önde merdiven aşağı", no distance', () {
      final text = formatter
          .format(obstacle('stairs_down', ThreatLevel.danger))!
          .text;

      expect(text, 'Dikkat! Önde merdiven aşağı');
    });

    test('Warning, hedged: "Önde muhtemelen merdiven aşağı"', () {
      final text = formatter
          .format(obstacle('stairs_down', ThreatLevel.warning, hedged: true))!
          .text;

      expect(text, 'Önde muhtemelen merdiven aşağı');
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

    test('the 9 Turkish names stay in the table (5 are UNTRAINED)', () {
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
        formatter.format(obstacle('stairs_down', ThreatLevel.none)),
        isNull,
        reason: 'level none produces no announcement',
      );

      final evaluator = SensorFusionEvaluator();

      expect(evaluator.evaluate(now: _now), isEmpty);

      for (final name in [..._trained, ..._untrained]) {
        final text = formatter.labelForClass(name);

        expect(text, isNot(contains('güvenli')));
        expect(text, isNot(contains('yok')));
        expect(text, isNot(contains('açık yol')));
      }
    });
  });

  group('policy entries for the 89-class model', () {
    test('only the 4 trained classes are allowed, with raised thresholds', () {
      final policy = _policy;

      for (final name in _trained) {
        expect(policy.isObstacleClass(name), isTrue, reason: name);
        expect(policy.classHighConfidence.containsKey(name), isTrue);
      }

      expect(policy.classHighConfidence['stairs_up'], 0.60);
      expect(policy.classHighConfidence['stairs_down'], 0.60);
      expect(policy.classHighConfidence['curb'], 0.60);
      expect(policy.classHighConfidence['pole'], 0.55);
      expect(policy.hazardClasses, {'stairs_down'});
      expect(policy.isHazardClass('stairs_down'), isTrue);
      expect(policy.isHazardClass('curb'), isFalse);
      expect(policy.isHazardClass('chair'), isFalse);
      expect(policy.isHazardClass('pothole'), isFalse);
      expect(policy.isHazardClass('open_manhole'), isFalse);
    });

    test(
      'EyeCon classes are data: JSON carries them, compiled defaults do not',
      () {
        const defaults = DetectionPolicy();

        expect(defaults.hazardClasses, isEmpty);
        expect(defaults.untrainedClasses, isEmpty);
        expect(
          defaults.obstacleClasses.intersection(_trained.toSet()),
          isEmpty,
          reason: 'a new model must change the JSON only',
        );
        expect(_policy.hazardClasses, _hazards.toSet());
        expect(_policy.untrainedClasses, _untrained.toSet());
      },
    );

    test('JSON lists are consistent', () {
      expect(
        _policy.hazardClasses.difference(_policy.obstacleClasses),
        isEmpty,
      );
      expect(
        _policy.untrainedClasses.intersection(_policy.obstacleClasses),
        isEmpty,
      );
      expect(
        _policy.untrainedClasses.intersection(_policy.hazardClasses),
        isEmpty,
      );
      expect(
        _policy.classHighConfidence.keys.toSet().difference(
          _policy.obstacleClasses,
        ),
        isEmpty,
        reason: 'a class threshold without an allowed class is dead data',
      );
      expect(_policy.hazardInstantConfidence, 0.80);
      expect(_policy.hazardMinCenterY, 0.5);
    });

    test('forProfile keeps the hazard and untrained settings', () {
      const policy = DetectionPolicy(
        hazardClasses: {'stairs_down'},
        untrainedClasses: {'sign'},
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
      expect(effective.hazardClasses, {'stairs_down'});
      expect(effective.untrainedClasses, {'sign'});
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

    test(
      'the filter yields the same detections with or without hazard/untrained rules',
      () {
        final withHazards = ObstacleDetectionFilter(_policy);
        final without = ObstacleDetectionFilter(
          const DetectionPolicy(hazardClasses: {}, untrainedClasses: {}),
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
      },
    );

    test('the evaluator reports no hazard obstacle for them', () {
      final filter = ObstacleDetectionFilter(_policy);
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

  group('try4 classes 87-88 (barrier_bollard, trash_bin): eyecon89 only', () {
    const try4Trained = ['barrier_bollard', 'trash_bin'];
    const neverTrained = ['sign', 'pothole', 'open_manhole'];
    const otherProfiles = [
      ModelProfile.fast,
      ModelProfile.balanced,
      ModelProfile.accurate,
    ];
    final eyecon = _policy.forProfile(ModelProfile.eyecon89);

    List<Detection> sideBySide(List<String> names, double confidence) => [
      for (var i = 0; i < names.length; i++)
        _det(names[i], confidence, left: i * 0.19, right: i * 0.19 + 0.18),
    ];

    test('the global policy and the other profiles still drop all 5', () {
      for (final profile in otherProfiles) {
        final policy = _policy.forProfile(profile);

        expect(policy.untrainedClasses, _untrained.toSet(), reason: '$profile');

        for (final name in _untrained) {
          expect(policy.isObstacleClass(name), isFalse, reason: '$profile');
        }

        final filter = ObstacleDetectionFilter(policy);

        for (var frame = 0; frame < 3; frame++) {
          expect(filter.apply(sideBySide(_untrained, 0.99)), isEmpty);
        }
      }
    });

    test('eyecon89: only 87-88 leave untrainedClasses, with 0.60', () {
      expect(eyecon.untrainedClasses, neverTrained.toSet());

      for (final name in try4Trained) {
        expect(eyecon.isUntrained(name), isFalse, reason: name);
        expect(eyecon.isObstacleClass(name), isTrue, reason: name);
        expect(eyecon.isHazardClass(name), isFalse, reason: name);
        expect(eyecon.highFor(name), 0.60, reason: name);
      }

      for (final name in neverTrained) {
        expect(eyecon.isUntrained(name), isTrue, reason: name);
        expect(eyecon.isObstacleClass(name), isFalse, reason: name);
      }

      // Everything else is the global policy unchanged.
      for (final name in [..._trained, 'person', 'chair']) {
        expect(eyecon.highFor(name), _policy.highFor(name), reason: name);
        expect(eyecon.isObstacleClass(name), isTrue, reason: name);
      }

      expect(eyecon.hazardClasses, _policy.hazardClasses);
      expect(eyecon.ignoredClasses, _policy.ignoredClasses);
      expect(eyecon.highConfidence, _policy.highConfidence);
      expect(eyecon.modelConfidence, _policy.modelConfidence);
    });

    test('eyecon89 filter: named >= 0.60, hedged below; 84-86 dropped', () {
      final filter = ObstacleDetectionFilter(eyecon);

      filter.apply(sideBySide([...try4Trained, ...neverTrained], 0.65));

      final named = filter.apply(
        sideBySide([...try4Trained, ...neverTrained], 0.65),
      );

      expect(named.map((d) => d.className).toSet(), try4Trained.toSet());
      expect(named.every((d) => d.nameMode == NameMode.named), isTrue);

      final hedgedFilter = ObstacleDetectionFilter(eyecon);

      hedgedFilter.apply(sideBySide(try4Trained, 0.55));

      final hedged = hedgedFilter.apply(sideBySide(try4Trained, 0.55));

      expect(hedged, hasLength(2));
      expect(hedged.every((d) => d.nameMode == NameMode.hedged), isTrue);
    });

    test('eyecon89 PolicyDetector keeps 87-88 and removes 84-86', () async {
      final inner = FakeDetector()
        ..autoResult = [
          ..._untrained.map((n) => _det(n, 0.99)),
          _det('person', 0.9),
        ];
      final result = (await PolicyDetector(
        inner,
        eyecon,
      ).detect(Uint8List.fromList([1])))!;

      expect(result.detections.map((d) => d.className).toSet(), {
        'barrier_bollard',
        'trash_bin',
        'person',
      });
    });

    test('spoken like the other EyeCon classes (Turkish names)', () {
      const formatter = ObstacleAnnouncementFormatter();
      expect(formatter.labelForClass('barrier_bollard'), 'bariyer');
      expect(formatter.labelForClass('trash_bin'), 'çöp kutusu');
    });

    test('a profile without trainedClasses keeps forProfile identity', () {
      for (final profile in otherProfiles) {
        expect(_policy.forProfile(profile), same(_policy));
      }
    });
  });
}
