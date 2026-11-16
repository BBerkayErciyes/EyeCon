/// What a date on a package is, going by the keyword in front of it.
enum ExpiryKind { expiry, production, unknown }

/// Whether a keyword stood in front of the date.
enum ExpiryConfidence { labeled, unlabeled }

enum DatePrecision { day, month }

/// Result class of one parse; also the `sonuç=` value of the `[EXPIRY]` log.
enum ExpiryParseOutcome { expiry, production, unknown, ambiguous, none }

/// A parsed date. The raw OCR text it came from is NOT kept: only these fields.
class ExpiryCandidate {
  final ExpiryKind kind;
  final ExpiryConfidence confidence;
  final int year;
  final int month;

  /// Null when only month and year were printed ([precision] is `month`).
  final int? day;

  const ExpiryCandidate({
    required this.kind,
    required this.confidence,
    required this.year,
    required this.month,
    this.day,
  });

  DatePrecision get precision =>
      day == null ? DatePrecision.month : DatePrecision.day;

  /// The last day this date can mean: the printed day, or the last day of the
  /// month when only month and year are known. Date only (no time of day).
  DateTime get lastDay =>
      DateTime(year, month, day ?? _daysInMonth(year, month));

  @override
  bool operator ==(Object other) =>
      other is ExpiryCandidate &&
      other.kind == kind &&
      other.year == year &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(kind, year, month, day);
}

class ExpiryParseResult {
  final ExpiryParseOutcome outcome;

  /// The chosen date; null for `none` and `ambiguous`.
  final ExpiryCandidate? candidate;

  const ExpiryParseResult(this.outcome, [this.candidate]);

  static const ExpiryParseResult none = ExpiryParseResult(
    ExpiryParseOutcome.none,
  );
}

int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

/// Upper-cases and folds Turkish letters to ASCII (İ ı i I -> I, Ş -> S, Ğ -> G,
/// Ü -> U, Ö -> O, Ç -> C) and drops combining marks (a decomposed İ).
String foldTurkishUpper(String text) {
  final out = StringBuffer();

  for (final rune in text.runes) {
    if (rune >= 0x0300 && rune <= 0x036F) continue;

    final c = String.fromCharCode(rune);

    switch (c) {
      case 'İ' || 'ı' || 'i':
        out.write('I');
      case 'Ş' || 'ş':
        out.write('S');
      case 'Ğ' || 'ğ':
        out.write('G');
      case 'Ü' || 'ü':
        out.write('U');
      case 'Ö' || 'ö':
        out.write('O');
      case 'Ç' || 'ç':
        out.write('C');
      default:
        out.write(c.toUpperCase());
    }
  }

  return out.toString();
}

// Digit-like characters an OCR engine confuses with digits (after folding):
// O -> 0, I -> 1, L -> 1, S -> 5. Used ONLY inside a date-shaped match, and
// every number group must still contain at least one real digit.
const String _d = '[0-9OILS]';
const String _year = '(?:$_d{4}|$_d{2})';

// 0-2 blanks around a separator ("12 . 05 . 2027", "12/ 05 /2027"). Blanks and
// tabs only (a no-break space too): a date never spans a line.
const String _sp = r'[ \t\u00A0]{0,2}';

const Map<String, int> _months = {
  'OCA': 1,
  'SUB': 2,
  'MAR': 3,
  'NIS': 4,
  'MAY': 5,
  'HAZ': 6,
  'TEM': 7,
  'AGU': 8,
  'EYL': 9,
  'EKI': 10,
  'KAS': 11,
  'ARA': 12,
  'JAN': 1,
  'FEB': 2,
  'APR': 4,
  'JUN': 6,
  'JUL': 7,
  'AUG': 8,
  'SEP': 9,
  'OCT': 10,
  'NOV': 11,
  'DEC': 12,
};

const String _monthName =
    '(?:OCAK|OCA|SUBAT|SUB|MARCH|MART|MAR|NISAN|NIS|MAYIS|MAY|HAZIRAN|HAZ|'
    'TEMMUZ|TEM|AGUSTOS|AGU|EYLUL|EYL|EKIM|EKI|KASIM|KAS|ARALIK|ARA|'
    'JANUARY|JAN|FEBRUARY|FEB|APRIL|APR|JUNE|JUN|JULY|JUL|AUGUST|AUG|'
    'SEPTEMBER|SEPT|SEP|OCTOBER|OCT|NOVEMBER|NOV|DECEMBER|DEC)';

/// Date shapes in priority order; a text range is claimed by the first shape
/// that accepts it.
final List<_Shape> _shapes = [
  // 2027-05-12
  _Shape(
    RegExp('(?<![0-9])($_d{4})$_sp-$_sp($_d{2})$_sp-$_sp($_d{2})(?![0-9])'),
    (m) => _Raw(year: m[1]!, month: m[2]!, day: m[3]!, unlabeledOk: true),
  ),
  // 12.05.2027, 12/05/2027, 12-05-2027, 12.05.27 (same separator twice)
  _Shape(
    RegExp(
      '(?<![0-9])($_d{1,2})$_sp([./-])$_sp($_d{1,2})$_sp\\2$_sp($_year)(?![0-9])',
    ),
    (m) => _Raw(
      year: m[4]!,
      month: m[3]!,
      day: m[1]!,
      unlabeledOk: m[4]!.length == 4,
    ),
  ),
  // 12 MAY 2027, 12MAY27
  _Shape(
    RegExp(
      '(?<![0-9])($_d{1,2})\\s*($_monthName)(?![A-Z])\\s*[.,-]?\\s*($_year)(?![0-9])',
    ),
    (m) => _Raw(year: m[3]!, monthName: m[2]!, day: m[1]!, unlabeledOk: true),
  ),
  // MAY 2027
  _Shape(
    RegExp('(?<![A-Z])($_monthName)(?![A-Z])\\s*[.,/-]?\\s*($_year)(?![0-9])'),
    (m) => _Raw(year: m[2]!, monthName: m[1]!, unlabeledOk: true),
  ),
  // 05.2027, 05/2027, 05-2027 (month and a FOUR digit year)
  _Shape(
    RegExp('(?<![0-9./-])($_d{2})$_sp[./-]$_sp($_d{4})(?![0-9./-])'),
    (m) => _Raw(year: m[2]!, month: m[1]!),
  ),
  // 05/27 (slash only, two digit month: "3.50" or "1/2" are not dates)
  _Shape(
    RegExp('(?<![0-9./-])($_d{2})$_sp/$_sp($_d{2})(?![0-9./-])'),
    (m) => _Raw(year: m[2]!, month: m[1]!),
  ),
];

final RegExp _expiryKeyword = RegExp(
  '(?<![A-Z])(?:SON\\s*KULLANMA\\s*TARIHI|TAVSIYE\\s*EDILEN\\s*TUKETIM\\s*TARIHI|'
  'TUKETIM\\s*TARIHI|SKT|S K T|S\\.\\s?K\\.\\s?T\\.?|TETT|EXP\\.?|E X P|'
  'BEST\\s*BEFORE|BBE|'
  'USE\\s*BY)(?![A-Z])',
);

final RegExp _productionKeyword = RegExp(
  '(?<![A-Z])(?:URETIM(?:\\s*TARIHI)?|UT|PRD|MFG|PROD)\\.?(?![A-Z])',
);

/// Between a keyword and its date only separators (and "DATE" / "TARİH(İ)")
/// may stand, and at most this many characters.
final RegExp _gapOnlySeparators = RegExp(
  r'^[\s:.\-/]*(?:DATE|TARIHI|TARIH)?[\s:.\-/]*$',
);
const int _maxKeywordGap = 20;

/// A keyword AFTER its date ("12.05.2027 EXP"): shorter reach, blanks and
/// separators only, no line break.
final RegExp _backGapOnlySeparators = RegExp(r'^[ \t\u00A0:.\-/]*$');
const int _maxBackGap = 12;

class _Raw {
  final String year;
  final String? month;
  final String? monthName;
  final String? day;

  /// True when this shape is firm enough to be reported WITHOUT a keyword:
  /// day + month + FOUR digit year, or month name + year. Short shapes
  /// ("05/27", "05.2027", "12.05.27") need a keyword in front of or behind them.
  final bool unlabeledOk;

  const _Raw({
    required this.year,
    this.month,
    this.monthName,
    this.day,
    this.unlabeledOk = false,
  });
}

class _Shape {
  final RegExp pattern;
  final _Raw Function(RegExpMatch match) read;

  _Shape(this.pattern, this.read);
}

class _Found {
  final int start;
  final int end;
  final int year;
  final int month;
  final int? day;
  final bool unlabeledOk;

  _Found(
    this.start,
    this.end,
    this.year,
    this.month,
    this.day,
    this.unlabeledOk,
  );
}

class _Keyword {
  final ExpiryKind kind;
  final int start;
  final int end;

  _Keyword(this.kind, this.start, this.end);
}

/// Pulls date candidates out of OCR text (pure Dart, no I/O).
///
/// - Turkey order: day.month.year. Two digit years are 20xx; years outside
///   2000..2100 and impossible dates (31.02) are rejected.
/// - A keyword in front of a date decides its kind: son kullanma tarihi, SKT,
///   S.K.T., TETT, tavsiye edilen tüketim tarihi, EXP, BEST BEFORE, BBE, USE BY
///   mean expiry; üretim, ÜT, PRD, MFG, PROD mean production (never expiry).
/// - Digit look-alikes (O, I, L, S) are repaired only inside a date-shaped
///   match whose number groups each hold a real digit; nothing else is
///   auto-corrected.
/// - A labeled expiry date wins. Without one, a single unlabeled date is
///   `unknown`; two or more different unlabeled dates are `ambiguous` and
///   nothing is picked.
/// - Without a keyword only a firm shape is a candidate: day.month.YYYY (also
///   ISO) or a month name with a year. "10/12", "05/27", "05.2027", "12.05.27"
///   need a keyword; with one they are read as before.
/// - The raw matched text is never returned or kept.
class ExpiryDateParser {
  const ExpiryDateParser();

  ExpiryParseResult parse(String text) {
    final folded = foldTurkishUpper(text);
    final dates = _findDates(folded);

    if (dates.isEmpty) return ExpiryParseResult.none;

    final keywords = _findKeywords(folded);

    // A keyword in front of a date belongs to THAT date. A keyword that is the
    // front keyword of a later date is never also read as the "after" label of
    // an earlier one ("SKT 01.01.2027 ÜRETİM 01.01.2026": ÜRETİM is not the
    // label of the first date).
    final fronts = [for (final d in dates) _frontKeyword(d, folded, keywords)];
    final claimed = <_Keyword>{for (final k in fronts) ?k};
    final candidates = <ExpiryCandidate>[
      for (var i = 0; i < dates.length; i++)
        ?_label(
          dates[i],
          fronts[i],
          _backKeyword(dates[i], folded, keywords, claimed),
        ),
    ];

    // Short shapes without a keyword were dropped by [_label].
    if (candidates.isEmpty) return ExpiryParseResult.none;

    final labeledExpiry = _distinct(
      candidates.where((c) => c.kind == ExpiryKind.expiry),
    );

    if (labeledExpiry.length == 1) {
      return ExpiryParseResult(ExpiryParseOutcome.expiry, labeledExpiry.single);
    }

    if (labeledExpiry.length > 1) {
      return const ExpiryParseResult(ExpiryParseOutcome.ambiguous);
    }

    final unlabeled = _distinct(
      candidates.where((c) => c.kind == ExpiryKind.unknown),
    );

    if (unlabeled.length == 1) {
      return ExpiryParseResult(ExpiryParseOutcome.unknown, unlabeled.single);
    }

    if (unlabeled.length > 1) {
      return const ExpiryParseResult(ExpiryParseOutcome.ambiguous);
    }

    // Only production dates were found: never an expiry date.
    return ExpiryParseResult(ExpiryParseOutcome.production, candidates.first);
  }

  static List<ExpiryCandidate> _distinct(Iterable<ExpiryCandidate> items) {
    final out = <ExpiryCandidate>[];

    for (final item in items) {
      if (!out.contains(item)) out.add(item);
    }

    return out;
  }

  /// The nearest keyword BEFORE the date: at most [_maxKeywordGap] characters
  /// away, only separators between (and "DATE"/"TARİH"), at most one line break.
  _Keyword? _frontKeyword(_Found date, String text, List<_Keyword> keywords) {
    _Keyword? nearest;

    for (final k in keywords) {
      if (k.end <= date.start && (nearest == null || k.end > nearest.end)) {
        nearest = k;
      }
    }

    if (nearest == null) return null;

    final gap = text.substring(nearest.end, date.start);
    final lineBreaks = RegExp(r'\r\n|\n|\r').allMatches(gap).length;

    if (gap.length > _maxKeywordGap ||
        lineBreaks > 1 ||
        !_gapOnlySeparators.hasMatch(gap)) {
      return null;
    }

    return nearest;
  }

  /// The nearest keyword AFTER the date ("12.05.2027 EXP"): at most
  /// [_maxBackGap] characters away, only blanks and separators between, no
  /// line break, and not already the front keyword of another date.
  _Keyword? _backKeyword(
    _Found date,
    String text,
    List<_Keyword> keywords,
    Set<_Keyword> claimed,
  ) {
    _Keyword? nearest;

    for (final k in keywords) {
      if (k.start >= date.end &&
          !claimed.contains(k) &&
          (nearest == null || k.start < nearest.start)) {
        nearest = k;
      }
    }

    if (nearest == null) return null;

    final gap = text.substring(date.end, nearest.start);

    if (gap.length > _maxBackGap || !_backGapOnlySeparators.hasMatch(gap)) {
      return null;
    }

    return nearest;
  }

  /// Front and back keyword together decide the kind. When they disagree
  /// (production on one side, expiry on the other) production wins: a
  /// production date is never read as an expiry date, and the date does not
  /// become ambiguous.
  ExpiryCandidate? _label(_Found date, _Keyword? front, _Keyword? back) {
    final kinds = <ExpiryKind>{
      if (front != null) front.kind,
      if (back != null) back.kind,
    };
    final ExpiryKind kind;

    if (kinds.isEmpty) {
      // No keyword: only a firm shape counts as a date at all.
      if (!date.unlabeledOk) return null;

      kind = ExpiryKind.unknown;
    } else if (kinds.contains(ExpiryKind.production)) {
      kind = ExpiryKind.production;
    } else {
      kind = ExpiryKind.expiry;
    }

    return ExpiryCandidate(
      kind: kind,
      confidence: kind == ExpiryKind.unknown
          ? ExpiryConfidence.unlabeled
          : ExpiryConfidence.labeled,
      year: date.year,
      month: date.month,
      day: date.day,
    );
  }

  List<_Keyword> _findKeywords(String text) => [
    for (final m in _expiryKeyword.allMatches(text))
      _Keyword(ExpiryKind.expiry, m.start, m.end),
    for (final m in _productionKeyword.allMatches(text))
      _Keyword(ExpiryKind.production, m.start, m.end),
  ];

  List<_Found> _findDates(String text) {
    final found = <_Found>[];

    for (final shape in _shapes) {
      for (final match in shape.pattern.allMatches(text)) {
        if (found.any((f) => match.start < f.end && f.start < match.end)) {
          continue;
        }

        final date = _validate(shape.read(match), match.start, match.end);

        if (date != null) found.add(date);
      }
    }

    found.sort((a, b) => a.start.compareTo(b.start));

    return found;
  }

  _Found? _validate(_Raw raw, int start, int end) {
    final year = _number(raw.year);
    int? month;
    int? day;

    if (raw.monthName != null) {
      month = _months[raw.monthName!.substring(0, 3)];
    } else if (raw.month != null) {
      month = _number(raw.month!);
    }

    if (raw.day != null) {
      day = _number(raw.day!);

      if (day == null) return null;
    }

    if (year == null || month == null) return null;

    final fullYear = raw.year.length <= 2 ? 2000 + year : year;

    if (fullYear < 2000 || fullYear > 2100) return null;
    if (month < 1 || month > 12) return null;

    if (day != null && (day < 1 || day > _daysInMonth(fullYear, month))) {
      return null;
    }

    return _Found(start, end, fullYear, month, day, raw.unlabeledOk);
  }

  /// Digit look-alikes to digits, but only when the group has a real digit.
  static int? _number(String group) {
    if (!RegExp('[0-9]').hasMatch(group)) return null;

    final repaired = group
        .replaceAll('O', '0')
        .replaceAll('I', '1')
        .replaceAll('L', '1')
        .replaceAll('S', '5');

    return int.tryParse(repaired);
  }
}
