import '../../domain/entities/model_profile.dart';
import '../../domain/services/detection_policy.dart';

/// INT8 yolo26n skorları float modele göre sıkışıktır (aynı sahnede en yüksek
/// güven ~0.69 iken PyTorch ~0.89, oran ≈ 0.78). Eşikler bu oranla aşağı
/// çekilmiştir; cihazda kalibre edilene kadar geçicidir.
class VisionConfig {
  /// iOS Core ML model asset (zipped .mlpackage). The file is NOT in the repo;
  /// see docs/ios_build.md for the export and where to place it.
  static const String iosModelPath = 'assets/models/ios/yolo26n.mlpackage.zip';
  static const String iosModelSuffix = '.mlpackage.zip';

  /// Android modeli. iOS'ta `VisionModelManager` bunun yerine
  /// [iosProfileModelPath] (varsa ve pakette bulunursa) ya da [iosModelPath] kullanır.
  final String modelPath;

  /// The profile's own iOS Core ML zip (e.g. the eyecon89 model); null = the
  /// baseline [iosModelPath]. Falls back to the baseline if not bundled.
  final String? iosProfileModelPath;

  /// Redmi Note 9 ölçümünde CPU, GPU'dan hızlıydı (kare başına kopyalama maliyeti).
  final bool useGpu;

  final double confidenceThreshold;
  final double iouThreshold;
  final int maxDetections;

  /// Model yüklenince boş kareyle yapılan ısınma çıkarımı sayısı.
  final int warmupRuns;

  /// Eşikler `DetectionPolicy`'dedir; model düzeyi güven de oradan gelir.
  factory VisionConfig.fromPolicy(
    DetectionPolicy policy,
    ModelProfile profile, {
    String? variantFile,
  }) {
    final effective = policy.forProfile(profile);
    final modelPath = policy.modelPathFor(profile, variantFile: variantFile);

    return VisionConfig(
      modelPath: modelPath,
      iosProfileModelPath: policy.iosModelPathFor(modelPath),
      confidenceThreshold: effective.modelConfidence,
    );
  }

  /// Aynı ayarlarla başka bir model dosyası (karşılaştırma/benchmark dizisi için).
  /// [iosProfileModelPath] belongs to [path] (null = iOS baseline).
  VisionConfig withModelPath(String path, {String? iosProfileModelPath}) =>
      VisionConfig(
        modelPath: path,
        iosProfileModelPath: iosProfileModelPath,
        useGpu: useGpu,
        confidenceThreshold: confidenceThreshold,
        iouThreshold: iouThreshold,
        maxDetections: maxDetections,
        warmupRuns: warmupRuns,
      );

  const VisionConfig({
    this.modelPath = 'assets/models/variants/yolo26n_w8a32.tflite',
    this.iosProfileModelPath,
    this.useGpu = false,
    this.confidenceThreshold = 0.20,
    this.iouThreshold = 0.45,
    this.maxDetections = 20,
    this.warmupRuns = 1,
  });
}
