import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/presentation/widgets/detection_overlay.dart';

Detection _detection(
  String className,
  double left,
  double top,
  double right,
  double bottom, {
  double confidence = 0.8,
}) {
  return Detection(
    className: className,
    confidence: confidence,
    box: BoundingBox(left: left, top: top, right: right, bottom: bottom),
  );
}

void main() {
  group('shortDistance', () {
    test('1 m altı santim, üstü virgüllü metre', () {
      expect(shortDistance(450), '45 cm');
      expect(shortDistance(1000), '1,0 m');
      expect(shortDistance(1732), '1,7 m');
    });
  });

  group('buildOverlayBoxes', () {
    test(
      'etiket: Türkçe ad · güven · mesafe; koordinatlar normalize kalır',
      () {
        final boxes = buildOverlayBoxes(
          detections: [_detection('person', 0.1, 0.2, 0.4, 0.9)],
          distanceOf: (_) => 1732,
        );

        expect(boxes.single.label, 'insan · 80% · 1,7 m');
        expect(boxes.single.rect, const Rect.fromLTRB(0.1, 0.2, 0.4, 0.9));
      },
    );

    test('mesafe tahmini yoksa etikette mesafe olmaz', () {
      final boxes = buildOverlayBoxes(
        detections: [_detection('chair', 0.1, 0.2, 0.4, 0.9)],
        distanceOf: (_) => null,
      );

      expect(boxes.single.label, 'sandalye · 80%');
    });

    test('kutu görüntü dışına taşarsa [0,1] aralığına kırpılır', () {
      final boxes = buildOverlayBoxes(
        detections: [_detection('person', -0.2, -0.1, 1.3, 1.1)],
        distanceOf: (_) => null,
      );

      expect(boxes.single.rect, const Rect.fromLTRB(0, 0, 1, 1));
    });

    test('renk mesafeye göre değişir', () {
      Color colorAt(int mm) => buildOverlayBoxes(
        detections: [_detection('person', 0.1, 0.1, 0.4, 0.9)],
        distanceOf: (_) => mm,
      ).single.color;

      expect(colorAt(800), Colors.redAccent);
      expect(colorAt(1500), Colors.orange);
      expect(colorAt(3000), Colors.green);
    });

    test('arama modunda aranan sınıf vurgulanır, diğerleri soluk çizilir', () {
      final boxes = buildOverlayBoxes(
        detections: [
          _detection('bottle', 0.1, 0.1, 0.3, 0.5),
          _detection('chair', 0.5, 0.1, 0.9, 0.9),
        ],
        distanceOf: (_) => 800,
        targetClass: 'bottle',
      );

      expect(boxes[0].highlighted, isTrue);
      expect(boxes[0].color, Colors.deepPurpleAccent);
      expect(boxes[1].highlighted, isFalse);
      expect(boxes[1].color, Colors.blueGrey);
    });

    test('tespit yoksa kutu da yoktur', () {
      expect(
        buildOverlayBoxes(detections: const [], distanceOf: (_) => null),
        isEmpty,
      );
    });
  });

  testWidgets('DetectionOverlay kutuları hatasız çizer', (tester) async {
    final boxes = buildOverlayBoxes(
      detections: [
        _detection('person', 0.1, 0.2, 0.4, 0.9),
        _detection('bottle', 0.0, 0.0, 0.1, 0.1),
      ],
      distanceOf: (_) => 900,
      targetClass: 'bottle',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: DetectionOverlay(boxes: boxes),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(CustomPaint), findsWidgets);
  });
}
