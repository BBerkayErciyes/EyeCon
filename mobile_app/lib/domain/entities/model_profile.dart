/// Dedektör model profili. `fast` varsayılandır (yolo26n); `balanced` daha
/// büyük modeldir (yolo26s). Dosya yolları ve profile özel eşikler
/// `assets/config/detection_policy.json` içindedir.
enum ModelProfile {
  fast,
  balanced;

  static ModelProfile parse(String? name) => ModelProfile.values
      .firstWhere((p) => p.name == name, orElse: () => ModelProfile.fast);
}

/// Telefon kamerasının yakalama çözünürlüğü (`ResolutionPreset` karşılığı).
enum CapturePreset {
  medium,
  high;

  static CapturePreset parse(String? name) => CapturePreset.values
      .firstWhere((p) => p.name == name, orElse: () => CapturePreset.medium);
}
