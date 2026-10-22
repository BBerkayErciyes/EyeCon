
import 'dart:async';
import 'dart:typed_data';

import '../models/detected_object.dart';
import 'ai_vision_controller.dart';

class VisionPipeline {
  final AiVisionController _vision = AiVisionController();

  // AI işlemlerini sırayla çalıştırır.
  Future<void> _queue = Future<void>.value();

  bool _closed = false;
  bool _autoDetectionPending = false;

  DateTime? _lastAutomaticDetection;

  // Başlangıç ayarıdır, gerçek cihaz testlerinde değişebilir.
  final Duration automaticDetectionInterval;

  VisionPipeline({
    this.automaticDetectionInterval =
        const Duration(milliseconds: 500),
  });

  // İşlemleri aynı anda başlatmak yerine sıraya alır.
  Future<T> _enqueue<T>(Future<T> Function() action) {
    if (_closed) {
      return Future<T>.error(
        StateError('VisionPipeline has been closed.'),
      );
    }

    final completer = Completer<T>();

    _queue = _queue.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });

    return completer.future;
  }

  // ESP32 engel bildirdiğinde otomatik YOLO analizi.
  // null: yeni bir analiz başlatılmadı.
  Future<List<DetectedObject>?> processObstacleFrame(
    Uint8List imageBytes,
  ) {
    if (_closed) {
      return Future.error(
        StateError('VisionPipeline has been closed.'),
      );
    }

    if (_autoDetectionPending) {
      return Future.value(null);
    }

    final now = DateTime.now();

    if (_lastAutomaticDetection != null &&
        now.difference(_lastAutomaticDetection!) <
            automaticDetectionInterval) {
      return Future.value(null);
    }

    _lastAutomaticDetection = now;
    _autoDetectionPending = true;

    return _enqueue(
      () => _vision.detectObjects(imageBytes),
    ).whenComplete(() {
      _autoDetectionPending = false;
    });
  }

  // Kullanıcı metin okumak istediğinde.
  Future<String> readText(Uint8List imageBytes) {
    return _enqueue(
      () => _vision.readText(imageBytes),
    );
  }

  // Kullanıcı belirli bir nesneyi aradığında.
  Future<DetectedObject?> findItem(
    Uint8List imageBytes,
    String targetClass,
  ) {
    return _enqueue(
      () => _vision.findItem(imageBytes, targetClass),
    );
  }

  // Kullanıcı tüm nesneleri öğrenmek istediğinde.
  Future<List<DetectedObject>> detectObjects(
    Uint8List imageBytes,
  ) {
    return _enqueue(
      () => _vision.detectObjects(imageBytes),
    );
  }

  // Uygulama kapatılırken kaynakları temizler.
  Future<void> dispose() async {
    if (_closed) return;

    _closed = true;

    await _queue;
    await _vision.dispose();
  }
}
