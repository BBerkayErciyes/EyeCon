import 'dart:convert';

import '../entities/threat_level.dart';
import 'fusion_config.dart';

/// Engel olarak duyurulacak tespitlerin TÜM eşikleri ve sınıf listeleri tek
/// yerde. Varsayılanlar `assets/config/detection_policy.json` ile aynıdır
/// (testle doğrulanır); Python değerlendirme betiği de aynı dosyayı okur.
///
/// Skorlar INT8 `yolo26n` ölçeğindedir: aynı sahnede en yüksek güven ~0.69
/// iken float modelde ~0.89 (oran ~0.78). Eşikler bu sıkışmaya göre seçilmiştir.
class DetectionPolicy {
  /// Modele verilen en düşük güven (eşya arama için gevşek bırakılır).
  final double modelConfidence;

  /// Engel olarak sayılmak için sınıfa özel eşik yoksa gereken güven.
  final double defaultMinConfidence;

  /// Yalnızca görüntüden (ToF doğrulaması olmadan) engel sayılmak için güven.
  final double visionOnlyMinConfidence;

  final Map<String, double> classMinConfidence;

  /// Engel sayılabilen sınıflar (iç mekân). Dışındakiler engel olarak
  /// duyurulmaz; "Eşya Bul" modunda yine aranabilir.
  final Set<String> obstacleClasses;

  /// İzin listesinde olsa bile her zaman yok sayılan sınıflar.
  final Set<String> ignoredClasses;

  /// Bir sınıf, son [smoothingWindow] karenin en az [smoothingRequired]
  /// tanesinde görülmedikçe duyurulmaz.
  final int smoothingWindow;
  final int smoothingRequired;

  /// Bu güvenin üstündeki tespit zamansal doğrulamayı beklemeden geçer.
  final double instantConfidence;

  const DetectionPolicy({
    this.modelConfidence = 0.20,
    this.defaultMinConfidence = 0.35,
    this.visionOnlyMinConfidence = 0.45,
    this.classMinConfidence = const {
      'person': 0.45,
      'tv': 0.50,
      'refrigerator': 0.50,
      'laptop': 0.45,
      'toilet': 0.45,
      'sink': 0.45,
      'bench': 0.40,
      'potted plant': 0.40,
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
        assert(smoothingRequired <= smoothingWindow);

  static const DetectionPolicy defaults = DetectionPolicy();

  bool isObstacleClass(String className) =>
      obstacleClasses.contains(className) && !ignoredClasses.contains(className);

  double minConfidenceFor(String className) =>
      classMinConfidence[className] ?? defaultMinConfidence;

  /// Füzyon eşikleri bu politikadan türetilir (tek kaynak).
  FusionConfig toFusionConfig() {
    return FusionConfig(
      minDetectionConfidence: defaultMinConfidence,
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

    final perClass = json['classMinConfidence'];

    return DetectionPolicy(
      modelConfidence: number('modelConfidence', base.modelConfidence),
      defaultMinConfidence:
          number('defaultMinConfidence', base.defaultMinConfidence),
      visionOnlyMinConfidence:
          number('visionOnlyMinConfidence', base.visionOnlyMinConfidence),
      classMinConfidence: perClass is Map
          ? {
              for (final e in perClass.entries)
                '${e.key}': (e.value as num).toDouble(),
            }
          : base.classMinConfidence,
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
