import '../services/detection_policy.dart';

/// `assets/models/variants/` altında GERÇEKTEN bulunan bir model dosyası.
class ModelVariant {
  /// `yolo26s_int8.tflite`
  final String fileName;
  final String assetPath;
  final int sizeBytes;

  /// Metadata'dan: giriş boyutu (kare) ve kısa özet ("int8 · kalibrasyon coco8.yaml").
  final int? inputSize;
  final String? summary;

  const ModelVariant({
    required this.fileName,
    required this.assetPath,
    required this.sizeBytes,
    this.inputSize,
    this.summary,
  });

  /// `variants/yolo26s_int8` (güven ölçeği anahtarı ve günlüklerdeki ad).
  String get name => DetectionPolicy.modelNameOf(assetPath);

  /// Görünen kısa ad: `yolo26s_int8`.
  String get stem => name.split('/').last;

  double get sizeMb => sizeBytes / 1e6;

  /// Seçici etiketi: "yolo26s_int8 · 10.2 MB".
  String get label => '$stem · ${sizeMb.toStringAsFixed(1)} MB';
}

abstract class ModelVariantSource {
  /// Pakette bulunan `.tflite` dosyaları (ada göre sıralı).
  Future<List<ModelVariant>> list();
}
