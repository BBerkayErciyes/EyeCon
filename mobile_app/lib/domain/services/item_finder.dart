import '../entities/detection.dart';
import '../entities/direction.dart';

class FoundItem {
  final String className;
  final Direction direction;

  /// Tahmin edilemiyorsa null.
  final int? distanceMm;
  final double confidence;

  const FoundItem({
    required this.className,
    required this.direction,
    required this.confidence,
    this.distanceMm,
  });
}

/// Model etiketleri eklentiye göre büyük/küçük harf ya da `_` ile gelebilir
/// ("cell phone", "Cell_Phone"); karşılaştırma bu farkları yok sayar.
String normalizeClassName(String name) => name
    .trim()
    .toLowerCase()
    .replaceAll('_', ' ')
    .replaceAll(RegExp(r'\s+'), ' ');

/// Tespitler arasından aranan sınıfı bulur; yönü kutunun yatay konumundan
/// (üçte bir kuralı), mesafeyi dışarıdan verilen işlevden alır. Saf iş mantığı.
class ItemFinder {
  final double minConfidence;
  final double centerBandStart;
  final double centerBandEnd;

  const ItemFinder({
    this.minConfidence = 0.25,
    this.centerBandStart = 1 / 3,
    this.centerBandEnd = 2 / 3,
  });

  /// Aranan sınıftan birden çok tespit varsa en güvenilir olanı seçilir.
  FoundItem? find(
    List<Detection> detections,
    String targetClass, {
    int? Function(Detection detection)? distanceOf,
  }) {
    Detection? best;

    final wanted = normalizeClassName(targetClass);

    for (final detection in detections) {
      if (normalizeClassName(detection.className) != wanted) continue;
      if (detection.confidence < minConfidence) continue;

      if (best == null || detection.confidence > best.confidence) {
        best = detection;
      }
    }

    if (best == null) return null;

    return FoundItem(
      className: targetClass,
      direction: _directionOf(best.box.centerX),
      confidence: best.confidence,
      distanceMm: distanceOf?.call(best),
    );
  }

  Direction _directionOf(double centerX) {
    if (centerX < centerBandStart) return Direction.left;
    if (centerX > centerBandEnd) return Direction.right;
    return Direction.center;
  }
}
