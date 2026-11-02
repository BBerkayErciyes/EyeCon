import 'dart:convert';

import '../entities/threat_level.dart';
import 'fusion_config.dart';

/// Orta güven bandının nasıl söylendiği.
enum MediumStyle {
  /// "muhtemelen sandalye"
  hedged,

  /// yalnızca "engel"
  generic,
}

/// Engel olarak duyurulacak tespitlerin TÜM eşikleri ve sınıf listeleri tek
/// yerde. Varsayılanlar `assets/config/detection_policy.json` ile aynıdır
/// (testle doğrulanır); Python betikleri de aynı dosyayı okur.
///
/// Güven katmanları (bir tespit için):
/// - `>= high` (sınıfa özel olabilir): sınıf adı söylenir,
/// - `medium .. high`: "muhtemelen X" ya da genel "engel" ([mediumStyle]),
/// - `< medium`: sınıf adı yok; tespit engel sayılmaz (ToF-only engeller etkilenmez).
/// İzin listesi dışındaki (ör. mikrodalga) sınıflar [genericMinConfidence]
/// üstünde genel "engel" olarak bildirilir; sessizce atılmaz.
///
/// Skorlar INT8 `yolo26n` ölçeğindedir (aynı sahnede en yüksek güven ~0.69,
/// float ~0.88).
class DetectionPolicy {
  /// Modele verilen en düşük güven (eşya arama için gevşek bırakılır).
  final double modelConfidence;

  final double mediumConfidence;
  final double highConfidence;
  final MediumStyle mediumStyle;

  /// İzin listesi dışındaki sınıfın genel "engel" sayılması için gereken güven.
  final double genericMinConfidence;

  /// Yalnızca görüntüden (ToF doğrulaması olmadan) engel sayılmak için güven.
  final double visionOnlyMinConfidence;

  /// Bu mesafe ve altındaki (Danger) tespit zamansal doğrulamayı beklemez.
  final int dangerBypassMm;

  /// Sınıfa özel "sınıf adı söylenir" eşiği; yoksa [highConfidence].
  final Map<String, double> classHighConfidence;

  /// Engel sayılabilen sınıflar (iç mekân).
  final Set<String> obstacleClasses;

  /// İzin listesinde olsa bile adı hiçbir zaman söylenmeyen sınıflar (güvenlik
  /// ağı): yalnızca genel "engel" olabilirler.
  final Set<String> ignoredClasses;

  /// Bir sınıf, son [smoothingWindow] karenin en az [smoothingRequired]
  /// tanesinde görülmedikçe duyurulmaz.
  final int smoothingWindow;
  final int smoothingRequired;

  /// Bu güvenin üstündeki tespit zamansal doğrulamayı beklemeden geçer.
  final double instantConfidence;

  const DetectionPolicy({
    this.modelConfidence = 0.20,
    this.mediumConfidence = 0.35,
    this.highConfidence = 0.50,
    this.mediumStyle = MediumStyle.hedged,
    this.genericMinConfidence = 0.45,
    this.visionOnlyMinConfidence = 0.45,
    this.dangerBypassMm = 500,
    this.classHighConfidence = const {
      'person': 0.55,
      'tv': 0.60,
      'refrigerator': 0.60,
      'laptop': 0.55,
      'toilet': 0.55,
      'sink': 0.55,
      'bench': 0.50,
      'potted plant': 0.50,
    },
    this.obstacleClasses = const {
      'person', 'bicycle', 'car', 'motorcycle', 'bus', 'truck', //
      'bench', 'chair', 'couch', 'bed', 'dining table', 'potted plant',
      'toilet', 'sink', 'refrigerator', 'tv', 'laptop',
      'backpack', 'suitcase', 'dog', 'cat',
    },
    this.ignoredClasses = const {
      'microwave', 'oven', 'toaster', 'hair drier', 'clock', 'vase', //
      'teddy bear', 'scissors', 'toothbrush', 'remote', 'keyboard', 'mouse',
    },
    this.smoothingWindow = 3,
    this.smoothingRequired = 2,
    this.instantConfidence = 0.60,
  })  : assert(smoothingRequired >= 1),
        assert(smoothingRequired <= smoothingWindow),
        assert(mediumConfidence <= highConfidence);

  static const DetectionPolicy defaults = DetectionPolicy();

  /// Adı söylenebilen (izin listesinde ve yasak listesinde olmayan) sınıf mı?
  bool isObstacleClass(String className) =>
      obstacleClasses.contains(className) && !ignoredClasses.contains(className);

  double highFor(String className) =>
      classHighConfidence[className] ?? highConfidence;

  /// Füzyon eşikleri bu politikadan türetilir (tek kaynak).
  FusionConfig toFusionConfig() {
    return FusionConfig(
      dangerMm: dangerBypassMm,
      minDetectionConfidence: mediumConfidence,
      visionOnlyMinConfidence: visionOnlyMinConfidence,
      visionOnlyLevel: ThreatLevel.info,
    );
  }

  factory DetectionPolicy.fromJson(Map<String, dynamic> json) {
    const base = DetectionPolicy();

    double number(String key, double fallback) =>
        (json[key] as num?)?.toDouble() ?? fallback;
    int integer(String key, int fallback) =>
        (json[key] as num?)?.toInt() ?? fallback;
    Set<String> names(String key, Set<String> fallback) =>
        (json[key] as List?)?.map((e) => '$e').toSet() ?? fallback;

    final perClass = json['classHighConfidence'];
    final style = json['mediumStyle'];

    return DetectionPolicy(
      modelConfidence: number('modelConfidence', base.modelConfidence),
      mediumConfidence: number('mediumConfidence', base.mediumConfidence),
      highConfidence: number('highConfidence', base.highConfidence),
      mediumStyle: style == 'generic'
          ? MediumStyle.generic
          : style == 'hedged'
              ? MediumStyle.hedged
              : base.mediumStyle,
      genericMinConfidence:
          number('genericMinConfidence', base.genericMinConfidence),
      visionOnlyMinConfidence:
          number('visionOnlyMinConfidence', base.visionOnlyMinConfidence),
      dangerBypassMm: integer('dangerBypassMm', base.dangerBypassMm),
      classHighConfidence: perClass is Map
          ? {
              for (final e in perClass.entries)
                '${e.key}': (e.value as num).toDouble(),
            }
          : base.classHighConfidence,
      obstacleClasses: names('obstacleClasses', base.obstacleClasses),
      ignoredClasses: names('ignoredClasses', base.ignoredClasses),
      smoothingWindow: integer('smoothingWindow', base.smoothingWindow),
      smoothingRequired: integer('smoothingRequired', base.smoothingRequired),
      instantConfidence: number('instantConfidence', base.instantConfidence),
    );
  }

  factory DetectionPolicy.fromJsonString(String source) =>
      DetectionPolicy.fromJson(jsonDecode(source) as Map<String, dynamic>);
}
