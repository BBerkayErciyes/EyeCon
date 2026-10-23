import 'package:flutter/material.dart';

import '../../domain/entities/detection.dart';
import '../../domain/services/obstacle_announcement_formatter.dart';

/// Önizleme üzerine çizilecek tek bir kutu. `rect` normalize (0..1) koordinattır
/// ve görüntünün tamamına göredir; çizimde önizleme boyutuyla ölçeklenir. Böylece
/// kamera çözünürlüğü ile ekran boyutu arasındaki fark ortadan kalkar.
class OverlayBox {
  final Rect rect;
  final String label;
  final Color color;
  final bool highlighted;

  const OverlayBox({
    required this.rect,
    required this.label,
    required this.color,
    this.highlighted = false,
  });
}

const ObstacleAnnouncementFormatter _formatter = ObstacleAnnouncementFormatter();

double _unit(double value) => value < 0 ? 0 : (value > 1 ? 1 : value);

/// Ekranda kısa mesafe gösterimi: "40 cm", "1,5 m".
String shortDistance(int mm) {
  if (mm < 1000) return '${(mm / 10).round()} cm';

  return '${(mm / 1000).toStringAsFixed(1).replaceAll('.', ',')} m';
}

/// Tespitlerden çizilecek kutuları üretir (saf işlev, kolay test edilir).
///
/// Renk mesafeye göre değişir (≤ 1 m kırmızı, ≤ 2 m turuncu, diğeri yeşil).
/// Eşya arama modunda aranan sınıf vurgulanır, diğerleri soluk çizilir.
List<OverlayBox> buildOverlayBoxes({
  required List<Detection> detections,
  required int? Function(Detection detection) distanceOf,
  String? targetClass,
}) {
  return [
    for (final detection in detections)
      _boxFor(detection, distanceOf(detection), targetClass),
  ];
}

OverlayBox _boxFor(Detection detection, int? distanceMm, String? targetClass) {
  final box = detection.box;
  final isTarget = targetClass != null && detection.className == targetClass;
  final percent = (detection.confidence * 100).round();
  final label = [
    _formatter.labelForClass(detection.className),
    '$percent%',
    if (distanceMm != null) shortDistance(distanceMm),
  ].join(' · ');

  return OverlayBox(
    rect: Rect.fromLTRB(
      _unit(box.left),
      _unit(box.top),
      _unit(box.right),
      _unit(box.bottom),
    ),
    label: label,
    color: _colorFor(distanceMm, isTarget, targetClass != null),
    highlighted: isTarget,
  );
}

Color _colorFor(int? distanceMm, bool isTarget, bool searching) {
  if (isTarget) return Colors.deepPurpleAccent;
  if (searching) return Colors.blueGrey;
  if (distanceMm != null && distanceMm <= 1000) return Colors.redAccent;
  if (distanceMm != null && distanceMm <= 2000) return Colors.orange;

  return Colors.green;
}

class DetectionOverlayPainter extends CustomPainter {
  final List<OverlayBox> boxes;

  const DetectionOverlayPainter(this.boxes);

  @override
  void paint(Canvas canvas, Size size) {
    for (final box in boxes) {
      final rect = Rect.fromLTRB(
        box.rect.left * size.width,
        box.rect.top * size.height,
        box.rect.right * size.width,
        box.rect.bottom * size.height,
      );

      canvas.drawRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = box.highlighted ? 5 : 3
          ..color = box.color,
      );

      final text = TextPainter(
        text: TextSpan(
          text: box.label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: size.width);

      // Etiket kutunun üstüne; yer yoksa içine yerleşir.
      final above = rect.top - text.height - 4;
      final top = above >= 0 ? above : rect.top + 2;

      canvas.drawRect(
        Rect.fromLTWH(rect.left, top, text.width + 8, text.height + 4),
        Paint()..color = box.color,
      );
      text.paint(canvas, Offset(rect.left + 4, top + 2));
    }
  }

  @override
  bool shouldRepaint(DetectionOverlayPainter oldDelegate) =>
      !identical(oldDelegate.boxes, boxes);
}

/// Önizlemenin üstüne bindirilen, dokunuşları geçiren kutu katmanı.
class DetectionOverlay extends StatelessWidget {
  final List<OverlayBox> boxes;

  const DetectionOverlay({super.key, required this.boxes});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        size: Size.infinite,
        painter: DetectionOverlayPainter(boxes),
      ),
    );
  }
}
