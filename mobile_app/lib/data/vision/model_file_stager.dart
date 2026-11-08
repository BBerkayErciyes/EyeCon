import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/loaded_model.dart';
import '../../domain/services/detection_policy.dart';
import 'tflite_metadata.dart';

typedef AssetBytesLoader = Future<Uint8List> Function(String assetPath);

/// Paket içindeki bir `.tflite` dosyasını, eklentiye vermeden önce İÇERİK ADRESLİ benzersiz
/// bir dosyaya hazırlar (`<destek>/eyecon_models/<sha256[0..16]>_<ad>.tflite`).
///
/// Neden: `ultralytics_yolo` 0.6.16 bir asset'i `<documents>/<dosya adı>` olarak kopyalar ve
/// dosya zaten varsa İÇERİĞİNE BAKMADAN onu kullanır (`yolo_model_resolver.dart`,
/// `_copyFlutterAssetToDocuments`). Dolayısıyla farklı klasörlerdeki aynı adlı iki dosya
/// (`assets/models/yolo26n_int8.tflite` ve `assets/models/variants/yolo26n_int8.tflite`)
/// karışır: ilk yüklenen, uygulama güncellense bile sonsuza dek kullanılır. Biz mutlak yol
/// verdiğimizde eklenti kopyalamaz; yol sha256 içerdiği için iki farklı dosya asla aynı
/// yolu paylaşmaz ve GPU program önbelleği (ad + uzunluk anahtarı) de karışmaz.
class ModelFileStager {
  final Future<Directory> Function() _stagingDirectory;
  final Future<Directory?> Function()? _legacyDirectory;
  final AssetBytesLoader _loadAsset;

  ModelFileStager({
    required Future<Directory> Function() stagingDirectory,
    Future<Directory?> Function()? legacyDirectory,
    AssetBytesLoader? loadAsset,
  }) : _stagingDirectory = stagingDirectory,
       _legacyDirectory = legacyDirectory,
       _loadAsset = loadAsset ?? _defaultLoader;

  /// Gerçek cihaz: uygulama destek klasörü; eski eklenti kopyaları documents'ta aranır.
  factory ModelFileStager.platform() {
    return ModelFileStager(
      stagingDirectory: () async {
        final support = await getApplicationSupportDirectory();

        return Directory(p.join(support.path, 'eyecon_models'));
      },
      legacyDirectory: getApplicationDocumentsDirectory,
    );
  }

  static Future<Uint8List> _defaultLoader(String assetPath) async {
    final data = await rootBundle.load(assetPath);

    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// [assetPath] (`assets/models/...tflite`) dosyasını hazırlar ve kimliğini döndürür.
  Future<LoadedModel> stage(String assetPath) async {
    final bytes = await _loadAsset(assetPath);
    final digest = sha256.convert(bytes).toString();
    final directory = await _stagingDirectory();

    await directory.create(recursive: true);

    final target = File(
      p.join(
        directory.path,
        '${digest.substring(0, 16)}_${p.basename(assetPath)}',
      ),
    );
    var reused = false;

    if (await target.exists() && await target.length() == bytes.length) {
      reused = true;
    } else {
      final temporary = File(
        '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );

      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(target.path);
    }

    await _removeLegacyCopy(assetPath);

    final metadata = TfliteMetadata.parse(bytes);

    return LoadedModel(
      name: DetectionPolicy.modelNameOf(assetPath),
      assetPath: assetPath,
      filePath: target.path,
      sizeBytes: bytes.length,
      sha256: digest,
      calibration: metadata?.calibrationData?.split('/').last,
      exporterVersion: metadata?.version,
      metadataSummary: metadata?.summary,
      reusedFile: reused,
    );
  }

  /// Eski eklenti önbelleği (`<documents>/<ad>.tflite`) artık kullanılmaz ve yanlış dosyayı
  /// temsil edebilir; silinir (hata yutulur).
  Future<void> _removeLegacyCopy(String assetPath) async {
    try {
      final directory = await _legacyDirectory?.call();

      if (directory == null) return;

      final legacy = File(p.join(directory.path, p.basename(assetPath)));

      if (await legacy.exists()) await legacy.delete();
    } catch (_) {}
  }
}
