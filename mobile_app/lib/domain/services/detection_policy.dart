import 'dart:convert';

import '../entities/model_profile.dart';
import '../entities/threat_level.dart';
import 'fusion_config.dart';

/// Orta güven bandının nasıl söylendiği.
enum MediumStyle {
  /// "muhtemelen sandalye"
  hedged,

  /// yalnızca "engel"
  generic,
}

/// Bir model profilinin (fast/balanced) model dosyası ve eşik geçersiz kılmaları.
/// `overrides` anahtarları: `modelConfidence`, `mediumConfidence`,
/// `highConfidence`, `overlayMinConfidence`, `genericMinConfidence`, `visionOnlyMinConfidence`,
/// `instantConfidence` (farklı model, farklı skor ölçeği demektir).
class ModelProfileConfig {
  final String label;
  final String modelPath;
  final Map<String, double> overrides;

  const ModelProfileConfig({
    required this.label,
    required this.modelPath,
    this.overrides = const {},
  });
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
  /// Modele verilen en düşük güven: ham adaylar (eşya arama için gevşek
  /// bırakılır). Füzyon, görüntü-yalnız yedek ve titreşim bunlardan beslenir.
  final double modelConfidence;

  /// Ekranda kutu çizmek için en düşük güven. YALNIZCA gösterimi etkiler;
  /// füzyonu, anonsları ve titreşimi etkilemez. Güven yüzdesi de yalnızca bu
  /// eşiğin üstündeki kutularda yazılır.
  final double overlayMinConfidence;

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

  /// Model profilleri; varsayılan profil `fast` (yolo26n).
  final ModelProfile defaultModelProfile;
  final Map<ModelProfile, ModelProfileConfig> modelProfiles;

  /// Varyanta göre güven ölçeği (skor' = min(1, skor * ölçek)). Yalnızca
  /// [confidenceScaleEnabled] doğruyken (ya da geliştirici anahtarı açıkken)
  /// uygulanır; kapalıyken her varyant 1.0'dır. Anahtar: [modelNameOf] (ör.
  /// `yolo26n_int8` = varsayılan model, `variants/yolo26n_int8` = varyant dosyası).
  final bool confidenceScaleEnabled;
  final double defaultConfidenceScale;
  final Map<String, double> confidenceScaleByModel;

  const DetectionPolicy({
    this.modelConfidence = 0.20,
    this.overlayMinConfidence = 0.40,
    this.mediumConfidence = 0.40,
    this.highConfidence = 0.60,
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
    this.defaultModelProfile = ModelProfile.fast,
    this.confidenceScaleEnabled = false,
    this.defaultConfidenceScale = 1.0,
    this.confidenceScaleByModel = const {
      'yolo26n_int8': 1.27,
      'variants/yolo26n_int8': 1.15,
      'variants/yolo26s_int8': 1.08,
      'variants/yolo26n_w8a32': 1.0,
      'variants/yolo26s_w8a32': 1.0,
      'variants/yolo26n_float16': 1.0,
      'variants/yolo26s_float16': 1.0,
      'variants/yolo26n_float32': 1.0,
      'variants/yolo26s_float32': 1.0,
    },
    this.modelProfiles = const {
      ModelProfile.fast: ModelProfileConfig(
        label: 'Hızlı (yolo26n)',
        modelPath: 'assets/models/yolo26n_int8.tflite',
      ),
      ModelProfile.balanced: ModelProfileConfig(
        label: 'Dengeli (yolo26s)',
        modelPath: 'assets/models/variants/yolo26s_int8.tflite',
      ),
    },
  })  : assert(smoothingRequired >= 1),
        assert(smoothingRequired <= smoothingWindow),
        assert(mediumConfidence <= highConfidence),
        assert(overlayMinConfidence <= mediumConfidence);

  static const DetectionPolicy defaults = DetectionPolicy();

  /// `assets/models/variants/` — geliştirici panelinden seçilebilen dosyalar.
  static const String variantsDirectory = 'assets/models/variants/';

  /// Profilin model dosyası (asset yolu). [variantFile] verilirse (ör.
  /// `yolo26s_int8.tflite`) profilin yerine `variants/` altındaki o dosya kullanılır.
  String modelPathFor(ModelProfile profile, {String? variantFile}) {
    if (variantFile != null && variantFile.isNotEmpty) {
      return '$variantsDirectory$variantFile';
    }

    return (modelProfiles[profile] ?? modelProfiles[defaultModelProfile]!)
        .modelPath;
  }

  static const String modelsDirectory = 'assets/models/';

  /// Model anahtarı: `assets/models/` altındaki yol, uzantısız. Varsayılan model
  /// `yolo26n_int8`, `variants/` altındaki aynı adlı dosya `variants/yolo26n_int8`
  /// olur; böylece 8 görüntüyle kalibre edilmiş varsayılan model ile 300+ görüntüyle
  /// kalibre edilmiş varyant (aynı dosya adı) birbirine karışmaz. Günlüklerde ve
  /// `confidenceScale` anahtarı olarak bu ad kullanılır.
  static String modelNameOf(String assetPath) {
    final relative = assetPath.startsWith(modelsDirectory)
        ? assetPath.substring(modelsDirectory.length)
        : assetPath.split('/').last;

    return relative.endsWith('.tflite')
        ? relative.substring(0, relative.length - 7)
        : relative;
  }

  /// Bu model adı için güven ölçeği. [enabled] verilmezse JSON'daki `enabled`
  /// kullanılır; kapalıyken her zaman 1.0.
  double confidenceScaleFor(String modelName, {bool? enabled}) {
    if (!(enabled ?? confidenceScaleEnabled)) return 1.0;

    return confidenceScaleByModel[modelName] ?? defaultConfidenceScale;
  }

  /// Profilin eşik geçersiz kılmaları uygulanmış politika.
  DetectionPolicy forProfile(ModelProfile profile) {
    final o = modelProfiles[profile]?.overrides ?? const <String, double>{};

    if (o.isEmpty) return this;

    return DetectionPolicy(
      modelConfidence: o['modelConfidence'] ?? modelConfidence,
      overlayMinConfidence: o['overlayMinConfidence'] ?? overlayMinConfidence,
      mediumConfidence: o['mediumConfidence'] ?? mediumConfidence,
      highConfidence: o['highConfidence'] ?? highConfidence,
      mediumStyle: mediumStyle,
      genericMinConfidence: o['genericMinConfidence'] ?? genericMinConfidence,
      visionOnlyMinConfidence:
          o['visionOnlyMinConfidence'] ?? visionOnlyMinConfidence,
      dangerBypassMm: dangerBypassMm,
      classHighConfidence: classHighConfidence,
      obstacleClasses: obstacleClasses,
      ignoredClasses: ignoredClasses,
      smoothingWindow: smoothingWindow,
      smoothingRequired: smoothingRequired,
      instantConfidence: o['instantConfidence'] ?? instantConfidence,
      defaultModelProfile: defaultModelProfile,
      confidenceScaleEnabled: confidenceScaleEnabled,
      defaultConfidenceScale: defaultConfidenceScale,
      confidenceScaleByModel: confidenceScaleByModel,
      modelProfiles: modelProfiles,
    );
  }

  /// Günlüklerde (`[METRICS]`, `[DETECT]`) yazılan etkin eşikler; sonuçlar
  /// farklı ayarlarla karşılaştırılabilsin diye.
  String describe() {
    String f(double v) => v.toStringAsFixed(2);

    final perClass = classHighConfidence.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    return 'model=${f(modelConfidence)} overlay=${f(overlayMinConfidence)} '
        'medium=${f(mediumConfidence)} high=${f(highConfidence)} '
        'sınıfa-özel-high={${perClass.map((e) => '${e.key}:${f(e.value)}').join(',')}} '
        'genel-engel=${f(genericMinConfidence)} '
        'görüntü-yalnız=${f(visionOnlyMinConfidence)} '
        'doğrulama=$smoothingRequired/$smoothingWindow '
        'anlık=${f(instantConfidence)} tehlike<=${dangerBypassMm}mm '
        'orta-stil=${mediumStyle.name}';
  }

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
      overlayMinConfidence:
          number('overlayMinConfidence', base.overlayMinConfidence),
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
      defaultModelProfile:
          ModelProfile.parse(json['defaultModelProfile'] as String?),
      modelProfiles: _profiles(json['modelProfiles'], base.modelProfiles),
      confidenceScaleEnabled: _scale(json['confidenceScale'])?['enabled'] == true,
      defaultConfidenceScale:
          (_scale(json['confidenceScale'])?['default'] as num?)?.toDouble() ??
              base.defaultConfidenceScale,
      confidenceScaleByModel: _scaleVariants(
        _scale(json['confidenceScale'])?['variants'],
        base.confidenceScaleByModel,
      ),
    );
  }

  static Map<String, dynamic>? _scale(Object? raw) =>
      raw is Map<String, dynamic> ? raw : null;

  static Map<String, double> _scaleVariants(
    Object? raw,
    Map<String, double> fallback,
  ) {
    if (raw is! Map) return fallback;

    return {
      for (final e in raw.entries)
        if (e.value is num) '${e.key}': (e.value as num).toDouble(),
    };
  }

  static Map<ModelProfile, ModelProfileConfig> _profiles(
    Object? raw,
    Map<ModelProfile, ModelProfileConfig> fallback,
  ) {
    if (raw is! Map) return fallback;

    final result = <ModelProfile, ModelProfileConfig>{...fallback};

    for (final profile in ModelProfile.values) {
      final entry = raw[profile.name];

      if (entry is! Map) continue;

      final overrides = entry['overrides'];

      result[profile] = ModelProfileConfig(
        label: '${entry['label'] ?? fallback[profile]?.label ?? profile.name}',
        modelPath:
            '${entry['modelPath'] ?? fallback[profile]?.modelPath ?? ''}',
        overrides: overrides is Map
            ? {
                for (final e in overrides.entries)
                  '${e.key}': (e.value as num).toDouble(),
              }
            : const {},
      );
    }

    return result;
  }

  factory DetectionPolicy.fromJsonString(String source) =>
      DetectionPolicy.fromJson(jsonDecode(source) as Map<String, dynamic>);
}
