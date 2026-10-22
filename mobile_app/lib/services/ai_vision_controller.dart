
import 'dart:typed_data';

import '../models/detected_object.dart';
import 'find_item_service.dart';
import 'ocr_service.dart';
import 'yolo_service.dart';

class AiVisionController {
  final YoloService _yoloService = YoloService();
  final OcrService _ocrService = OcrService();

  late final FindItemService _findItemService =
      FindItemService(_yoloService);

  bool _disposed = false;

  void _ensureActive() {
    if (_disposed) {
      throw StateError('AI-Vision controller is disposed.');
    }
  }

  // YOLO26n: görüntüdeki nesneleri algılar.
  Future<List<DetectedObject>> detectObjects(
    Uint8List imageBytes,
  ) async {
    _ensureActive();
    return _yoloService.detectFromBytes(imageBytes);
  }

  // ML Kit: görüntüdeki metni okur.
  Future<String> readText(
    Uint8List imageBytes,
  ) async {
    _ensureActive();
    return _ocrService.recognizeFromBytes(imageBytes);
  }

  // YOLO26n: belirtilen nesne sınıfını arar.
  Future<DetectedObject?> findItem(
    Uint8List imageBytes,
    String targetClass,
  ) async {
    _ensureActive();

    return _findItemService.findItem(
      imageBytes: imageBytes,
      targetClass: targetClass,
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;

    _disposed = true;
    await _ocrService.dispose();
  }
}
