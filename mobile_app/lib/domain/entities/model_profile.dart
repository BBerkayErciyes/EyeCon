/// Dedektör model profili. Dosya yolları ve profile özel eşikler
/// `assets/config/detection_policy.json` içindedir.
///
/// - `fast`: kalibre yolo26n INT8 (Saver ve düşük pil modlarında).
/// - `balanced`: yolo26n w8a32 (varsayılan; Home/Full modlarında).
/// - `accurate`: yolo26s w8a32; YALNIZCA elle seçilir, güç moduna göre asla
///   otomatik seçilmez.
enum ModelProfile {
  fast,
  balanced,
  accurate;

  static const ModelProfile fallback = ModelProfile.balanced;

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
