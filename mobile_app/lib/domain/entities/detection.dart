import 'bounding_box.dart';

class Detection {
  final String className;
  final double confidence;
  final BoundingBox box;

  const Detection({
    required this.className,
    required this.confidence,
    required this.box,
  });
}
