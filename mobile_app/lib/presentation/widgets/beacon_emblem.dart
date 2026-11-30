import 'package:flutter/material.dart';

/// The app's signature mark: an icon in a solid core with three sonar rings
/// around it, a nod to the distance bands of the glasses' sensors. Static on
/// purpose (no animation, see `docs/accessibility_audit.md`) and decorative:
/// the caller gives the meaning in text.
class BeaconEmblem extends StatelessWidget {
  final IconData icon;

  /// Core and ring colour.
  final Color color;

  /// Icon colour on the core.
  final Color onColor;
  final double size;

  const BeaconEmblem({
    super.key,
    required this.icon,
    required this.color,
    required this.onColor,
    this.size = 112,
  });

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: CustomPaint(
        painter: _RingPainter(color),
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child: Container(
              width: size * 0.56,
              height: size * 0.56,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              child: Icon(icon, size: size * 0.32, color: onColor),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final Color color;

  const _RingPainter(this.color);

  /// Radius (share of the half size) and opacity, inner to outer.
  static const List<(double, double)> _rings = [
    (0.70, 0.45),
    (0.85, 0.26),
    (1.00, 0.13),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final half = size.shortestSide / 2;

    for (final (radius, alpha) in _rings) {
      canvas.drawCircle(
        center,
        half * radius - 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) => oldDelegate.color != color;
}
