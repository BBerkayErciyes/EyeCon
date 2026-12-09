import 'allergen_keywords.dart';
import 'allergen_labels.dart';

/// Offline allergen hint over OCR text. Pure; no I/O, nothing is logged.
///
/// It only ever WARNS or asks the user to check the label. It never says a
/// product is safe or free of an allergen (checked by a test over all outputs).

const String kAllergenNoMatchSpeech =
    'Seçtiğiniz alerjenler için içindekiler metninde eşleşme bulunamadı. '
    'Okuma eksik olabilir; etiketi kendiniz kontrol edin.';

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
    return 'Metinde şu alerjenlerle ilgili sözcükler geçiyor: '
        '${hits.map(allergenSpokenLabelTr).join(', ')}. '
        'Okuma hatası olabilir; etiketi kontrol edin.';
  }

  return looksLikeIngredients(text) ? kAllergenNoMatchSpeech : null;
}

// ----- guided ingredients reading (barcode flow) ---------------------------------------------

/// Letters at which a text counts as "enough" even without an ingredients heading.
const int kEnoughTextLetters = 40;

/// Phrases (folded) that turn a sentence into a TRACE statement.
const List<String> _traceMarkers = [
  'iz miktarda',
  'eser miktarda',
  'icerebilir',
  'may contain',
  'traces of',
];

const String kAllergenNoMatchCompleteSpeech =
    'Seçtiğiniz alerjenler okunan metinde bulunamadı. Okuma eksik olabilir, '
    'bu bir garanti değildir; etiketi kontrol edin.';

const String kAllergenIncompleteSpeech =
    'İçindekiler tam okunamadı; alerjenler hakkında bir şey söyleyemiyorum. '
    'Etiketi kontrol edin.';

const String kAllergenNoProfileSpeech =
    'Alerjen seçimi yapılmamış; etiketi kendiniz kontrol edin.';

/// Result of scanning one label text. [contains] are allergens in the main
/// text; [traces] only in a trace sentence (an allergen in both is CONTAINS).
class AllergenTextAnalysis {
  final List<String> contains;
  final List<String> traces;
  final bool headingFound;
  final int letters;

  const AllergenTextAnalysis({
    this.contains = const [],
    this.traces = const [],
    this.headingFound = false,
    this.letters = 0,
  });

  /// Enough to stop looking: a heading was read OR enough letters.
  bool get enoughText => headingFound || letters >= kEnoughTextLetters;

  /// Enough to say "not found in the text": the heading AND a text that is not short.
  bool get readCompletely => headingFound && letters >= kEnoughTextLetters;

  bool get hasHits => contains.isNotEmpty || traces.isNotEmpty;
}

int _letterCount(String text) =>
    RegExp(r'\p{L}', unicode: true).allMatches(text).length;

/// Quick check used while scanning (no allergen work).
bool hasEnoughText(String text) =>
    looksLikeIngredients(text) || _letterCount(text) >= kEnoughTextLetters;

/// Scans [text] for the [profile] allergens (all of them when the profile is
/// empty). Sentences split at `.`, `;` and line breaks: a sentence with a trace
/// phrase yields traces, anything else yields contains.
AllergenTextAnalysis analyzeAllergenText(String text, List<String> profile) {
  final tags = normalizeAllergenTags(profile).isEmpty
      ? kAllergenRoots.keys.toList()
      : profile;
  final contains = <String>{};
  final traces = <String>{};

  for (final sentence in text.split(RegExp(r'[.;\n\r]+'))) {
    if (sentence.trim().isEmpty) continue;

    final folded = foldTurkish(sentence);
    final isTrace = _traceMarkers.any(folded.contains);
    final hits = scanAllergenWords(sentence, tags);

    (isTrace ? traces : contains).addAll(hits);
  }

  traces.removeAll(contains);

  return AllergenTextAnalysis(
    contains: normalizeAllergenTags(contains),
    traces: normalizeAllergenTags(traces),
    headingFound: looksLikeIngredients(text),
    letters: _letterCount(text),
  );
}

/// The result to SPEAK after the ingredients reading (short allergen labels).
/// Never says a product is safe or free of an allergen. With an empty [profile]
/// only the allergens found are listed.
String allergenResultSpeech(AllergenTextAnalysis a, List<String> profile) =>
    _allergenResult(a, profile, allergenSpokenLabelTr);

/// The same result for the SCREEN (long allergen labels).
String allergenResultScreenText(AllergenTextAnalysis a, List<String> profile) =>
    _allergenResult(a, profile, allergenLabelTr);

String _allergenResult(
  AllergenTextAnalysis a,
  List<String> profile,
  String Function(String tag) label,
) {
  final noProfile = normalizeAllergenTags(profile).isEmpty;
  String list(List<String> tags) => tags.map(label).join(', ');

  final parts = <String>[];

  if (a.contains.isNotEmpty) {
    parts.add(
      noProfile
          ? 'Metinde ${list(a.contains)} geçiyor. '
                'Alerjen seçimi yapılmamış; etiketi kontrol edin.'
          : 'Dikkat: metinde ${list(a.contains)} geçiyor. '
                'Okuma hatası olabilir; etiketi kontrol edin.',
    );
  }

  if (a.traces.isNotEmpty) {
    parts.add(
      noProfile && a.contains.isEmpty
          ? 'Metinde ${list(a.traces)} izi içerebilir ifadesi var. '
                'Alerjen seçimi yapılmamış; etiketi kontrol edin.'
          : 'Dikkat: ${list(a.traces)} izi içerebilir.',
    );
  }

  if (parts.isNotEmpty) return parts.join(' ');

  if (!a.readCompletely) return kAllergenIncompleteSpeech;

  return noProfile ? kAllergenNoProfileSpeech : kAllergenNoMatchCompleteSpeech;
}
