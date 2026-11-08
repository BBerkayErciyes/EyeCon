import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';

import '../../domain/ports/barcode_reader_port.dart';

/// ML Kit barkod/QR okuyucu. Görüntü dik ve EXIF'siz verilir (bkz.
/// `jpegNormalizer`), bu yüzden ML Kit'e ayrıca dönüş bildirilmez. Tarayıcı
/// ilk kullanımda oluşturulur.
class MlKitBarcodeReader implements BarcodeReaderPort {
  final void Function(String message)? _log;

  BarcodeScanner? _scanner;

  MlKitBarcodeReader({void Function(String message)? log}) : _log = log;

  @override
  Future<List<BarcodeResult>> read(Uint8List jpegBytes) async {
    if (jpegBytes.isEmpty) throw ArgumentError('Görüntü verisi boş.');

    final scanner = _scanner ??= BarcodeScanner(formats: [BarcodeFormat.all]);
    final directory = await Directory.systemTemp.createTemp('eyecon_barcode_');
    final file = File('${directory.path}${Platform.pathSeparator}frame.jpg');

    try {
      await file.writeAsBytes(jpegBytes, flush: true);

      final found = await scanner.processImage(
        InputImage.fromFilePath(file.path),
      );
      final results = <({BarcodeResult result, double area})>[];

      for (final barcode in found) {
        final value = barcode.rawValue ?? barcode.displayValue;

        if (value == null || value.isEmpty) continue;

        final box = barcode.boundingBox;

        results.add((
          result: BarcodeResult(value: value, format: barcode.format.name),
          area: box.width * box.height,
        ));
      }

      results.sort((a, b) => b.area.compareTo(a.area));

      _log?.call(
        '[BARCODE] ml kit bulgu=${found.length} kullanılabilir=${results.length}',
      );

      return [for (final r in results) r.result];
    } finally {
      try {
        await directory.delete(recursive: true);
      } catch (_) {
        // Geçici dosya silinemezse sonuç etkilenmemeli.
      }
    }
  }

  @override
  Future<void> dispose() async {
    final scanner = _scanner;

    _scanner = null;

    await scanner?.close();
  }
}
