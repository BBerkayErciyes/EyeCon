import '../localization/app_language.dart';

/// "Eşya bul" modunda aranabilen bir nesne. `className`, YOLO (COCO) sınıf adıdır.
class SearchTarget {
  final String className;

  final String turkishLabel;
  final String englishLabel;

  const SearchTarget(this.className, this.turkishLabel, [String? englishLabel])
    : englishLabel = englishLabel ?? className;

  /// Kullanıcıya gösterilen ve okunan ad.
  String get label => tr(turkishLabel, englishLabel);
}

const List<SearchTarget> commonSearchTargets = [
  SearchTarget('person', 'insan', 'person'),
  SearchTarget('chair', 'sandalye', 'chair'),
  SearchTarget('bottle', 'şişe', 'bottle'),
  SearchTarget('cup', 'bardak', 'cup'),
  SearchTarget('cell phone', 'telefon', 'phone'),
  SearchTarget('book', 'kitap', 'book'),
  SearchTarget('laptop', 'bilgisayar', 'laptop'),
  SearchTarget('backpack', 'sırt çantası', 'backpack'),
  SearchTarget('tv', 'televizyon', 'television'),
  SearchTarget('couch', 'koltuk', 'couch'),
];
