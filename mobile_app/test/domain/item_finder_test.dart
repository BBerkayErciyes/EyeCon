import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/services/item_finder.dart';

Detection _box(
  String className,
  double left,
  double right, {
  double confidence = 0.8,
}) {
  return Detection(
    className: className,
    confidence: confidence,
    box: BoundingBox(left: left, top: 0.2, right: right, bottom: 0.9),
  );
}

void main() {
  const finder = ItemFinder();

  test('yön, kutu merkezine göre üçte bir kuralıyla belirlenir', () {
    expect(
      finder.find([_box('bottle', 0.0, 0.2)], 'bottle')?.direction,
      Direction.left,
    );
    expect(
      finder.find([_box('bottle', 0.4, 0.6)], 'bottle')?.direction,
      Direction.center,
    );
    expect(
      finder.find([_box('bottle', 0.7, 0.9)], 'bottle')?.direction,
      Direction.right,
    );
  });

  test('aynı sınıftan birden çok varsa en güvenilir olan seçilir', () {
    final found = finder.find([
      _box('bottle', 0.0, 0.2, confidence: 0.5),
      _box('bottle', 0.7, 0.9, confidence: 0.9),
    ], 'bottle');

    expect(found?.direction, Direction.right);
    expect(found?.confidence, 0.9);
  });

  test('başka sınıflar ve düşük güvenli tespitler yok sayılır', () {
    expect(finder.find([_box('chair', 0.4, 0.6)], 'bottle'), isNull);
    expect(
      finder.find([_box('bottle', 0.4, 0.6, confidence: 0.1)], 'bottle'),
      isNull,
    );
    expect(finder.find([], 'bottle'), isNull);
  });

  test('mesafe, verilen işlevden alınır; işlev yoksa null kalır', () {
    final withDistance = finder.find(
      [_box('bottle', 0.4, 0.6)],
      'bottle',
      distanceOf: (_) => 1200,
    );
    final without = finder.find([_box('bottle', 0.4, 0.6)], 'bottle');

    expect(withDistance?.distanceMm, 1200);
    expect(without?.distanceMm, isNull);
  });
}
