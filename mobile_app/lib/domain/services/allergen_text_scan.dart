import '../localization/app_language.dart';
import 'allergen_keywords.dart';
import 'allergen_labels.dart';

/// Offline allergen hint over OCR text. Pure; no I/O, nothing is logged.
///
/// It only ever WARNS or asks the user to check the label. It never says a
/// product is safe or free of an allergen (checked by a test over all outputs).

String get kAllergenNoMatchSpeech => tr(
  'Seçtiğiniz alerjenler için içindekiler metninde eşleşme bulunamadı. '
      'Okuma eksik olabilir; etiketi kendiniz kontrol edin.',
  'No match for your selected allergens was found in the ingredients text. '
      'The reading may be incomplete; check the label yourself.',
);

/// Turkish-aware fold: İ/I/ı/i first (Dart's own `toLowerCase` turns `İ` into
/// two code points), then the diacritics OCR tends to lose are dropped:
/// ş→s ı→i ğ→g ü→u ö→o ç→c (and â î û). Result is plain a-z/0-9 + others.
String foldTurkish(String input) {
  final lower = input.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase();
  const map = {
    'ı': 'i',
    'ş': 's',
    'ğ': 'g',
    'ü': 'u',
    'ö': 'o',
    'ç': 'c',
    'â': 'a',
    'î': 'i',
    'û': 'u',
  };
  final out = StringBuffer();

  for (final rune in lower.runes) {
    final ch = String.fromCharCode(rune);

    out.write(map[ch] ?? ch);
  }

  return out.toString();
}

/// Space-padded words of [input]: folded, E-numbers joined (`E 220` -> `e220`),
/// everything but a-z/0-9 turned into one space.
String _words(String input) {
  var s = foldTurkish(input);

  s = s.replaceAllMapped(
    RegExp(r'(?<![a-z0-9])e[\s-]?(22[0-8])(?![0-9])'),
    (m) => ' e${m[1]} ',
  );
  s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  return ' $s ';
}

/// The allergen tags (of [profile], in its order) that have a keyword in
/// [text]. Unknown tags in the profile are ignored.
List<String> scanAllergenWords(String text, List<String> profile) {
  final padded = _words(text);
  // `yer fıstığı` / `antep fıstığı` are specific; what is left of `fıstık` is
  // ambiguous.
  final bare = padded.replaceAll(RegExp(r' (yer|antep) fisti[kg]\w*'), ' ');
  final hits = <String>[];

  for (final tag in normalizeAllergenTags(profile)) {
    final roots = kAllergenRoots[tag] ?? const [];
    final words = kAllergenWords[tag] ?? const [];
    final ambiguous = kAllergenAmbiguousRoots[tag] ?? const [];

    final found =
        roots.any((r) => padded.contains(' ${_fold(r)}')) ||
        words.any((w) => padded.contains(' ${_fold(w)} ')) ||
        ambiguous.any((r) => bare.contains(' ${_fold(r)}'));

    if (found) hits.add(tag);
  }

  return hits;
}

String _fold(String s) => foldTurkish(s);

/// True when the text looks like an ingredient list.
bool looksLikeIngredients(String text) {
  final folded = foldTurkish(text);

  return folded.contains('icindeki') || folded.contains('ingredient');
}

/// The one sentence to speak after a text reading, or null (say nothing).
/// - nothing chosen: null;
/// - a match: the words are listed;
/// - no match and the text looks like ingredients: "no match found, check";
/// - no match and no ingredients: null.
String? allergenTextNote(String text, List<String> profile) {
  if (normalizeAllergenTags(profile).isEmpty) return null;

  final hits = scanAllergenWords(text, profile);

  if (hits.isNotEmpty) {
    final names = hits.map(allergenLabelTr).join(', ');

    return tr(
      'Metinde şu alerjenlerle ilgili sözcükler geçiyor: $names. '
          'Okuma hatası olabilir; etiketi kontrol edin.',
      'The text contains words related to these allergens: $names. '
          'It may be a reading error; check the label.',
    );
  }

  return looksLikeIngredients(text) ? kAllergenNoMatchSpeech : null;
}
