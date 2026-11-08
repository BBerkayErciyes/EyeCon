import 'package:flutter/services.dart';

import '../../domain/entities/model_variant.dart';
import '../../domain/services/detection_policy.dart';
import 'tflite_metadata.dart';

/// Uygulama paketindeki (`AssetManifest`) `assets/models/variants/*.tflite`
/// dosyalarını listeler; boyut ve metadata her dosyanın baytlarından okunur
/// (yalnızca geliştirici paneli açılınca, geçici olarak belleğe alınır).
class AssetModelVariantSource implements ModelVariantSource {
  final AssetBundle _bundle;
  final String directory;

  AssetModelVariantSource({AssetBundle? bundle, String? directory})
    : _bundle = bundle ?? rootBundle,
      directory = directory ?? DetectionPolicy.variantsDirectory;

  @override
  Future<List<ModelVariant>> list() async {
    final manifest = await AssetManifest.loadFromAssetBundle(_bundle);
    final paths =
        manifest
            .listAssets()
            .where((p) => p.startsWith(directory) && p.endsWith('.tflite'))
            .toList()
          ..sort();
    final variants = <ModelVariant>[];

    for (final path in paths) {
      try {
        final data = await _bundle.load(path);
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final meta = TfliteMetadata.parse(bytes);

        variants.add(
          ModelVariant(
            fileName: path.substring(directory.length),
            assetPath: path,
            sizeBytes: data.lengthInBytes,
            inputSize: meta?.inputSize,
            summary: meta?.summary,
          ),
        );
      } catch (_) {
        // Okunamayan dosya listeye girmez (seçilirse zaten yüklenemezdi).
      }
    }

    return variants;
  }
}

/// Bir model dosyasının metadata'sı (giriş boyutu...) — [BENCH] satırları için.
Future<TfliteMetadata?> readModelMetadata(
  String assetPath, {
  AssetBundle? bundle,
}) async {
  try {
    final data = await (bundle ?? rootBundle).load(assetPath);

    return TfliteMetadata.parse(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } catch (_) {
    return null;
  }
}
