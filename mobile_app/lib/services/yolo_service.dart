
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import '../models/detected_object.dart';

class YoloService {
  final YOLO _model = YOLO(
    modelPath: 'assets/models/yolo26n_int8.tflite',
    task: YOLOTask.detect,
  );

  Future<void>? _loading;

  Future<void> initialize() {
    return _loading ??= _model.loadModel().catchError(
      (Object error) {
        _loading = null;
        throw error;
      },
    );
  }

  Future<List<DetectedObject>> detectFromBytes(
    Uint8List imageBytes,
  ) async {
    if (imageBytes.isEmpty) {
      throw ArgumentError('Image data cannot be empty.');
    }

    await initialize();

    final result = await _model.predict(
      imageBytes,
      confidenceThreshold: 0.25,
      iouThreshold: 0.45,
    );

    // DEBUG: YOLO sonucunun gerçek yapısını incele.
    debugPrint('EYECON YOLO KEYS: ${result.keys.toList()}');

    final rawBoxes = result['boxes'];

    if (rawBoxes is List) {
      debugPrint('EYECON DETECTION COUNT: ${rawBoxes.length}');

      if (rawBoxes.isNotEmpty) {
        debugPrint('EYECON FIRST BOX: ${rawBoxes.first}');
      }
    } else {
      debugPrint('EYECON RAW RESULT: $result');
    }

    if (rawBoxes is! List) {
      throw FormatException(
        'Unexpected YOLO result format: $result',
      );
    }

    return rawBoxes.map((box) {
      if (box is! Map) {
        throw const FormatException(
          'Invalid YOLO detection format.',
        );
      }

      return DetectedObject.fromMap(
        Map<String, dynamic>.from(box),
      );
    }).toList();
  }

  Future<List<DetectedObject>> detectFromFile(
    String imagePath,
  ) async {
    final bytes = await File(imagePath).readAsBytes();
    return detectFromBytes(bytes);
  }

  Future<Map<String, dynamic>> detectObjects(
    String imagePath,
  ) async {
    final objects = await detectFromFile(imagePath);

    return {
      'boxes': objects.map((object) {
        return {
          'class': object.className,
          'confidence': object.confidence,
        };
      }).toList(),
    };
  }
}
