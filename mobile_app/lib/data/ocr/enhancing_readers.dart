import 'dart:typed_data';

import '../../domain/ports/barcode_reader_port.dart';
import '../../domain/ports/text_reader_port.dart';
import '../../domain/services/ocr_text_choice.dart';
import 'jpeg_enhancer.dart';

/// Formats without a mandatory check digit. Enhancement can turn noise into
/// bars, and a misread number would look up the wrong product (and its
/// allergens), so these are only accepted from the original frame.
const Set<String> kUncheckedBarcodeFormats = {
  'itf',
  'codabar',
  'code39',
  'unknown',
};

/// Reads the original frame first; only when it has no barcode, an enhanced
/// copy. A problem in the second attempt counts as "no barcode".
class EnhancingBarcodeReader implements BarcodeReaderPort {
  final BarcodeReaderPort _inner;
  final JpegEnhancer _enhance;
  final void Function(String message)? _log;

  EnhancingBarcodeReader(
    this._inner, {
    JpegEnhancer enhance = enhanceBarcodeInIsolate,
    void Function(String message)? log,
  }) : _enhance = enhance,
       _log = log;

  @override
  Future<List<BarcodeResult>> read(Uint8List jpegBytes) async {
    final original = await _inner.read(jpegBytes);

    if (original.isNotEmpty) return original;

    final watch = Stopwatch()..start();

    try {
      final enhanced = await _enhance(jpegBytes);

      if (enhanced == null) return original;

      final enhanceMs = watch.elapsedMilliseconds;
      final found = [
        for (final barcode in await _inner.read(enhanced))
          if (!kUncheckedBarcodeFormats.contains(barcode.format)) barcode,
      ];

      _log?.call(
        '[BARCODE] ön işleme bulgu=${found.length} iyileştirme_ms=$enhanceMs '
        'toplam_ms=${watch.elapsedMilliseconds}',
      );

      return found;
    } catch (error) {
      _log?.call('[BARCODE] ön işleme hata=${error.runtimeType}');

      return original;
    }
  }

  @override
  Future<void> dispose() => _inner.dispose();
}

/// Reads the original frame and an enhanced copy and keeps the reading with
/// clearly more words ([chooseOcrText]). A problem in the second attempt keeps
/// the original reading. The text itself is never logged.
class EnhancingTextReader implements TextReaderPort {
  final TextReaderPort _inner;
  final JpegEnhancer _enhance;
  final void Function(String message)? _log;

  EnhancingTextReader(
    this._inner, {
    JpegEnhancer enhance = enhanceTextInIsolate,
    void Function(String message)? log,
  }) : _enhance = enhance,
       _log = log;

  @override
  Future<OcrReading> readText(Uint8List jpegBytes) async {
    final original = await _inner.readText(jpegBytes);
    final watch = Stopwatch()..start();

    try {
      final enhanced = await _enhance(jpegBytes);

      if (enhanced == null) return original;

      final second = await _inner.readText(enhanced);
      final chosen = chooseOcrText(original, second);

      _log?.call(
        '[OCR] ön işleme orijinal=${readableCharacters(original.text)} '
        'iyileştirilmiş=${readableCharacters(second.text)} '
        'seçilen=${identical(chosen, original) ? 'orijinal' : 'iyileştirilmiş'} '
        'ek_ms=${watch.elapsedMilliseconds}',
      );

      return chosen;
    } catch (error) {
      _log?.call('[OCR] ön işleme hata=${error.runtimeType}');

      return original;
    }
  }

  @override
  Future<void> dispose() => _inner.dispose();
}
