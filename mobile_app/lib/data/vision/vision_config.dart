import '../../domain/entities/model_profile.dart';
import '../../domain/services/detection_policy.dart';

/// INT8 yolo26n skorları float modele göre sıkışıktır (aynı sahnede en yüksek
/// güven ~0.69 iken PyTorch ~0.89, oran ≈ 0.78). Eşikler bu oranla aşağı
/// çekilmiştir; cihazda kalibre edilene kadar geçicidir.
class VisionConfig {
  /// Android modeli. iOS için Core ML model yolu ayrıca doğrulanmalıdır.
  final String modelPath;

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

    return VisionConfig(
      modelPath: policy.modelPathFor(profile, variantFile: variantFile),
      confidenceThreshold: effective.modelConfidence,
    );
  }

  /// Aynı ayarlarla başka bir model dosyası (karşılaştırma/benchmark dizisi için).
  VisionConfig withModelPath(String path) => VisionConfig(
        modelPath: path,
        useGpu: useGpu,
        confidenceThreshold: confidenceThreshold,
        iouThreshold: iouThreshold,
        maxDetections: maxDetections,
        warmupRuns: warmupRuns,
      );

  const VisionConfig({
    this.modelPath = 'assets/models/variants/yolo26n_w8a32.tflite',
    this.useGpu = false,
    this.confidenceThreshold = 0.20,
    this.iouThreshold = 0.45,
    this.maxDetections = 20,
    this.warmupRuns = 1,
  });
}
