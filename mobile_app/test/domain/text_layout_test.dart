import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/text_layout.dart';

TextLineBox line(String t, double l, double top, double r, double b) =>
    TextLineBox(t, l, top, r, b);

void main() {
  const sorter = TextLayoutSorter();

  test('boş girdi ve boş satırlar', () {
    expect(sorter.text([]), '');
    expect(sorter.text([line('  ', 0, 0, 10, 10)]), '');
  });

  test('tek sütun: aşağıdan yukarı gelen girdi yukarıdan aşağı okunur', () {
    final lines = [
      line('üçüncü', 10, 120, 200, 140),
      line('ikinci', 10, 80, 200, 100),
      line('birinci', 10, 40, 200, 60),
    ];

    expect(sorter.text(lines), 'birinci ikinci üçüncü');
  });

  test('aynı satırdaki parçalar soldan sağa (hafif eğiklik toleranslı)', () {
    final lines = [
      line('sağ', 300, 43, 340, 63),
      line('orta', 150, 41, 220, 61),
      line('sol', 10, 40, 60, 60),
      line('alt', 10, 100, 60, 120),
    ];

    expect(sorter.text(lines), 'sol orta sağ alt');
  });

  test('iki sütun: önce sol sütun bütünüyle, sonra sağ', () {
    final lines = [
      line('R1', 400, 40, 600, 60),
      line('L1', 10, 40, 210, 60),
      line('R2', 400, 80, 600, 100),
      line('L2', 10, 80, 210, 100),
      line('R3', 400, 120, 600, 140),
      line('L3', 10, 120, 210, 140),
    ];

    expect(sorter.text(lines), 'L1 L2 L3 R1 R2 R3');
  });

  test('başlık iki sütunun üstünde: başlık, sol sütun, sağ sütun', () {
    final lines = [
      line('R1', 400, 100, 600, 120),
      line('BAŞLIK', 10, 20, 600, 50),
      line('L2', 10, 140, 210, 160),
      line('L1', 10, 100, 210, 120),
      line('R2', 400, 140, 600, 160),
    ];

    expect(sorter.text(lines), 'BAŞLIK L1 L2 R1 R2');
  });

  test('yakın kelimeler sütun sayılmaz (boşluk eşiğin altında)', () {
    final lines = [
      line('b', 60, 40, 100, 60),
      line('a', 10, 40, 50, 60),
      line('c', 110, 40, 150, 60),
    ];

    expect(sorter.text(lines), 'a b c');
  });

  test('paragraflar arası boşluk bantları ayırır', () {
    final lines = [
      line('p2 l1', 10, 200, 200, 220),
      line('p1 l2', 10, 70, 200, 90),
      line('p1 l1', 10, 40, 200, 60),
      line('p2 l2', 10, 230, 200, 250),
    ];

    expect(sorter.text(lines), 'p1 l1 p1 l2 p2 l1 p2 l2');
  });
}
