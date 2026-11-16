import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/expiry_assessment.dart';
import 'package:mobile_app/domain/services/expiry_date_parser.dart';

// Fake clock: every test passes its own "now"; nothing reads the real time.

ExpiryCandidate expiryOn(int y, int m, [int? d]) => ExpiryCandidate(
  kind: ExpiryKind.expiry,
  confidence: ExpiryConfidence.labeled,
  year: y,
  month: m,
  day: d,
);

final DateTime today = DateTime(2026, 11, 20, 15, 30);

final RegExp forbidden = RegExp(
  'güvenli|geçmemiş|sorun yok|tüketilebilir|güvende|içmeye uygun|yenebilir',
  caseSensitive: false,
);

void main() {
  group('sınıflar ve sınır günleri', () {
    test('dün: pastDue (-1)', () {
      final a = assessExpiry(expiryOn(2026, 11, 19), today);

      expect(a.expiryClass, ExpiryClass.pastDue);
      expect(a.daysLeft, -1);
    });

    test('bugün: geçmiş DEĞİL, within (0 gün)', () {
      final a = assessExpiry(expiryOn(2026, 11, 20), today);

      expect(a.expiryClass, ExpiryClass.within);
      expect(a.daysLeft, 0);
    });

    test('tam 7 gün sonra: within (sınır günü dahil)', () {
      final a = assessExpiry(expiryOn(2026, 11, 27), today);

      expect(a.expiryClass, ExpiryClass.within);
      expect(a.daysLeft, 7);
    });

    test('8 gün sonra: later', () {
      final a = assessExpiry(expiryOn(2026, 11, 28), today);

      expect(a.expiryClass, ExpiryClass.later);
      expect(a.daysLeft, 8);
    });

    test('eşik ayarlanabilir (3 gün): 3 within, 4 later', () {
      expect(
        assessExpiry(expiryOn(2026, 11, 23), today, withinDays: 3).expiryClass,
        ExpiryClass.within,
      );
      expect(
        assessExpiry(expiryOn(2026, 11, 24), today, withinDays: 3).expiryClass,
        ExpiryClass.later,
      );
    });

    test('eşik 0: yalnız bugün within', () {
      expect(
        assessExpiry(expiryOn(2026, 11, 20), today, withinDays: 0).expiryClass,
        ExpiryClass.within,
      );
      expect(
        assessExpiry(expiryOn(2026, 11, 21), today, withinDays: 0).expiryClass,
        ExpiryClass.later,
      );
    });

    test('günün saati sonucu değiştirmez (00:00 ve 23:59)', () {
      for (final now in [
        DateTime(2026, 11, 20, 0, 0),
        DateTime(2026, 11, 20, 23, 59, 59),
      ]) {
        expect(
          assessExpiry(expiryOn(2026, 11, 20), now).expiryClass,
          ExpiryClass.within,
        );
        expect(
          assessExpiry(expiryOn(2026, 11, 19), now).expiryClass,
          ExpiryClass.pastDue,
        );
      }
    });

    test('yıl sınırı: 31 Aralık -> 1 Ocak', () {
      expect(
        assessExpiry(expiryOn(2026, 12, 31), DateTime(2027, 1, 1)).expiryClass,
        ExpiryClass.pastDue,
      );
      expect(
        assessExpiry(expiryOn(2027, 1, 1), DateTime(2026, 12, 31)).daysLeft,
        1,
      );
    });
  });

  group('ay hassasiyeti: ayın son günü', () {
    test('11/2026 ayın 30\'una kadar geçmiş sayılmaz', () {
      expect(
        assessExpiry(expiryOn(2026, 11), DateTime(2026, 11, 30)).expiryClass,
        ExpiryClass.within,
      );
      expect(
        assessExpiry(expiryOn(2026, 11), DateTime(2026, 12, 1)).expiryClass,
        ExpiryClass.pastDue,
      );
    });

    test('bugünden 10 gün sonra biten ay: later', () {
      final a = assessExpiry(expiryOn(2026, 11), today);

      expect(a.daysLeft, 10);
      expect(a.expiryClass, ExpiryClass.later);
    });

    test('Şubat artık yılda 29 gün', () {
      expect(
        assessExpiry(expiryOn(2028, 2), DateTime(2028, 2, 29)).expiryClass,
        ExpiryClass.within,
      );
      expect(
        assessExpiry(expiryOn(2028, 2), DateTime(2028, 3, 1)).expiryClass,
        ExpiryClass.pastDue,
      );
    });
  });

  group('undetermined', () {
    test('etiketsiz, üretim ve boş aday sınıflanmaz', () {
      for (final kind in [ExpiryKind.unknown, ExpiryKind.production]) {
        final c = ExpiryCandidate(
          kind: kind,
          confidence: ExpiryConfidence.unlabeled,
          year: 2020,
          month: 1,
          day: 1,
        );

        expect(assessExpiry(c, today).expiryClass, ExpiryClass.undetermined);
        expect(assessExpiry(c, today).daysLeft, isNull);
      }

      expect(assessExpiry(null, today).expiryClass, ExpiryClass.undetermined);
    });
  });

  group('duyuru metni', () {
    ExpiryParseResult parsed(ExpiryCandidate c) =>
        ExpiryParseResult(ExpiryParseOutcome.expiry, c);

    String? say(ExpiryParseResult r, [DateTime? now]) =>
        expirySpeech(r, assessExpiry(r.candidate, now ?? today));

    test('later: tarih ve temkinli cümle', () {
      expect(
        say(parsed(expiryOn(2027, 5, 12))),
        'Okunan son kullanma tarihi 12 Mayıs 2027. '
        'Okuma hatası olabilir; etiketi kontrol edin.',
      );
    });

    test('ay hassasiyeti: gün söylenmez', () {
      expect(
        say(parsed(expiryOn(2027, 5))),
        'Okunan son kullanma tarihi Mayıs 2027. '
        'Okuma hatası olabilir; etiketi kontrol edin.',
      );
    });

    test('within: yakın uyarısı eklenir, yine temkinli', () {
      expect(
        say(parsed(expiryOn(2026, 11, 22))),
        'Okunan son kullanma tarihi 22 Kasım 2026. Tarih yakın görünüyor. '
        'Okuma hatası olabilir; etiketi kontrol edin.',
      );
    });

    test('pastDue', () {
      expect(
        say(parsed(expiryOn(2026, 1, 1))),
        'Okunan tarih geçmiş görünüyor. Etiketi kontrol edin.',
      );
    });

    test('tür belirsiz (etiketsiz tarih ve üretim)', () {
      const unknown = ExpiryCandidate(
        kind: ExpiryKind.unknown,
        confidence: ExpiryConfidence.unlabeled,
        year: 2027,
        month: 5,
        day: 12,
      );

      for (final outcome in [
        ExpiryParseOutcome.unknown,
        ExpiryParseOutcome.production,
      ]) {
        expect(
          say(ExpiryParseResult(outcome, unknown)),
          'Bir tarih okundu, ama son kullanma tarihi olduğu belli değil. '
          'Etiketi kontrol edin.',
        );
      }
    });

    test('birden çok tarih (ambiguous)', () {
      expect(
        say(const ExpiryParseResult(ExpiryParseOutcome.ambiguous)),
        'Birden fazla tarih okundu; hangisinin son kullanma tarihi olduğu '
        'belli değil. Etiketi kontrol edin.',
      );
    });

    test('hiç aday yok: hiçbir şey eklenmez (null)', () {
      expect(say(ExpiryParseResult.none), isNull);
    });

    test('hiçbir cümlede güvence (güvenli, geçmemiş, sorun yok...) yok', () {
      final all = <String?>[
        for (final c in [
          expiryOn(2027, 5, 12),
          expiryOn(2027, 5),
          expiryOn(2026, 11, 20),
          expiryOn(2026, 11, 27),
          expiryOn(2026, 11, 28),
          expiryOn(2026, 1, 1),
        ])
          say(parsed(c)),
        for (final o in ExpiryParseOutcome.values) say(ExpiryParseResult(o)),
        kExpiryUnknownSpeech,
        kExpiryAmbiguousSpeech,
        kExpiryPastDueSpeech,
      ];

      for (final text in all.whereType<String>()) {
        expect(forbidden.hasMatch(text), isFalse, reason: text);
        expect(text, contains('kontrol edin'), reason: text);
      }
    });
  });

  test('günlük adları', () {
    expect(expiryClassLogName(null), 'none');
    expect(expiryClassLogName(ExpiryClass.pastDue), 'pastDue');
    expect(expiryClassLogName(ExpiryClass.within), 'within');
    expect(expiryClassLogName(ExpiryClass.later), 'later');
    expect(expiryClassLogName(ExpiryClass.undetermined), 'undetermined');
    expect(expiryOutcomeLogName(ExpiryParseOutcome.ambiguous), 'ambiguous');
  });
}
