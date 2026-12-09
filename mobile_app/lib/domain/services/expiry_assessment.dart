import 'expiry_date_parser.dart';
import '../localization/app_language.dart';

/// Where a date stands against today. `undetermined` when the date is not
/// known to be an expiry date (unlabeled, production, ambiguous).
enum ExpiryClass { pastDue, within, later, undetermined }

/// Default "close" threshold in days.
const int kExpiryWithinDays = 7;

class ExpiryAssessment {
  final ExpiryClass expiryClass;

  /// Whole days from today to the last day of the date (0 = today); null when
  /// [expiryClass] is `undetermined`.
  final int? daysLeft;

  const ExpiryAssessment(this.expiryClass, [this.daysLeft]);

  static const ExpiryAssessment undetermined = ExpiryAssessment(
    ExpiryClass.undetermined,
  );
}

/// Classifies a parsed date against [now] (injected: tests use a fake clock).
///
/// - Only a labeled expiry date is classified; anything else is `undetermined`.
/// - A month-only date counts as the LAST day of that month.
/// - The last day itself is not past: `pastDue` means strictly before today;
///   `within` includes 0..[withinDays] days left (the boundary day is inside);
///   `later` is more than [withinDays] days.
ExpiryAssessment assessExpiry(
  ExpiryCandidate? candidate,
  DateTime now, {
  int withinDays = kExpiryWithinDays,
}) {
  if (candidate == null || candidate.kind != ExpiryKind.expiry) {
    return ExpiryAssessment.undetermined;
  }

  final today = DateTime(now.year, now.month, now.day);
  final last = candidate.lastDay;
  // Calendar-day difference (not a Duration of 24 h chunks: DST safe).
  final days = DateTime.utc(
    last.year,
    last.month,
    last.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;

  if (days < 0) return ExpiryAssessment(ExpiryClass.pastDue, days);
  if (days <= withinDays) return ExpiryAssessment(ExpiryClass.within, days);

  return ExpiryAssessment(ExpiryClass.later, days);
}

/// Value of the `sınıf=` field of the `[EXPIRY]` log line.
String expiryClassLogName(ExpiryClass? value) => switch (value) {
  null => 'none',
  ExpiryClass.pastDue => 'pastDue',
  ExpiryClass.within => 'within',
  ExpiryClass.later => 'later',
  ExpiryClass.undetermined => 'undetermined',
};

/// Value of the `sonuç=` field of the `[EXPIRY]` log line.
String expiryOutcomeLogName(ExpiryParseOutcome outcome) => outcome.name;

List<String> get _monthsTr => [
  tr('Ocak', 'January'),
  tr('Şubat', 'February'),
  tr('Mart', 'March'),
  tr('Nisan', 'April'),
  tr('Mayıs', 'May'),
  tr('Haziran', 'June'),
  tr('Temmuz', 'July'),
  tr('Ağustos', 'August'),
  tr('Eylül', 'September'),
  tr('Ekim', 'October'),
  tr('Kasım', 'November'),
  tr('Aralık', 'December'),
];

String get kExpiryUnknownSpeech => tr(
  'Bir tarih okundu, ama son kullanma tarihi olduğu belli değil. '
      'Etiketi kontrol edin.',
  'A date was read, but it is not clear that it is the expiry date. Check the label.',
);

String get kExpiryAmbiguousSpeech => tr(
  'Birden fazla tarih okundu; hangisinin son kullanma tarihi olduğu belli '
      'değil. Etiketi kontrol edin.',
  'More than one date was read; it is not clear which is the expiry date. Check the label.',
);

String get kExpiryPastDueSpeech => tr(
  'Okunan tarih geçmiş görünüyor. Etiketi kontrol edin.',
  'The date that was read seems to have passed. Check the label.',
);

/// The short Turkish sentence to add after the reading, or null when no date
/// was read (nothing is added then).
///
/// Always cautious: it reports what was READ and asks for the label to be
/// checked. It never says the product is fine; the app does not know that.
String? expirySpeech(ExpiryParseResult parsed, ExpiryAssessment assessment) {
  switch (parsed.outcome) {
    case ExpiryParseOutcome.none:
      return null;
    case ExpiryParseOutcome.ambiguous:
      return kExpiryAmbiguousSpeech;
    case ExpiryParseOutcome.unknown:
    case ExpiryParseOutcome.production:
      return kExpiryUnknownSpeech;
    case ExpiryParseOutcome.expiry:
      final date = parsed.candidate;

      if (date == null || assessment.expiryClass == ExpiryClass.undetermined) {
        return kExpiryUnknownSpeech;
      }

      if (assessment.expiryClass == ExpiryClass.pastDue) {
        return kExpiryPastDueSpeech;
      }

      final shown = date.day == null
          ? '${_monthsTr[date.month - 1]} ${date.year}'
          : '${date.day} ${_monthsTr[date.month - 1]} ${date.year}';
      final close = assessment.expiryClass == ExpiryClass.within
          ? tr(' Tarih yakın görünüyor.', ' The date seems close.')
          : '';

      return tr(
        'Okunan son kullanma tarihi $shown.$close '
            'Okuma hatası olabilir; etiketi kontrol edin.',
        'Expiry date read: $shown.$close It may be a reading error; check the label.',
      );
  }
}
