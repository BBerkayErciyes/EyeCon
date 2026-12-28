/// OCR'ın bulduğu tek bir satır ve görüntüdeki kutusu (piksel).
class TextLineBox {
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  /// 0..1 from the recognizer; null when it gives none.
  final double? confidence;

  const TextLineBox(
    this.text,
    this.left,
    this.top,
    this.right,
    this.bottom, {
    this.confidence,
  });

  double get height => bottom - top;
}

/// OCR satırlarını okuma sırasına dizer: yukarıdan aşağı, aynı satırdakiler
/// soldan sağa, yan yana sütunlar önce soldaki bütünüyle.
///
/// ML Kit blokları kendi iç sırasıyla verir; fotoğrafta bu sıra çoğu kez
/// aşağıdan yukarı çıkar. Burada yalnızca geometri kullanılır (XY-kesim):
/// geniş bir dikey boşluk (sütun arası) varsa sütunlara, yoksa yatay boşluklarla
/// bantlara bölünür ve özyinelenir.
class TextLayoutSorter {
  /// Sütun ayracı sayılan en küçük yatay boşluk (ortanca satır yüksekliği çarpanı).
  final double gutterFactor;

  const TextLayoutSorter({this.gutterFactor = 2.0});

  List<TextLineBox> sort(List<TextLineBox> lines) {
    final usable = lines.where((l) => l.text.trim().isNotEmpty).toList();

    if (usable.isEmpty) return const [];

    return _cut(usable);
  }

  /// Okuma sırasındaki metin; satırlar boşlukla birleştirilir.
  String text(List<TextLineBox> lines) =>
      sort(lines).map((l) => l.text.trim()).join(' ');

  List<TextLineBox> _cut(List<TextLineBox> boxes) {
    if (boxes.length == 1) return boxes;

    final columns = _split(
      boxes,
      start: (b) => b.left,
      end: (b) => b.right,
      minGap: _median(boxes.map((b) => b.height).toList()) * gutterFactor,
      largestOnly: false,
    );

    // Gerçek sütun: her iki yanında da en az iki satır üst üste durmalı. Aksi
    // halde aynı satırdaki uzak parçalar (ör. tablo hücreleri) bölünürdü.
    if (columns.length > 1 && columns.every((c) => _rowCount(c) >= 2)) {
      return [for (final c in columns) ..._cut(c)];
    }

    final bands = _split(
      boxes,
      start: (b) => b.top,
      end: (b) => b.bottom,
      minGap: 0,
      // Yalnızca en büyük boşluktan kesilir; alt kümede sütunlar yeniden aranır
      // (başlık + iki sütun durumunda satırlar arası boşluklar sütunları bozmasın).
      largestOnly: true,
    );

    if (bands.length > 1) return [for (final b in bands) ..._cut(b)];

    return _rowMajor(boxes);
  }

  /// Boşluğun (> [minGap]) iki yanındaki gruplara böler; boşluk yoksa tek grup.
  List<List<TextLineBox>> _split(
    List<TextLineBox> boxes, {
    required double Function(TextLineBox) start,
    required double Function(TextLineBox) end,
    required double minGap,
    required bool largestOnly,
  }) {
    final sorted = [...boxes]..sort((a, b) => start(a).compareTo(start(b)));
    final groups = <List<TextLineBox>>[
      [sorted.first],
    ];
    final gaps = <double>[];
    var reach = end(sorted.first);

    for (final box in sorted.skip(1)) {
      final gap = start(box) - reach;

      if (gap > minGap) {
        groups.add([box]);
        gaps.add(gap);
      } else {
        groups.last.add(box);
      }

      if (end(box) > reach) reach = end(box);
    }

    if (!largestOnly || groups.length <= 2) return groups;

    // En büyük boşluğun iki yanını birleştirerek iki gruba indirge.
    var widest = 0;

    for (var i = 1; i < gaps.length; i++) {
      if (gaps[i] > gaps[widest]) widest = i;
    }

    return [
      [for (final g in groups.sublist(0, widest + 1)) ...g],
      [for (final g in groups.sublist(widest + 1)) ...g],
    ];
  }

  /// Bölünemeyen küme: dikey örtüşen satırlar aynı satırdır (hafif eğiklik
  /// toleranslı); satırlar yukarıdan aşağı, içleri soldan sağa.
  List<TextLineBox> _rowMajor(List<TextLineBox> boxes) {
    final sorted = [...boxes]..sort((a, b) => a.top.compareTo(b.top));
    final rows = <List<TextLineBox>>[];

    for (final box in sorted) {
      final row = rows.isEmpty ? null : rows.last;

      if (row != null && _sameRow(row, box)) {
        row.add(box);
      } else {
        rows.add([box]);
      }
    }

    return [
      for (final row in rows)
        ...(row..sort((a, b) => a.left.compareTo(b.left))),
    ];
  }

  int _rowCount(List<TextLineBox> boxes) {
    final sorted = [...boxes]..sort((a, b) => a.top.compareTo(b.top));
    final rows = <List<TextLineBox>>[];

    for (final box in sorted) {
      if (rows.isNotEmpty && _sameRow(rows.last, box)) {
        rows.last.add(box);
      } else {
        rows.add([box]);
      }
    }

    return rows.length;
  }

  bool _sameRow(List<TextLineBox> row, TextLineBox box) {
    final top = row.map((b) => b.top).reduce((a, b) => a < b ? a : b);
    final bottom = row.map((b) => b.bottom).reduce((a, b) => a > b ? a : b);
    final overlap =
        (bottom < box.bottom ? bottom : box.bottom) -
        (top > box.top ? top : box.top);
    final smaller = box.height < bottom - top ? box.height : bottom - top;

    return smaller > 0 && overlap / smaller > 0.5;
  }

  double _median(List<double> values) {
    final sorted = [...values]..sort();

    return sorted[sorted.length ~/ 2];
  }
}
