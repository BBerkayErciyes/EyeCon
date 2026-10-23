import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../../domain/ports/text_reader_port.dart';

/// ML Kit (Latin alfabesi; Türkçe karakterlerin çoğunu tanır) ile metin okuma.
/// Tanıyıcı ilk kullanımda oluşturulur, böylece uygulama açılışını yavaşlatmaz.
class MlKitTextReader implements TextReaderPort {
  TextRecognizer? _recognizer;

  @override
  Future<String> readText(Uint8List jpegBytes) async {
    if (jpegBytes.isEmpty) throw ArgumentError('Görüntü verisi boş.');

    final recognizer =
        _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);

    // ML Kit dosya yolu ister; geçici dizin okuma bitince silinir.
    final directory = await Directory.systemTemp.createTemp('eyecon_ocr_');
    final file = File('${directory.path}${Platform.pathSeparator}frame.jpg');

    try {
      await file.writeAsBytes(jpegBytes, flush: true);

      final result =
          await recognizer.processImage(InputImage.fromFilePath(file.path));

      return result.text;
    } finally {
      try {
        await directory.delete(recursive: true);
      } catch (_) {
        // Geçici dosya silinemezse okuma sonucu etkilenmemeli.
      }
    }
  }

  @override
  Future<void> dispose() async {
    final recognizer = _recognizer;

    _recognizer = null;

    await recognizer?.close();
  }
}
