/// Dedektör model profili. Dosya yolları ve profile özel eşikler
/// `assets/config/detection_policy.json` içindedir.
///
/// - `fast`: kalibre yolo26n INT8 (Saver ve düşük pil modlarında).
/// - `balanced`: yolo26n w8a32 (varsayılan; Home/Full modlarında).
/// - `accurate`: yolo26s w8a32; YALNIZCA elle seçilir, güç moduna göre asla
///   otomatik seçilmez.
/// - `eyecon89`: 89-class EyeCon model (try4, COCO + 9 custom classes); manual
///   selection only, like `accurate`.
/// - `eyecon89Try6` / `eyecon89Try7`: later trainings of the same 89 classes
///   (same labels and order as try4); manual selection only. On iOS they use
///   their own Core ML zips (`iosModelPath`), same as try4.
///
/// Persisted and JSON name is [id] (not `name`), e.g. `eyecon89_try6`.
enum ModelProfile {
  fast('fast'),
  balanced('balanced'),
  accurate('accurate'),
  eyecon89('eyecon89'),
  eyecon89Try6('eyecon89_try6'),
  eyecon89Try7('eyecon89_try7');

  // `hasIosModel` stays as an opt-out for a future profile without a Core ML zip.
  // ignore: unused_element_parameter
  const ModelProfile(this.id, {this.hasIosModel = true});

  /// Stable key used in storage, `detection_policy.json` and diagnostics.
  final String id;

  /// False for a profile with no Core ML package: iOS hides it and resolves a
  /// saved choice to [fallback]. Every current profile has one.
  final bool hasIosModel;

  static const ModelProfile fallback = ModelProfile.balanced;

  /// Profiles that power mode / low battery may never pick automatically.
  bool get isManualOnly => this != fast && this != balanced;

  /// Whether the profile's model is bundled on the given platform.
  bool availableOn({required bool isIOS}) =>
      availableWith(isIOS: isIOS, hasIosModel: hasIosModel);

  /// The availability rule itself (testable without a profile lacking a model).
  static bool availableWith({required bool isIOS, required bool hasIosModel}) =>
      !isIOS || hasIosModel;

  /// The selectable profiles on the given platform, in display order.
  static List<ModelProfile> availableProfiles({required bool isIOS}) => [
    for (final p in values)
      if (p.availableOn(isIOS: isIOS)) p,
  ];

  /// [this] when bundled on the platform, else [fallback] (never throws).
  ModelProfile resolvedFor({required bool isIOS}) =>
      availableOn(isIOS: isIOS) ? this : fallback;

  static ModelProfile parse(String? name) => ModelProfile.values.firstWhere(
    (p) => p.id == name,
    orElse: () => fallback,
  );
}

/// Telefon kamerasının yakalama çözünürlüğü (`ResolutionPreset` karşılığı).
enum CapturePreset {
  medium,
  high;

  static CapturePreset parse(String? name) => CapturePreset.values.firstWhere(
    (p) => p.name == name,
    orElse: () => CapturePreset.medium,
  );
}
