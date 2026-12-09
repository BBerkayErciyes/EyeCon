/// Normalize (0..1) görüntü koordinatlarında kutu.
class BoundingBox {
  final double left;
  final double top;
  final double right;
  final double bottom;

  const BoundingBox({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  double get centerX => (left + right) / 2;

  double get centerY => (top + bottom) / 2;
}
