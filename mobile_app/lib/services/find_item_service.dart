
import 'dart:typed_data';

import '../models/detected_object.dart';
import 'yolo_service.dart';

class FindItemService {
  final YoloService _yoloService;

  FindItemService(this._yoloService);

  Future<DetectedObject?> findItem({
    required Uint8List imageBytes,
    required String targetClass,
    double minConfidence = 0.25,
  }) async {
    final target = targetClass.trim().toLowerCase();

    if (target.isEmpty) {
      throw ArgumentError('Target object is required.');
    }

    final objects = await _yoloService.detectFromBytes(
      imageBytes,
    );

    final matches = objects.where((object) {
      return object.className.toLowerCase() == target &&
          object.confidence >= minConfidence;
    }).toList();

    if (matches.isEmpty) {
      return null;
    }

    matches.sort(
      (a, b) => b.confidence.compareTo(a.confidence),
    );

    return matches.first;
  }
}
