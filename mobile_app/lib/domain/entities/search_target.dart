/// "Eşya bul" modunda aranabilen bir nesne. `className`, YOLO (COCO) sınıf adıdır.
class SearchTarget {
  final String className;

  /// Kullanıcıya gösterilen ve okunan Türkçe ad.
  final String label;

  const SearchTarget(this.className, this.label);
}

const List<SearchTarget> commonSearchTargets = [
  SearchTarget('person', 'insan'),
  SearchTarget('chair', 'sandalye'),
  SearchTarget('bottle', 'şişe'),
  SearchTarget('cup', 'bardak'),
  SearchTarget('cell phone', 'telefon'),
  SearchTarget('book', 'kitap'),
  SearchTarget('laptop', 'bilgisayar'),
  SearchTarget('backpack', 'sırt çantası'),
  SearchTarget('tv', 'televizyon'),
  SearchTarget('couch', 'koltuk'),
];
