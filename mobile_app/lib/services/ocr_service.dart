
import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

class OcrService {
  final TextRecognizer _recognizer = TextRecognizer(
    script: TextRecognitionScript.latin,
  );

  Future<String> recognizeText(String imagePath) async {
    final image = InputImage.fromFilePath(imagePath);
    final result = await _recognizer.processImage(image);
    return result.text;
  }

  Future<String> recognizeFromBytes(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) {
      throw ArgumentError('Image data cannot be empty.');
    }

    final directory = await getTemporaryDirectory();

    final file = File(
      '${directory.path}/eyecon_ocr_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );

    await file.writeAsBytes(imageBytes);

    try {
      return await recognizeText(file.path);
    } finally {
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  Future<void> dispose() async {
    await _recognizer.close();
  }
}
