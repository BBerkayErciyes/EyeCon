import 'dart:convert';

import '../entities/model_profile.dart';
import '../entities/operating_mode.dart';
import '../entities/threat_level.dart';
import 'fusion_config.dart';

/// Orta güven bandının nasıl söylendiği.
enum MediumStyle {
  /// "muhtemelen sandalye"
  hedged,

  /// yalnızca "engel"
  generic,
}

/// Bir model profilinin (fast/balanced/accurate/eyecon89) model dosyası ve eşik geçersiz kılmaları.
/// `overrides` anahtarları: `modelConfidence`, `mediumConfidence`,
/// `highConfidence`, `overlayMinConfidence`, `genericMinConfidence`, `visionOnlyMinConfidence`,
/// `instantConfidence` (farklı model, farklı skor ölçeği demektir).
class ModelProfileConfig {
  final String label;
  final String modelPath;
  final Map<String, double> overrides;

  /// Zipped Core ML package for iOS (`assets/models/ios/...mlpackage.zip`).
  /// Null = the baseline iOS model. Not in the repo; if it is missing from the
  /// bundle at runtime the baseline is used (see `VisionModelManager`).
  final String? iosModelPath;

  /// Classes this profile's model WAS trained on although the global
  /// `untrainedClasses` lists them (the global list describes the other models).
  /// For this profile only they are removed from `untrainedClasses` and added to
  /// `obstacleClasses`. Data, not code: set in `detection_policy.json`.
  final Set<String> trainedClasses;

  /// Per-class "name is spoken" thresholds for this profile only; merged over
  /// the global `classHighConfidence`.
  final Map<String, double> classHighConfidence;

  const ModelProfileConfig({
    required this.label,
    required this.modelPath,
    this.overrides = const {},
    this.iosModelPath,
    this.trainedClasses = const {},
    this.classHighConfidence = const {},
  });

  bool get _changesClasses =>
      trainedClasses.isNotEmpty || classHighConfidence.isNotEmpty;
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

  /// Classes a model has names for but saw NO training data for (EyeCon variant:
  /// indices 84-88). Data, not code: the list is in `detection_policy.json`
  /// (the compiled default is empty). Whatever the model outputs for them is noise:
  /// they are dropped before everything else (no announcement, no generic
  /// "engel", no haptics, no box, no recognition summary). This is stricter than
  /// [ignoredClasses], whose members still become a generic "engel". The COCO-only
  /// models never output them, so this is inert for those.
  final Set<String> untrainedClasses;

  /// Hazard classes (a drop a ToF cannot confirm; EyeCon variant: only
  /// `stairs_down` is trained). Data, not code: the list is in
  /// `detection_policy.json` (the compiled default is empty). COCO-only models
  /// never output them, so this is inert for them. Rules (applied by `ObstacleDetectionFilter`):
  /// - Danger only if confidence >= [highFor], the box centre is in the lower part
  ///   of the frame ([hazardMinCenterY]) and the class was seen in
  ///   [smoothingRequired] of the last [smoothingWindow] frames, or confidence is
  ///   at least [hazardInstantConfidence];
  /// - otherwise (medium confidence or a failed check) Warning; below high
  ///   confidence the name is always hedged ("muhtemelen").
  final Set<String> hazardClasses;
  final double hazardInstantConfidence;

  /// Normalised y of the box centre (0 = top, 1 = bottom) from which a hazard is
  /// near enough on the ground to be Danger ("lower half of the frame").
  final double hazardMinCenterY;

  /// Bir sınıf, son [smoothingWindow] karenin en az [smoothingRequired]
  /// tanesinde görülmedikçe duyurulmaz.
  final int smoothingWindow;
  final int smoothingRequired;

  /// Bu güvenin üstündeki tespit zamansal doğrulamayı beklemeden geçer.
  final double instantConfidence;

  /// Model profilleri; varsayılan profil `fast` (yolo26n).
  final ModelProfile defaultModelProfile;
  final Map<ModelProfile, ModelProfileConfig> modelProfiles;

  /// Otomatik profil seçimi: `home`, `saver`, `full` (etkin mod) ve `lowBattery`
  /// (düşük pil geçersiz kılması) -> profil. `accurate` ve `eyecon89` buraya
  /// YAZILAMAZ (yalnızca elle, [ModelProfile.isManualOnly]).
  final Map<String, ModelProfile> powerModeProfiles;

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
      // Compiled defaults are COCO-only. The classes of a custom model (EyeCon
      // 89-class variant) are data: they live in assets/config/detection_policy.json
      // only, so a new model changes the JSON and no Dart.
    },
    this.untrainedClasses = const {},
    this.hazardClasses = const {},
    this.hazardInstantConfidence = 0.80,
    this.hazardMinCenterY = 0.5,
    this.ignoredClasses = const {
      'microwave', 'oven', 'toaster', 'hair drier', 'clock', 'vase', //
      'teddy bear', 'scissors', 'toothbrush', 'remote', 'keyboard', 'mouse',
    },
    this.smoothingWindow = 3,
    this.smoothingRequired = 2,
    this.instantConfidence = 0.60,
    this.defaultModelProfile = ModelProfile.balanced,
    this.confidenceScaleEnabled = false,
    this.defaultConfidenceScale = 1.0,
    this.confidenceScaleByModel = const {
      'variants/yolo26n_int8': 1.0,
      'variants/yolo26s_int8': 1.0,
      'variants/yolo26n_w8a32': 1.0,
      'variants/yolo26s_w8a32': 1.0,
      'variants/yolo26n_float16': 1.0,
      'variants/yolo26s_float16': 1.0,
      'variants/yolo26n_float32': 1.0,
      'variants/yolo26s_float32': 1.0,
      'variants/yolo26n_eyecon89_w8a32_try4': 1.0,
      'variants/yolo26n_eyecon89_w8a32_try6': 1.0,
      'variants/yolo26n_eyecon89_w8a32_try7': 1.0,
    },
    this.modelProfiles = const {
      ModelProfile.fast: ModelProfileConfig(
        label: 'Hızlı (yolo26n INT8)',
        modelPath: 'assets/models/variants/yolo26n_int8.tflite',
      ),
      ModelProfile.balanced: ModelProfileConfig(
        label: 'Dengeli (yolo26n w8a32)',
        modelPath: 'assets/models/variants/yolo26n_w8a32.tflite',
      ),
      ModelProfile.accurate: ModelProfileConfig(
        label: 'Doğru (yolo26s w8a32, elle)',
        modelPath: 'assets/models/variants/yolo26s_w8a32.tflite',
      ),
      // The class entries of this model (trainedClasses, per-class thresholds)
      // are data in detection_policy.json only, like the other EyeCon classes.
      ModelProfile.eyecon89: ModelProfileConfig(
        label: 'EyeCon 89 sınıf (try4, elle)',
        modelPath: 'assets/models/variants/yolo26n_eyecon89_w8a32_try4.tflite',
        iosModelPath: 'assets/models/ios/yolo26n_eyecon89_try4.mlpackage.zip',
      ),
      // try6/try7: own Core ML zips (not in the repo, like try4).
      ModelProfile.eyecon89Try6: ModelProfileConfig(
        label: 'eyecon89 try6 (12 Ara)',
        modelPath: 'assets/models/variants/yolo26n_eyecon89_w8a32_try6.tflite',
        iosModelPath: 'assets/models/ios/yolo26n_eyecon89_try6.mlpackage.zip',
      ),
      ModelProfile.eyecon89Try7: ModelProfileConfig(
        label: 'eyecon89 try7 (13 Ara)',
        modelPath: 'assets/models/variants/yolo26n_eyecon89_w8a32_try7.tflite',
        iosModelPath: 'assets/models/ios/yolo26n_eyecon89_try7.mlpackage.zip',
      ),
    },
    this.powerModeProfiles = const {
      'home': ModelProfile.balanced,
      'full': ModelProfile.balanced,
      'saver': ModelProfile.fast,
      'lowBattery': ModelProfile.fast,
    },
  }) : assert(smoothingRequired >= 1),
       assert(smoothingRequired <= smoothingWindow),
       assert(mediumConfidence <= highConfidence),
       assert(overlayMinConfidence <= mediumConfidence);

  static const DetectionPolicy defaults = DetectionPolicy();

  /// Güç moduna göre otomatik profil. Düşük pil geçersiz kılması modu ezer
  /// (Saver ve Low-Battery: fast; Home/Full: balanced). Hiçbir zaman elle seçilen
  /// bir profil (`accurate`, `eyecon89`) dönmez.
  ModelProfile profileForMode(
    OperatingMode mode, [
    ModeOverride override = ModeOverride.none,
  ]) {
    final key = override == ModeOverride.lowBattery ? 'lowBattery' : mode.name;
    final profile = powerModeProfiles[key] ?? defaultModelProfile;

    return profile.isManualOnly ? ModelProfile.fallback : profile;
  }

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

  /// The iOS Core ML asset of the profile whose model file is [modelPath]
  /// (a profile path or a variant file with the same path); null = baseline.
  String? iosModelPathFor(String modelPath) {
    for (final config in modelProfiles.values) {
      if (config.modelPath == modelPath && config.iosModelPath != null) {
        return config.iosModelPath;
      }
    }

    return null;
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

  /// Profilin eşik ve sınıf geçersiz kılmaları uygulanmış politika.
  DetectionPolicy forProfile(ModelProfile profile) {
    final config = modelProfiles[profile];
    final o = config?.overrides ?? const <String, double>{};

    if (o.isEmpty && !(config?._changesClasses ?? false)) return this;

    final trained = config?.trainedClasses ?? const <String>{};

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
      classHighConfidence: {
        ...classHighConfidence,
        ...?config?.classHighConfidence,
      },
      obstacleClasses: {...obstacleClasses, ...trained},
      ignoredClasses: ignoredClasses,
      untrainedClasses: untrainedClasses.difference(trained),
      hazardClasses: hazardClasses,
      hazardInstantConfidence: hazardInstantConfidence,
      hazardMinCenterY: hazardMinCenterY,
      smoothingWindow: smoothingWindow,
      smoothingRequired: smoothingRequired,
      instantConfidence: o['instantConfidence'] ?? instantConfidence,
      defaultModelProfile: defaultModelProfile,
      confidenceScaleEnabled: confidenceScaleEnabled,
      defaultConfidenceScale: defaultConfidenceScale,
      confidenceScaleByModel: confidenceScaleByModel,
      modelProfiles: modelProfiles,
      powerModeProfiles: powerModeProfiles,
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
      obstacleClasses.contains(className) &&
      !ignoredClasses.contains(className) &&
      !untrainedClasses.contains(className);

  /// An output class the model never learned: dropped everywhere (see [untrainedClasses]).
  bool isUntrained(String className) => untrainedClasses.contains(className);

  /// A hazard class whose name may be spoken (allowed and not ignored).
  bool isHazardClass(String className) =>
      hazardClasses.contains(className) && isObstacleClass(className);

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
      overlayMinConfidence: number(
        'overlayMinConfidence',
        base.overlayMinConfidence,
      ),
      mediumConfidence: number('mediumConfidence', base.mediumConfidence),
      highConfidence: number('highConfidence', base.highConfidence),
      mediumStyle: style == 'generic'
          ? MediumStyle.generic
          : style == 'hedged'
          ? MediumStyle.hedged
          : base.mediumStyle,
      genericMinConfidence: number(
        'genericMinConfidence',
        base.genericMinConfidence,
      ),
      visionOnlyMinConfidence: number(
        'visionOnlyMinConfidence',
        base.visionOnlyMinConfidence,
      ),
      dangerBypassMm: integer('dangerBypassMm', base.dangerBypassMm),
      classHighConfidence: perClass is Map
          ? {
              for (final e in perClass.entries)
                '${e.key}': (e.value as num).toDouble(),
            }
          : base.classHighConfidence,
      obstacleClasses: names('obstacleClasses', base.obstacleClasses),
      ignoredClasses: names('ignoredClasses', base.ignoredClasses),
      untrainedClasses: names('untrainedClasses', base.untrainedClasses),
      hazardClasses: names('hazardClasses', base.hazardClasses),
      hazardInstantConfidence: number(
        'hazardInstantConfidence',
        base.hazardInstantConfidence,
      ),
      hazardMinCenterY: number('hazardMinCenterY', base.hazardMinCenterY),
      smoothingWindow: integer('smoothingWindow', base.smoothingWindow),
      smoothingRequired: integer('smoothingRequired', base.smoothingRequired),
      instantConfidence: number('instantConfidence', base.instantConfidence),
      defaultModelProfile: ModelProfile.parse(
        json['defaultModelProfile'] as String?,
      ),
      modelProfiles: _profiles(json['modelProfiles'], base.modelProfiles),
      powerModeProfiles: _powerModes(
        json['powerModeProfiles'],
        base.powerModeProfiles,
      ),
      confidenceScaleEnabled:
          _scale(json['confidenceScale'])?['enabled'] == true,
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

  /// `accurate` ve `eyecon89` otomatik seçilemez: JSON'da yazılsa bile yok sayılır
  /// (varsayılan kalır).
  static Map<String, ModelProfile> _powerModes(
    Object? raw,
    Map<String, ModelProfile> fallback,
  ) {
    if (raw is! Map) return fallback;

    final result = <String, ModelProfile>{...fallback};

    for (final key in fallback.keys) {
      final value = raw[key];

      if (value is! String) continue;

      final profile = ModelProfile.values.where((p) => p.id == value);

      if (profile.isEmpty || profile.single.isManualOnly) continue;

      result[key] = profile.single;
    }

    return result;
  }

  static Map<ModelProfile, ModelProfileConfig> _profiles(
    Object? raw,
    Map<ModelProfile, ModelProfileConfig> fallback,
  ) {
    if (raw is! Map) return fallback;

    final result = <ModelProfile, ModelProfileConfig>{...fallback};

    for (final profile in ModelProfile.values) {
      final entry = raw[profile.id];

      if (entry is! Map) continue;

      final overrides = entry['overrides'];
      final trained = entry['trainedClasses'];
      final perClass = entry['classHighConfidence'];
      final iosPath = entry.containsKey('iosModelPath')
          ? entry['iosModelPath']
          : fallback[profile]?.iosModelPath;

      result[profile] = ModelProfileConfig(
        label: '${entry['label'] ?? fallback[profile]?.label ?? profile.id}',
        modelPath:
            '${entry['modelPath'] ?? fallback[profile]?.modelPath ?? ''}',
        overrides: overrides is Map
            ? {
                for (final e in overrides.entries)
                  '${e.key}': (e.value as num).toDouble(),
              }
            : const {},
        iosModelPath: iosPath is String && iosPath.isNotEmpty ? iosPath : null,
        trainedClasses: trained is List
            ? trained.map((e) => '$e').toSet()
            : const {},
        classHighConfidence: perClass is Map
            ? {
                for (final e in perClass.entries)
                  if (e.value is num) '${e.key}': (e.value as num).toDouble(),
              }
            : const {},
      );
    }

    return result;
  }

  factory DetectionPolicy.fromJsonString(String source) =>
      DetectionPolicy.fromJson(jsonDecode(source) as Map<String, dynamic>);
}
