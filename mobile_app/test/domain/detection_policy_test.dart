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
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_formatter.dart';
import 'package:mobile_app/domain/services/obstacle_detection_filter.dart';
import 'package:mobile_app/domain/services/sensor_fusion_evaluator.dart';

import '../fakes/fakes.dart';

Detection det(
  String name,
  double confidence, {
  double left = 0.1,
  double right = 0.5,
}) => Detection(
  className: name,
  confidence: confidence,
  box: BoundingBox(left: left, top: 0.1, right: right, bottom: 0.9),
);

List<String> names(List<Detection> list) =>
    list.map((d) => d.className).toList();

NameMode? modeOf(List<Detection> list, String name) {
  for (final d in list) {
    if (d.className == name) return d.nameMode;
  }

  return null;
}

void main() {
  group('DetectionPolicy', () {
    test(
      'assets/config/detection_policy.json derlenmiş varsayılanlarla aynıdır',
      () {
        final file = File('assets/config/detection_policy.json');
        final fromFile = DetectionPolicy.fromJsonString(
          file.readAsStringSync(),
        );
        const defaults = DetectionPolicy.defaults;

        expect(fromFile.modelConfidence, defaults.modelConfidence);
        expect(fromFile.overlayMinConfidence, defaults.overlayMinConfidence);
        expect(fromFile.mediumConfidence, defaults.mediumConfidence);
        expect(fromFile.highConfidence, defaults.highConfidence);
        expect(fromFile.mediumStyle, defaults.mediumStyle);
        expect(fromFile.genericMinConfidence, defaults.genericMinConfidence);
        expect(
          fromFile.visionOnlyMinConfidence,
          defaults.visionOnlyMinConfidence,
        );
        expect(fromFile.dangerBypassMm, defaults.dangerBypassMm);
        // The JSON may add classes of a custom model (EyeCon variant: data only,
        // see hazard_classes_test.dart); every compiled COCO entry must match.
        for (final e in defaults.classHighConfidence.entries) {
          expect(fromFile.classHighConfidence[e.key], e.value, reason: e.key);
        }
        expect(
          fromFile.obstacleClasses.containsAll(defaults.obstacleClasses),
          isTrue,
        );
        expect(fromFile.ignoredClasses, defaults.ignoredClasses);
        expect(fromFile.smoothingWindow, defaults.smoothingWindow);
        expect(fromFile.smoothingRequired, defaults.smoothingRequired);
        expect(fromFile.instantConfidence, defaults.instantConfidence);
        expect(fromFile.defaultModelProfile, defaults.defaultModelProfile);
        expect(fromFile.powerModeProfiles, defaults.powerModeProfiles);
        expect(
          fromFile.confidenceScaleByModel,
          defaults.confidenceScaleByModel,
        );
        expect(
          fromFile.confidenceScaleEnabled,
          defaults.confidenceScaleEnabled,
        );

        for (final profile in ModelProfile.values) {
          expect(
            fromFile.modelPathFor(profile),
            defaults.modelPathFor(profile),
          );
          expect(
            fromFile.modelProfiles[profile]!.overrides,
            defaults.modelProfiles[profile]!.overrides,
          );
        }
      },
    );

    List<DetectionPolicy> profilePolicies() => [
      DetectionPolicy.defaults,
      DetectionPolicy.fromJsonString(
        File('assets/config/detection_policy.json').readAsStringSync(),
      ),
    ];

    test(
      'profil -> model: fast = kalibre yolo26n INT8, balanced (varsayılan) = yolo26n w8a32, accurate = yolo26s w8a32',
      () {
        for (final policy in profilePolicies()) {
          expect(policy.defaultModelProfile, ModelProfile.balanced);
          expect(
            policy.modelPathFor(ModelProfile.fast),
            'assets/models/variants/yolo26n_int8.tflite',
          );
          expect(
            policy.modelPathFor(ModelProfile.balanced),
            'assets/models/variants/yolo26n_w8a32.tflite',
          );
          expect(
            policy.modelPathFor(ModelProfile.accurate),
            'assets/models/variants/yolo26s_w8a32.tflite',
          );
          expect(
            policy.modelPathFor(ModelProfile.eyecon89),
            'assets/models/variants/yolo26n_eyecon89_w8a32_try4.tflite',
          );
        }
      },
    );

    test(
      'yolo26s_int8 hiçbir profilde yok (yalnızca geliştirici seçicisinde)',
      () {
        for (final policy in profilePolicies()) {
          expect(
            policy.modelProfiles.values.map((p) => p.modelPath),
            isNot(contains('assets/models/variants/yolo26s_int8.tflite')),
          );
        }
      },
    );

    test(
      'her profil modeli pakette gerçekten bulunur; eski varsayılan dosya paketlenmez',
      () {
        for (final policy in profilePolicies()) {
          for (final profile in ModelProfile.values) {
            expect(
              File(policy.modelPathFor(profile)).existsSync(),
              isTrue,
              reason: policy.modelPathFor(profile),
            );
          }
        }

        expect(File('assets/models/yolo26n_int8.tflite').existsSync(), isFalse);
        expect(
          File('pubspec.yaml').readAsStringSync(),
          isNot(contains('assets/models/yolo26n_int8.tflite')),
        );
      },
    );

    test(
      'güç moduna göre profil: Saver ve düşük pil fast; Home ve Full balanced',
      () {
        for (final policy in profilePolicies()) {
          expect(policy.profileForMode(OperatingMode.saver), ModelProfile.fast);
          expect(
            policy.profileForMode(OperatingMode.home),
            ModelProfile.balanced,
          );
          expect(
            policy.profileForMode(OperatingMode.full),
            ModelProfile.balanced,
          );
          expect(
            policy.profileForMode(OperatingMode.full, ModeOverride.lowBattery),
            ModelProfile.fast,
          );
          expect(
            policy.profileForMode(OperatingMode.home, ModeOverride.lowBattery),
            ModelProfile.fast,
          );
        }
      },
    );

    test(
      'critical/offlineReflex geçersiz kılmaları profili etkilemez (mod belirler)',
      () {
        const policy = DetectionPolicy.defaults;

        expect(
          policy.profileForMode(OperatingMode.full, ModeOverride.critical),
          ModelProfile.balanced,
        );
        expect(
          policy.profileForMode(
            OperatingMode.saver,
            ModeOverride.offlineReflex,
          ),
          ModelProfile.fast,
        );
      },
    );

    test(
      'accurate hiçbir güç modundan otomatik seçilmez; JSON yazsa bile yok sayılır',
      () {
        for (final mode in OperatingMode.values) {
          for (final override in ModeOverride.values) {
            expect(
              DetectionPolicy.defaults.profileForMode(mode, override),
              isNot(ModelProfile.accurate),
            );
          }
        }

        final tampered = DetectionPolicy.fromJson({
          'powerModeProfiles': {
            'home': 'accurate',
            'full': 'accurate',
            'saver': 'accurate',
            'lowBattery': 'accurate',
          },
        });

        for (final mode in OperatingMode.values) {
          for (final override in ModeOverride.values) {
            expect(
              tampered.profileForMode(mode, override),
              isNot(ModelProfile.accurate),
            );
          }
        }

        expect(tampered.profileForMode(OperatingMode.saver), ModelProfile.fast);
      },
    );

    test(
      'JSON güç modu eşlemesi değiştirilebilir (tek satırlık geri alma)',
      () {
        final policy = DetectionPolicy.fromJson({
          'powerModeProfiles': {'full': 'fast', 'lowBattery': 'balanced'},
        });

        expect(policy.profileForMode(OperatingMode.full), ModelProfile.fast);
        expect(
          policy.profileForMode(OperatingMode.full, ModeOverride.lowBattery),
          ModelProfile.balanced,
        );
        expect(
          policy.profileForMode(OperatingMode.home),
          ModelProfile.balanced,
          reason: 'verilmeyen anahtar varsayılan kalır',
        );
      },
    );

    test(
      'güven ölçeği kapalı ve her varyant 1.0 (INT8 sıkıştırması tek çarpanla düzeltilemez)',
      () {
        for (final policy in profilePolicies()) {
          expect(policy.confidenceScaleEnabled, isFalse);
          expect(policy.defaultConfidenceScale, 1.0);
          expect(policy.confidenceScaleByModel.values.toSet(), {1.0});
          expect(
            policy.confidenceScaleFor('variants/yolo26n_int8', enabled: true),
            1.0,
          );
        }
      },
    );

    test('bilinmeyen profil adı varsayılan balanced olur', () {
      expect(ModelProfile.parse('nope'), ModelProfile.balanced);
      expect(ModelProfile.parse(null), ModelProfile.balanced);
      expect(ModelProfile.parse('accurate'), ModelProfile.accurate);
      expect(ModelProfile.parse('eyecon89'), ModelProfile.eyecon89);
      expect(ModelProfile.parse('EyeCon89'), ModelProfile.balanced);
    });

    test(
      'eyecon89: JSON label, try4 model, iOS zip; default stays balanced',
      () {
        final policy = DetectionPolicy.fromJsonString(
          File('assets/config/detection_policy.json').readAsStringSync(),
        );
        final config = policy.modelProfiles[ModelProfile.eyecon89]!;

        expect(config.label, 'EyeCon 89 sınıf (try4, elle)');
        expect(
          policy.modelPathFor(ModelProfile.eyecon89),
          'assets/models/variants/yolo26n_eyecon89_w8a32_try4.tflite',
        );
        expect(
          config.iosModelPath,
          'assets/models/ios/yolo26n_eyecon89_try4.mlpackage.zip',
        );
        expect(config.overrides, isEmpty);
        expect(policy.defaultModelProfile, ModelProfile.balanced);
        expect(
          policy.iosModelPathFor(
            'assets/models/variants/yolo26n_eyecon89_w8a32_try4.tflite',
          ),
          config.iosModelPath,
        );

        for (final profile in [
          ModelProfile.fast,
          ModelProfile.balanced,
          ModelProfile.accurate,
        ]) {
          expect(policy.modelProfiles[profile]!.iosModelPath, isNull);
          expect(policy.modelProfiles[profile]!.trainedClasses, isEmpty);
          expect(policy.modelProfiles[profile]!.classHighConfidence, isEmpty);
          expect(policy.iosModelPathFor(policy.modelPathFor(profile)), isNull);
        }

        expect(
          policy.confidenceScaleFor(
            'variants/yolo26n_eyecon89_w8a32_try4',
            enabled: true,
          ),
          1.0,
        );
      },
    );

    test(
      'elle seçilen profiller (accurate, eyecon89, try6, try7) isManualOnly',
      () {
        expect(ModelProfile.values.where((p) => p.isManualOnly).toSet(), {
          ModelProfile.accurate,
          ModelProfile.eyecon89,
          ModelProfile.eyecon89Try6,
          ModelProfile.eyecon89Try7,
        });
      },
    );

    test(
      'eyecon89 hiçbir güç modundan otomatik seçilmez; JSON ya da kod yazsa bile',
      () {
        final tampered = DetectionPolicy.fromJson({
          'powerModeProfiles': {
            'home': 'eyecon89',
            'full': 'eyecon89',
            'saver': 'eyecon89',
            'lowBattery': 'eyecon89',
          },
        });
        const direct = DetectionPolicy(
          powerModeProfiles: {
            'home': ModelProfile.eyecon89,
            'full': ModelProfile.accurate,
            'saver': ModelProfile.eyecon89,
            'lowBattery': ModelProfile.eyecon89,
          },
        );

        for (final policy in [...profilePolicies(), tampered, direct]) {
          for (final mode in OperatingMode.values) {
            for (final override in ModeOverride.values) {
              final picked = policy.profileForMode(mode, override);

              expect(picked.isManualOnly, isFalse, reason: '$mode $override');
            }
          }
        }

        expect(tampered.profileForMode(OperatingMode.saver), ModelProfile.fast);
        expect(
          tampered.profileForMode(OperatingMode.home),
          ModelProfile.balanced,
        );
      },
    );

    test(
      'profil geçersiz kılmaları eşikleri değiştirir, geri kalanı korur',
      () {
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
        expect(
          policy.modelPathFor(ModelProfile.balanced),
          'assets/models/variants/x.tflite',
        );
      },
    );

    List<DetectionPolicy> bothPolicies() => [
      DetectionPolicy.defaults,
      DetectionPolicy.fromJsonString(
        File('assets/config/detection_policy.json').readAsStringSync(),
      ),
    ];

    test(
      'üç ayrı eşik: ham 0.20, overlay 0.40, anons orta 0.40 / yüksek 0.60',
      () {
        for (final policy in bothPolicies()) {
          expect(policy.modelConfidence, 0.20);
          expect(policy.overlayMinConfidence, 0.40);
          expect(policy.mediumConfidence, 0.40);
          expect(policy.highConfidence, 0.60);
        }
      },
    );

    test('model <= overlay <= orta <= yüksek (varsayılan ve JSON)', () {
      for (final policy in bothPolicies()) {
        expect(
          policy.modelConfidence,
          lessThanOrEqualTo(policy.overlayMinConfidence),
        );
        expect(
          policy.overlayMinConfidence,
          lessThanOrEqualTo(policy.mediumConfidence),
        );
        expect(
          policy.mediumConfidence,
          lessThanOrEqualTo(policy.highConfidence),
        );
      }
    });

    test('overlay eşiği orta eşikten büyük olan yapılandırma reddedilir', () {
      expect(
        () => DetectionPolicy.fromJson({
          'overlayMinConfidence': 0.5,
          'mediumConfidence': 0.4,
        }),
        throwsA(isA<AssertionError>()),
      );
    });

    test('sınıfa özel eşikler bu değişiklikte dokunulmadı', () {
      expect(DetectionPolicy.defaults.classHighConfidence, const {
        'person': 0.55,
        'tv': 0.60,
        'refrigerator': 0.60,
        'laptop': 0.55,
        'toilet': 0.55,
        'sink': 0.55,
        'bench': 0.50,
        'potted plant': 0.50,
      });
    });

    test('describe() etkin eşikleri günlük için yazar', () {
      final text = DetectionPolicy.defaults.describe();

      expect(
        text,
        startsWith('model=0.20 overlay=0.40 medium=0.40 high=0.60 '),
      );
      expect(text, contains('person:0.55'));
      expect(text, contains('genel-engel=0.45'));
      expect(text, contains('doğrulama=2/3'));
      expect(text, contains('tehlike<=500mm'));
      expect(text, contains('orta-stil=hedged'));
    });

    test('mikrodalga adı söylenemez, sandalye söylenebilir', () {
      const policy = DetectionPolicy.defaults;

      expect(policy.isObstacleClass('microwave'), isFalse);
      expect(policy.isObstacleClass('chair'), isTrue);
      expect(
        policy.isObstacleClass('banana'),
        isFalse,
        reason: 'izin listesinde yok',
      );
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

    test(
      'eksik JSON alanları varsayılana düşer; mediumStyle okunur; bozuk JSON atar',
      () {
        final policy = DetectionPolicy.fromJson({
          'smoothingRequired': 1,
          'mediumStyle': 'generic',
        });

        expect(policy.smoothingRequired, 1);
        expect(policy.mediumStyle, MediumStyle.generic);
        expect(
          policy.obstacleClasses,
          DetectionPolicy.defaults.obstacleClasses,
        );
        expect(
          () => DetectionPolicy.fromJsonString('{bozuk'),
          throwsFormatException,
        );
      },
    );

    test('füzyon eşikleri politikadan türetilir (Danger bandı dahil)', () {
      final fusion = const DetectionPolicy(
        overlayMinConfidence: 0.25,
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

    test('yüksek güven (>= 0.60): sınıf adı söylenir', () {
      expect(modeOf(twice([det('chair', 0.62)]), 'chair'), NameMode.named);
    });

    test('katman sınırları: 0.39 atılır, 0.40 ve 0.59 hedged, 0.60 adlı', () {
      expect(twice([det('chair', 0.39)]), isEmpty);
      filter.reset();
      expect(modeOf(twice([det('chair', 0.40)]), 'chair'), NameMode.hedged);
      filter.reset();
      expect(modeOf(twice([det('chair', 0.59)]), 'chair'), NameMode.hedged);
      filter.reset();
      expect(modeOf(twice([det('chair', 0.60)]), 'chair'), NameMode.named);
    });

    test('overlay eşiği tespit filtresini ve füzyon eşiğini etkilemez', () {
      const low = DetectionPolicy(overlayMinConfidence: 0.20);
      const high = DetectionPolicy(overlayMinConfidence: 0.40);
      final frame = [
        det('chair', 0.45),
        det('person', 0.30),
        det('couch', 0.65),
      ];
      final a = ObstacleDetectionFilter(low);
      final b = ObstacleDetectionFilter(high);

      a.apply(frame);
      b.apply(frame);

      String summary(List<Detection> list) =>
          list.map((d) => '${d.className}:${d.nameMode.name}').join(',');

      expect(summary(a.apply(frame)), summary(b.apply(frame)));
      expect(
        low.toFusionConfig().minDetectionConfidence,
        high.toFusionConfig().minDetectionConfidence,
      );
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

    test(
      'zamansal doğrulama: tek karelik orta güven geçmez, ikinci karede geçer',
      () {
        expect(filter.apply([det('chair', 0.40)]), isEmpty);
        expect(names(filter.apply([det('chair', 0.40)])), ['chair']);
      },
    );

    test('çok yüksek güven doğrulamayı beklemez', () {
      expect(names(filter.apply([det('person', 0.70)])), ['person']);
    });

    test(
      'Danger bandı (<= 500 mm) doğrulamayı atlar; uzak olan beklemek zorunda',
      () {
        filter = ObstacleDetectionFilter(
          DetectionPolicy.defaults,
          (d) => d.className == 'chair' ? 400 : 1500,
        );

        final out = filter.apply([det('chair', 0.40), det('couch', 0.40)]);

        expect(names(out), [
          'chair',
        ], reason: 'yakın olan hemen, uzak olan sonra');
      },
    );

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
        detections: [
          det(
            'chair',
            0.4,
            left: 0.0,
            right: 0.3,
          ).withNameMode(NameMode.hedged),
        ],
      );

      expect(result.single.hedged, isTrue);
      expect(
        formatter.format(result.single)!.text,
        contains('muhtemelen sandalye'),
      );
    });

    test('anonim tespit ve ToF-only: yalnızca "engel"', () {
      final fused = SensorFusionEvaluator().evaluate(
        now: now,
        left: tof(TofSide.left, 450),
        detections: [
          det(
            'microwave',
            0.9,
            left: 0.0,
            right: 0.3,
          ).withNameMode(NameMode.anonymous),
        ],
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
    test(
      'ham tespitler korunur, obstacleDetections katmanlara ayrılır',
      () async {
        final inner = FakeDetector()
          ..autoResult = [det('microwave', 0.9), det('person', 0.8)];
        final detector = PolicyDetector(inner, DetectionPolicy.defaults);

        final result = (await detector.detect(Uint8List.fromList([1])))!;

        expect(names(result.detections), ['microwave', 'person']);
        expect(modeOf(result.obstacleDetections, 'person'), NameMode.named);
        expect(
          modeOf(result.obstacleDetections, 'microwave'),
          NameMode.anonymous,
        );
      },
    );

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
