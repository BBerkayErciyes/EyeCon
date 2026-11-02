/// Eklentiye GERÇEKTEN verilen model dosyasının kimliği (bir dedektör yüklendikten sonra).
///
/// Aynı adlı iki dosya (ör. `assets/models/yolo26n_int8.tflite` ve
/// `assets/models/variants/yolo26n_int8.tflite`) bayt düzeyinde farklıdır; bu kayıt
/// hangisinin yüklendiğini sha256 ile kanıtlar.
class LoadedModel {
  /// `assets/models/` altındaki yol, uzantısız (`variants/yolo26n_int8`).
  final String name;
  final String assetPath;

  /// Eklentiye verilen mutlak dosya yolu (içerik adresli, benzersiz).
  final String filePath;
  final int sizeBytes;
  final String sha256;

  /// Gömülü metadata'dan: kalibrasyon dosyası, exporter (Ultralytics) sürümü, özet.
  final String? calibration;
  final String? exporterVersion;
  final String? metadataSummary;

  /// Önceki bir yüklemeden kalan hazırlanmış dosya yeniden kullanıldı mı.
  final bool reusedFile;

  const LoadedModel({
    required this.name,
    required this.assetPath,
    required this.filePath,
    required this.sizeBytes,
    required this.sha256,
    this.calibration,
    this.exporterVersion,
    this.metadataSummary,
    this.reusedFile = false,
  });

  String get shortSha => sha256.length <= 12 ? sha256 : sha256.substring(0, 12);

  /// Günlük satırı gövdesi: `asset=… dosya=… boyut=… sha256=… kalibrasyon=… exporter=…`.
  String describe() {
    return 'asset=$assetPath dosya=$filePath boyut=$sizeBytes B sha256=$sha256 '
        'kalibrasyon=${calibration ?? 'yok'} exporter=${exporterVersion ?? 'yok'}';
  }
}

/// Yüklediği modelin kimliğini bildiren dedektör (yüklenmeden önce null).
abstract interface class LoadedModelSource {
  LoadedModel? get loadedModel;
}
