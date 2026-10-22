
enum ObjectDirection {
  left,
  center,
  right,
  unknown,
}

class DetectedObject {
  final String className;
  final double confidence;

  final double? x1;
  final double? y1;
  final double? x2;
  final double? y2;

  const DetectedObject({
    required this.className,
    required this.confidence,
    this.x1,
    this.y1,
    this.x2,
    this.y2,
  });

  double? get centerX {
    if (x1 == null || x2 == null) return null;
    return (x1! + x2!) / 2;
  }

  ObjectDirection get direction {
    final center = centerX;

    if (center == null) {
      return ObjectDirection.unknown;
    }

    if (center < 1 / 3) {
      return ObjectDirection.left;
    }

    if (center > 2 / 3) {
      return ObjectDirection.right;
    }

    return ObjectDirection.center;
  }

  String get directionLabel {
    switch (direction) {
      case ObjectDirection.left:
        return 'left';
      case ObjectDirection.center:
        return 'center';
      case ObjectDirection.right:
        return 'right';
      case ObjectDirection.unknown:
        return 'unknown';
    }
  }

  factory DetectedObject.fromMap(Map<String, dynamic> data) {
    double? readDouble(String key) {
      final value = data[key];

      if (value is num) {
        return value.toDouble();
      }

      return null;
    }

    return DetectedObject(
      className: (data['className'] ??
              data['class'] ??
              data['name'] ??
              'unknown')
          .toString(),
      confidence: readDouble('confidence') ?? 0.0,
      x1: readDouble('x1_norm'),
      y1: readDouble('y1_norm'),
      x2: readDouble('x2_norm'),
      y2: readDouble('y2_norm'),
    );
  }
}
