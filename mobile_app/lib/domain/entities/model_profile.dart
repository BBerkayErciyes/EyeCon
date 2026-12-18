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
///   (same labels and order as try4); manual selection only. Android only
///   until their Core ML packages exist (see [hasIosModel]).
///
/// Persisted and JSON name is [id] (not `name`), e.g. `eyecon89_try6`.
enum ModelProfile {
  fast('fast'),
  balanced('balanced'),
  accurate('accurate'),
  eyecon89('eyecon89'),
  eyecon89Try6('eyecon89_try6', hasIosModel: false),
  eyecon89Try7('eyecon89_try7', hasIosModel: false);

  const ModelProfile(this.id, {this.hasIosModel = true});

  /// Stable key used in storage, `detection_policy.json` and diagnostics.
  final String id;

  /// False while no Core ML package of this profile is bundled: iOS hides it
  /// and resolves a saved choice to [fallback]. Set to true (remove the flag)
  /// together with adding the profile's `.mlpackage`.
  final bool hasIosModel;

  static const ModelProfile fallback = ModelProfile.balanced;

  /// Profiles that power mode / low battery may never pick automatically.
  bool get isManualOnly => this != fast && this != balanced;

  /// Whether the profile's model is bundled on the given platform.
  bool availableOn({required bool isIOS}) => !isIOS || hasIosModel;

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
