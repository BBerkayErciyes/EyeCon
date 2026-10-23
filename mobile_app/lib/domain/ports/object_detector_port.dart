import 'dart:typed_data';

import '../entities/detection_result.dart';

abstract class ObjectDetectorPort {
  /// Benchmark ve loglarda görünen ad (ör. `tflite-isolate/gpu`).
  String get name;

  bool get isBusy;

  Future<void> initialize();

  /// null: dedektör meşgul olduğu için kare atıldı.
  Future<DetectionResult?> detect(Uint8List jpegBytes);

  Future<void> dispose();
}
