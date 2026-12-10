/// Dedektör model profili. Dosya yolları ve profile özel eşikler
/// `assets/config/detection_policy.json` içindedir.
///
/// - `fast`: kalibre yolo26n INT8 (Saver ve düşük pil modlarında).
/// - `balanced`: yolo26n w8a32 (varsayılan; Home/Full modlarında).
/// - `accurate`: yolo26s w8a32; YALNIZCA elle seçilir, güç moduna göre asla
///   otomatik seçilmez.
/// - `eyecon89`: 89-class EyeCon model (try4, COCO + 9 custom classes); manual
///   selection only, like `accurate`.
enum ModelProfile {
  fast,
  balanced,
  accurate,
  eyecon89;

  static const ModelProfile fallback = ModelProfile.balanced;

  /// Profiles that power mode / low battery may never pick automatically.
  bool get isManualOnly =>
      this == ModelProfile.accurate || this == ModelProfile.eyecon89;

  static ModelProfile parse(String? name) => ModelProfile.values.firstWhere(
    (p) => p.name == name,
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
