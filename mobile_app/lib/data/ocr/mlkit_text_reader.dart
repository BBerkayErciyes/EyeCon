import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../../domain/ports/text_reader_port.dart';
import '../../domain/services/image_orientation.dart';
import '../../domain/services/ocr_reading.dart';
import '../../domain/services/text_layout.dart';

/// ML Kit (Latin alfabesi; Türkçe karakterlerin çoğunu tanır) ile metin okuma.
/// Tanıyıcı ilk kullanımda oluşturulur, böylece uygulama açılışını yavaşlatmaz.
///
/// Metin, ML Kit'in blok sırasına değil satırların geometrisine göre dizilir
/// (`TextLayoutSorter`): ML Kit sırası fotoğrafta sıklıkla aşağıdan yukarıdır.
/// Görüntü dosyası dik ve EXIF'siz verilir (bkz. `jpegNormalizer`), bu yüzden
/// ML Kit'e ayrıca bir dönüş bildirilmez.
class MlKitTextReader implements TextReaderPort {
  final TextLayoutSorter _sorter;
  final void Function(String message)? _log;

  TextRecognizer? _recognizer;

  MlKitTextReader({
    TextLayoutSorter sorter = const TextLayoutSorter(),
    void Function(String message)? log,
  }) : _sorter = sorter,
       _log = log;

  @override
  Future<OcrReading> readText(Uint8List jpegBytes) async {
    if (jpegBytes.isEmpty) throw ArgumentError('Görüntü verisi boş.');

    final recognizer = _recognizer ??= TextRecognizer(
      script: TextRecognitionScript.latin,
    );

    // ML Kit dosya yolu ister; geçici dizin okuma bitince silinir.
    final directory = await Directory.systemTemp.createTemp('eyecon_ocr_');
    final file = File('${directory.path}${Platform.pathSeparator}frame.jpg');

    try {
      await file.writeAsBytes(jpegBytes, flush: true);

      final watch = Stopwatch()..start();
      final result = await recognizer.processImage(
        InputImage.fromFilePath(file.path),
      );
      final lines = [
        for (final block in result.blocks)
          for (final line in block.lines)
            TextLineBox(
              line.text,
              line.boundingBox.left,
              line.boundingBox.top,
              line.boundingBox.right,
              line.boundingBox.bottom,
              confidence: line.confidence,
            ),
      ];
      final reading = readingFromLines(lines, sorter: _sorter);
      final info = readJpegInfo(jpegBytes);

      _log?.call(
        '[OCR] görüntü=${info ?? 'okunamadı'} blok=${result.blocks.length} '
        'satır=${lines.length} mlkitUzunluk=${result.text.length} '
        'eminUzunluk=${reading.text.length} '
        'güven=${lines.map((l) => l.confidence?.toStringAsFixed(2) ?? '-').join(',')} '
        'süre=${watch.elapsedMilliseconds}ms',
      );
      _log?.call(
        '[OCR] sıralama değişti=${_orderChanged(lines, _sorter.sort(lines))}',
      );

      return reading;
    } finally {
      try {
        await directory.delete(recursive: true);
      } catch (_) {
        // Geçici dosya silinemezse okuma sonucu etkilenmemeli.
      }
    }
  }

  /// Only whether the sorter moved lines; never the text itself.
  bool _orderChanged(List<TextLineBox> a, List<TextLineBox> b) {
    if (a.length != b.length) return true;

    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return true;
    }

    return false;
  }

  @override
  Future<void> dispose() async {
    final recognizer = _recognizer;

    _recognizer = null;

    await recognizer?.close();
  }
}
