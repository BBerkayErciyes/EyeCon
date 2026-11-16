import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/expiry_date_parser.dart';

// All fixture texts are invented and generic (no product, brand or person).

const _parser = ExpiryDateParser();

ExpiryParseResult parse(String text) => _parser.parse(text);

/// `2027-05-12` or `2027-05` (month precision), or `-` when nothing was chosen.
String shown(ExpiryParseResult result) {
  final c = result.candidate;

  if (c == null) return '-';

  final month = c.month.toString().padLeft(2, '0');

  return c.day == null
      ? '${c.year}-$month'
      : '${c.year}-$month-${c.day.toString().padLeft(2, '0')}';
}

void main() {
  group('biçimler (SKT etiketiyle)', () {
    for (final (text, expected) in [
      ('SKT 12.05.2027', '2027-05-12'),
      ('SKT 12/05/2027', '2027-05-12'),
      ('SKT 12-05-2027', '2027-05-12'),
      ('SKT 12.05.27', '2027-05-12'),
      ('SKT 05.2027', '2027-05'),
      ('SKT 05/27', '2027-05'),
      ('SKT 05/2027', '2027-05'),
      ('SKT 12 MAY 2027', '2027-05-12'),
      ('SKT 12 MAY 27', '2027-05-12'),
      ('SKT MAY 2027', '2027-05'),
      ('SKT 2027-05-12', '2027-05-12'),
      ('SKT 12MAY2027', '2027-05-12'),
    ]) {
      test('"$text" -> $expected', () {
        final r = parse(text);

        expect(r.outcome, ExpiryParseOutcome.expiry);
        expect(shown(r), expected);
        expect(r.candidate!.kind, ExpiryKind.expiry);
        expect(r.candidate!.confidence, ExpiryConfidence.labeled);
      });
    }

    test('gün hassasiyeti ve ay hassasiyeti', () {
      expect(parse('SKT 12.05.2027').candidate!.precision, DatePrecision.day);
      expect(parse('SKT 05/27').candidate!.precision, DatePrecision.month);
    });

    test('ay hassasiyeti: ayın SON günü (artık yıl dahil)', () {
      expect(parse('SKT 05/27').candidate!.lastDay, DateTime(2027, 5, 31));
      expect(parse('SKT 02.2028').candidate!.lastDay, DateTime(2028, 2, 29));
      expect(parse('SKT 02.2027').candidate!.lastDay, DateTime(2027, 2, 28));
      expect(parse('SKT 12.05.2027').candidate!.lastDay, DateTime(2027, 5, 12));
    });
  });

  group('anahtar kelimeler (expiry)', () {
    for (final text in [
      'Son Kullanma Tarihi: 12.05.2027',
      'SON KULLANMA TARİHİ 12.05.2027',
      'son kullanma tarihi 12.05.2027',
      'son kullanma tarıhı 12.05.2027',
      'SKT 12.05.2027',
      'skt: 12.05.2027',
      'S.K.T. 12.05.2027',
      'S.K.T 12.05.2027',
      'TETT 12.05.2027',
      'Tavsiye Edilen Tüketim Tarihi 12.05.2027',
      'TAVSİYE EDİLEN TÜKETİM TARİHİ: 12.05.2027',
      'Tüketim Tarihi: 12.05.2027',
      'EXP 12.05.2027',
      'EXP. 12.05.2027',
      'exp: 12.05.2027',
      'BEST BEFORE 12.05.2027',
      'Best Before: 12.05.2027',
      'BBE 12.05.2027',
      'USE BY 12.05.2027',
      'SKT\n12.05.2027',
      'EXP12.05.2027',
    ]) {
      test('"${text.replaceAll('\n', r'\n')}"', () {
        final r = parse(text);

        expect(r.outcome, ExpiryParseOutcome.expiry);
        expect(shown(r), '2027-05-12');
      });
    }

    test('anahtar kelime ile tarih arası çok uzaksa etiketli sayılmaz', () {
      final r = parse('SKT bu satırda başka bir uzun açıklama var 12.05.2027');

      expect(r.outcome, ExpiryParseOutcome.unknown);
    });

    test('sözcük içindeki "ut" / "exp" anahtar kelime değildir', () {
      expect(parse('KUTU 12.05.2027').outcome, ExpiryParseOutcome.unknown);
      expect(parse('EXPORT 12.05.2027').outcome, ExpiryParseOutcome.unknown);
    });
  });

  group('ay adları', () {
    for (final (name, month) in [
      ('OCA', 1),
      ('OCAK', 1),
      ('ŞUB', 2),
      ('SUB', 2),
      ('ŞUBAT', 2),
      ('MAR', 3),
      ('MART', 3),
      ('NİS', 4),
      ('NIS', 4),
      ('NİSAN', 4),
      ('MAY', 5),
      ('MAYIS', 5),
      ('HAZ', 6),
      ('HAZİRAN', 6),
      ('TEM', 7),
      ('TEMMUZ', 7),
      ('AĞU', 8),
      ('AGU', 8),
      ('AĞUSTOS', 8),
      ('EYL', 9),
      ('EYLÜL', 9),
      ('EKİ', 10),
      ('EKI', 10),
      ('EKİM', 10),
      ('KAS', 11),
      ('KASIM', 11),
      ('ARA', 12),
      ('ARALIK', 12),
      ('JAN', 1),
      ('FEB', 2),
      ('APR', 4),
      ('JUN', 6),
      ('JUL', 7),
      ('AUG', 8),
      ('SEP', 9),
      ('SEPT', 9),
      ('OCT', 10),
      ('NOV', 11),
      ('DEC', 12),
      ('Mayıs', 5),
      ('mayıs', 5),
      ('ağustos', 8),
    ]) {
      test('$name -> $month (gün ve ay-yıl)', () {
        expect(parse('SKT 12 $name 2027').candidate!.month, month);
        expect(parse('SKT $name 2027').candidate!.month, month);
        expect(parse('SKT $name 2027').candidate!.day, isNull);
      });
    }

    test('ay adına benzeyen sözcükler tarih değildir', () {
      expect(parse('MAYONEZ 2027').outcome, ExpiryParseOutcome.none);
      expect(parse('MARKA 2027').outcome, ExpiryParseOutcome.none);
      expect(parse('ARAMA 2027').outcome, ExpiryParseOutcome.none);
    });
  });

  group('Türkçe İ / ı katlama', () {
    test('büyük İ, küçük ı ve noktasız I aynı kelimedir', () {
      for (final text in [
        'SON KULLANMA TARİHİ 12 EKİ 2027',
        'son kullanma tarihi 12 eki 2027',
        'SON KULLANMA TARIHI 12 EKI 2027',
        'son kullanma tarıhı 12 ekı 2027',
      ]) {
        expect(shown(parse(text)), '2027-10-12', reason: text);
      }
    });

    test('birleşik (ayrık nokta) İ de katlanır', () {
      expect(shown(parse('SKT 12 EKİ 2027')), '2027-10-12');
    });

    test('foldTurkishUpper', () {
      expect(foldTurkishUpper('İiıI ŞşĞğ ÜüÖöÇç'), 'IIII SSGG UUOOCC');
    });
  });

  group('üretim tarihi expiry sayılmaz', () {
    for (final text in [
      'ÜRETİM TARİHİ 01.01.2026',
      'Üretim: 01.01.2026',
      'URETIM 01.01.2026',
      'ÜT 01.01.2026',
      'PRD 01.01.2026',
      'MFG 01.01.2026',
      'PROD 01.01.2026',
      'MFG. 01.01.2026',
    ]) {
      test('"$text" -> production', () {
        final r = parse(text);

        expect(r.outcome, ExpiryParseOutcome.production);
        expect(r.candidate!.kind, ExpiryKind.production);
        expect(r.candidate!.kind, isNot(ExpiryKind.expiry));
      });
    }

    test('üretim + SKT birlikte: SKT seçilir (iki sırada da)', () {
      expect(
        shown(parse('ÜRETİM TARİHİ 01.01.2026\nSKT 01.01.2027')),
        '2027-01-01',
      );
      expect(shown(parse('SKT 01.01.2027 ÜRETİM 01.01.2026')), '2027-01-01');
      expect(shown(parse('MFG 01.01.2026 EXP 01.01.2027')), '2027-01-01');
    });
  });

  group('birden çok aday', () {
    test('etiketli expiry, etiketsiz tarihe göre önceliklidir', () {
      final r = parse('12.03.2026\nSKT 01.06.2028');

      expect(r.outcome, ExpiryParseOutcome.expiry);
      expect(shown(r), '2028-06-01');
    });

    test('etiketsiz tek tarih -> unknown / unlabeled', () {
      final r = parse('Deneme ürünü 12.05.2027 net 500 g');

      expect(r.outcome, ExpiryParseOutcome.unknown);
      expect(r.candidate!.kind, ExpiryKind.unknown);
      expect(r.candidate!.confidence, ExpiryConfidence.unlabeled);
      expect(shown(r), '2027-05-12');
    });

    test('etiketsiz iki farklı tarih ve etiketli expiry yok -> ambiguous', () {
      final r = parse('01.01.2026 ve 12.05.2027');

      expect(r.outcome, ExpiryParseOutcome.ambiguous);
      expect(r.candidate, isNull);
    });

    test('aynı etiketsiz tarih iki kez basılıysa belirsiz değildir', () {
      expect(
        parse('12.05.2027 12.05.2027').outcome,
        ExpiryParseOutcome.unknown,
      );
    });

    test('iki farklı etiketli expiry -> ambiguous', () {
      final r = parse('SKT 12.05.2027 EXP 12.06.2027');

      expect(r.outcome, ExpiryParseOutcome.ambiguous);
      expect(r.candidate, isNull);
    });

    test('aynı etiketli expiry iki kez -> expiry', () {
      expect(
        parse('SKT 12.05.2027 EXP 12.05.2027').outcome,
        ExpiryParseOutcome.expiry,
      );
    });

    test('üretim etiketli + etiketsiz tek tarih -> unknown (expiry DEĞİL)', () {
      final r = parse('ÜRETİM 01.01.2026 12.05.2027');

      expect(r.outcome, ExpiryParseOutcome.unknown);
      expect(r.candidate!.kind, ExpiryKind.unknown);
    });
  });

  group('geçersiz tarihler reddedilir', () {
    for (final text in [
      'SKT 31.02.2027',
      'SKT 30.02.2028',
      'SKT 29.02.2027',
      'SKT 31.04.2027',
      'SKT 00.05.2027',
      'SKT 32.01.2027',
      'SKT 12.13.2027',
      'SKT 12.00.2027',
      'SKT 12.05.1999',
      'SKT 12.05.2101',
      'SKT 05.1999',
      'SKT 13/27',
      'SKT 2027-13-01',
      'SKT 2027-02-30',
    ]) {
      test('"$text"', () {
        expect(parse(text).outcome, ExpiryParseOutcome.none);
      });
    }

    test('29 Şubat artık yılda geçerlidir', () {
      expect(shown(parse('SKT 29.02.2028')), '2028-02-29');
    });

    test('2 haneli yıl 2000 + yy', () {
      expect(parse('SKT 12.05.00').candidate!.year, 2000);
      expect(parse('SKT 12.05.99').candidate!.year, 2099);
    });
  });

  group('OCR basamak karışıklığı yalnız tarih bağlamında', () {
    for (final (text, expected) in [
      ('SKT 12.O5.2O27', '2027-05-12'),
      ('SKT 12.05.2O27', '2027-05-12'),
      ('SKT I2.05.2027', '2027-05-12'),
      ('SKT l2.05.2027', '2027-05-12'),
      ('SKT 12.05.2O27', '2027-05-12'),
      ('SKT 12.O5.27', '2027-05-12'),
      ('SKT O5/27', '2027-05'),
      ('SKT 12 MAY 2O27', '2027-05-12'),
      ('SKT 1S.05.2027', '2027-05-15'),
      ('12.O5.2O27', '2027-05-12'),
    ]) {
      test('"$text" -> $expected', () {
        expect(shown(parse(text)), expected);
      });
    }

    test('tarih biçimi dışında harfler sayıya çevrilmez', () {
      for (final text in [
        'LOT SIL OIS',
        'SKT OO.OO.OOOO',
        'SKT II.II.IIII',
        'SOS 2O27',
        'ISO 9OO1',
        'OIL SIS',
      ]) {
        expect(parse(text).outcome, ExpiryParseOutcome.none, reason: text);
      }
    });

    test('her sayı grubunda en az bir gerçek rakam gerekir', () {
      expect(parse('SKT OO.05.2027').outcome, ExpiryParseOutcome.none);
      expect(parse('SKT 12.05.OOOO').outcome, ExpiryParseOutcome.none);
    });
  });

  group('tarih olmayan metin', () {
    for (final text in [
      '',
      '   ',
      'Fındıklı bisküvi 250 g',
      'Fiyat 3.50 TL',
      'Oran 1/2',
      'Enerji 1250 kJ',
      'SKT yazısı var ama tarih yok',
    ]) {
      test('"$text" -> none', () {
        final r = parse(text);

        expect(r.outcome, ExpiryParseOutcome.none);
        expect(r.candidate, isNull);
      });
    }
  });

  group('boşluk toleransı (ayraç çevresinde 0-2 boşluk)', () {
    for (final (text, expected) in [
      ('SKT 12 . 05 . 2027', '2027-05-12'),
      ('SKT 12/ 05 /2027', '2027-05-12'),
      ('SKT 12 / 05 / 2027', '2027-05-12'),
      ('SKT 12 - 05 - 2027', '2027-05-12'),
      ('SKT 12 . 05 . 27', '2027-05-12'),
      ('SKT 05 / 27', '2027-05'),
      ('SKT 05 . 2027', '2027-05'),
      ('SKT 2027 - 05 - 12', '2027-05-12'),
      ('SKT 12  .  05  .  2027', '2027-05-12'),
      ('SKT 12\t.\t05\t.\t2027', '2027-05-12'),
      ('SKT 12 . 05 . 2027', '2027-05-12'),
      ('SKT 12 . O5 . 2O27', '2027-05-12'),
    ]) {
      test('"${text.replaceAll('\t', r'\t').replaceAll(' ', '<nbsp>')}"', () {
        final r = parse(text);

        expect(r.outcome, ExpiryParseOutcome.expiry);
        expect(shown(r), expected);
      });
    }

    test('3 boşluk sınırı aşar; satır sonu tarihi bölmez', () {
      expect(
        parse('SKT 12   .   05   .   2027').outcome,
        ExpiryParseOutcome.none,
      );
      // The second line alone is a month-year date ("05.2027"); what must NOT
      // happen is a day-month-year date glued across the line break.
      expect(shown(parse('SKT 12.\n05.2027')), isNot('2027-05-12'));
      expect(shown(parse('SKT 12 .\n05 . 2027')), isNot('2027-05-12'));
      // "05.2027" is a short shape: without a keyword next to it (the "SKT" is
      // on another line, behind "12.") it is no candidate at all.
      expect(parse('SKT 12.\n05.2027').outcome, ExpiryParseOutcome.none);
    });

    test('boşluklu fiyat / oran tarih sayılmaz', () {
      expect(parse('Fiyat 3 . 50 TL').outcome, ExpiryParseOutcome.none);
      expect(parse('Oran 1 / 2').outcome, ExpiryParseOutcome.none);
    });

    test('boşluklu etiketsiz tam tarih yine unknown', () {
      expect(parse('12 . 05 . 2027').outcome, ExpiryParseOutcome.unknown);
    });

    for (final text in [
      'S K T 12.05.2027',
      's k t 12.05.2027',
      'E X P 12.05.2027',
      'e x p: 12.05.2027',
      'S K T: 12 . 05 . 2027',
    ]) {
      test('harf arası boşluklu anahtar kelime: "$text"', () {
        final r = parse(text);

        expect(r.outcome, ExpiryParseOutcome.expiry);
        expect(shown(r), '2027-05-12');
      });
    }

    test('yalnız tek-harf-boşluk-tek-harf biçimi tanınır', () {
      for (final text in [
        'S KT 12.05.2027',
        'SK T 12.05.2027',
        'E XP 12.05.2027',
        'EX P 12.05.2027',
      ]) {
        expect(parse(text).outcome, ExpiryParseOutcome.unknown, reason: text);
      }
    });

    test('sözcüğün parçası olan harf dizisi anahtar kelime değildir', () {
      expect(parse('AS K T 12.05.2027').outcome, ExpiryParseOutcome.unknown);
      expect(parse('S K TO 12.05.2027').outcome, ExpiryParseOutcome.unknown);
    });
  });

  group('anahtar kelime konumu', () {
    group('tarihten ÖNCE (20 karakter, en çok 1 satır sonu)', () {
      for (final text in [
        'SKT\n12.05.2027',
        'SKT\r\n12.05.2027',
        'SKT:\n 12.05.2027',
        'Son Kullanma Tarihi\n12.05.2027',
        'EXP\n12.05.2027',
      ]) {
        test('"${text.replaceAll('\r', r'\r').replaceAll('\n', r'\n')}"', () {
          final r = parse(text);

          expect(r.outcome, ExpiryParseOutcome.expiry);
          expect(shown(r), '2027-05-12');
        });
      }

      test('iki satır sonu etiketi koparır (etiketsiz tek tarih: unknown)', () {
        expect(parse('SKT\n\n12.05.2027').outcome, ExpiryParseOutcome.unknown);
        expect(
          parse('SKT\r\n\r\n12.05.2027').outcome,
          ExpiryParseOutcome.unknown,
        );
      });

      test('mesafe: 20 karakter etiketli, 21 etiketsiz', () {
        expect(
          parse('SKT${' ' * 20}12.05.2027').outcome,
          ExpiryParseOutcome.expiry,
        );
        expect(
          parse('SKT${' ' * 21}12.05.2027').outcome,
          ExpiryParseOutcome.unknown,
        );
      });
    });

    group('tarihten SONRA (12 karakter, satır sonu yok)', () {
      for (final text in [
        '12.05.2027 EXP',
        '12.05.2027 SKT',
        '12.05.2027 EXP.',
        '12.05.2027: SKT',
        '12.05.2027SKT',
        '12.05.2027 S K T',
        '12 . 05 . 2027 BBE',
        '12.05.2027 Son Kullanma Tarihi',
      ]) {
        test('"$text"', () {
          final r = parse(text);

          expect(r.outcome, ExpiryParseOutcome.expiry, reason: text);
          expect(shown(r), '2027-05-12');
        });
      }

      test('mesafe: 12 karakter etiketli, 13 etiketsiz', () {
        expect(
          parse('12.05.2027${' ' * 12}EXP').outcome,
          ExpiryParseOutcome.expiry,
        );
        expect(
          parse('12.05.2027${' ' * 13}EXP').outcome,
          ExpiryParseOutcome.unknown,
        );
      });

      test('satır sonu varsa sonraki satırdaki kelime etiketlemez', () {
        expect(parse('12.05.2027\nEXP').outcome, ExpiryParseOutcome.unknown);
        expect(parse('12.05.2027\r\nSKT').outcome, ExpiryParseOutcome.unknown);
      });

      test('arada sözcük varsa etiketlemez', () {
        expect(
          parse('12.05.2027 net 500 g EXP').outcome,
          ExpiryParseOutcome.unknown,
        );
      });

      test('üretim anahtar kelimesi de aynı konum kuralıyla production', () {
        for (final text in [
          '01.01.2026 ÜRETİM',
          '01.01.2026 ÜT',
          '01.01.2026 MFG',
          '01.01.2026 PRD',
          'ÜRETİM\n01.01.2026',
        ]) {
          final r = parse(text);

          expect(r.outcome, ExpiryParseOutcome.production, reason: text);
          expect(r.candidate!.kind, isNot(ExpiryKind.expiry), reason: text);
        }
      });
    });

    group('ön ve arka kelime çakışması', () {
      test('ÜRETİM 12.05.2027 EXP: production kazanır, ambiguous değil', () {
        final r = parse('ÜRETİM 12.05.2027 EXP');

        expect(r.outcome, ExpiryParseOutcome.production);
        expect(r.candidate!.kind, ExpiryKind.production);
        expect(r.outcome, isNot(ExpiryParseOutcome.ambiguous));
        expect(r.outcome, isNot(ExpiryParseOutcome.expiry));
      });

      test('tersi: EXP 12.05.2027 ÜRETİM de production', () {
        final r = parse('EXP 12.05.2027 ÜRETİM');

        expect(r.outcome, ExpiryParseOutcome.production);
        expect(r.candidate!.kind, ExpiryKind.production);
      });

      test('MFG / PRD / ÜT ile de aynı', () {
        for (final text in [
          'MFG 12.05.2027 SKT',
          'PRD 12.05.2027 EXP',
          'ÜT 12.05.2027 BBE',
        ]) {
          expect(
            parse(text).outcome,
            ExpiryParseOutcome.production,
            reason: text,
          );
        }
      });

      test('ön ve arka kelime aynı türdeyse tek etiket (expiry)', () {
        expect(parse('SKT 12.05.2027 EXP').outcome, ExpiryParseOutcome.expiry);
      });

      test(
        'bir sonraki tarihin ön kelimesi öncekinin arka kelimesi sayılmaz',
        () {
          // "EXP" belongs to the second date; the first date stays unlabeled.
          final r = parse('12.05.2027 EXP 12.06.2027');

          expect(r.outcome, ExpiryParseOutcome.expiry);
          expect(shown(r), '2027-06-12');

          // Same on one line with production first.
          final p = parse('12.03.2026 SKT 01.06.2028');

          expect(p.outcome, ExpiryParseOutcome.expiry);
          expect(shown(p), '2028-06-01');
        },
      );

      test('ÜRETİM önde, SKT ikinci tarihin arkasında: SKT ikinci tarihe', () {
        final r = parse('ÜRETİM 01.01.2026 12.05.2027 EXP');

        expect(r.outcome, ExpiryParseOutcome.expiry);
        expect(shown(r), '2027-05-12');
      });

      test('mevcut sıra kuralları bozulmadı', () {
        expect(shown(parse('SKT 01.01.2027 ÜRETİM 01.01.2026')), '2027-01-01');
        expect(shown(parse('MFG 01.01.2026 EXP 01.01.2027')), '2027-01-01');
        expect(shown(parse('ÜRETİM 01.01.2026\nSKT 01.01.2027')), '2027-01-01');
      });
    });
  });

  group('etiketsiz tarih sıkılaştırma', () {
    group('kısa biçimler etiketsizken aday DEĞİL (none)', () {
      for (final text in [
        '10/12',
        '05/27',
        '05.27',
        '05.2027',
        '05/2027',
        '05-2027',
        '12.05.27',
        '12/05/27',
        '12-05-27',
        '05 / 27',
        '05 . 2027',
        'Parti 10/12',
        'Son 10/12 adet',
      ]) {
        test('"$text"', () {
          final r = parse(text);

          expect(r.outcome, ExpiryParseOutcome.none);
          expect(r.candidate, isNull);
        });
      }

      test('fiyat, gramaj ve parti numarası tarih sayılmaz', () {
        for (final text in [
          'Fiyat 3.50 TL',
          'Net 500 g',
          'Parti No: 12345',
          'LOT 2711/05',
          'Oran 1/2',
          'Enerji 1250 kJ',
        ]) {
          expect(parse(text).outcome, ExpiryParseOutcome.none, reason: text);
        }
      });
    });

    group('sağlam biçimler etiketsizken unknown', () {
      for (final (text, expected) in [
        ('12.05.2027', '2027-05-12'),
        ('12/05/2027', '2027-05-12'),
        ('12 . 05 . 2027', '2027-05-12'),
        ('2027-05-12', '2027-05-12'),
        ('12 MAY 2027', '2027-05-12'),
        ('12 MAY 27', '2027-05-12'),
        ('MAY 2027', '2027-05'),
        ('Mayıs 2027', '2027-05'),
        ('12.O5.2O27', '2027-05-12'),
      ]) {
        test('"$text" -> $expected', () {
          final r = parse(text);

          expect(r.outcome, ExpiryParseOutcome.unknown);
          expect(shown(r), expected);
          expect(r.candidate!.confidence, ExpiryConfidence.unlabeled);
        });
      }
    });

    group('etiketli kısa biçimler eskisi gibi okunur', () {
      for (final (text, expected) in [
        ('SKT 05/27', '2027-05'),
        ('SKT 05.2027', '2027-05'),
        ('SKT 05/2027', '2027-05'),
        ('SKT 12.05.27', '2027-05-12'),
        ('SKT 12/05/27', '2027-05-12'),
        ('SKT 10/12', '2012-10'),
        ('SKT 05 / 27', '2027-05'),
        ('05/27 EXP', '2027-05'),
        ('05.2027 SKT', '2027-05'),
        ('12.05.27 BBE', '2027-05-12'),
        ('EXP\n05/27', '2027-05'),
      ]) {
        test('"${text.replaceAll('\n', r'\n')}" -> $expected', () {
          final r = parse(text);

          expect(r.outcome, ExpiryParseOutcome.expiry);
          expect(shown(r), expected);
        });
      }

      test('üretim etiketli kısa biçim production', () {
        final r = parse('ÜRETİM 05/27');

        expect(r.outcome, ExpiryParseOutcome.production);
        expect(shown(r), '2027-05');
      });
    });

    test('etiketsiz kısa biçim, sağlam bir tarihi belirsiz yapmaz', () {
      final r = parse('05/27 ve 12.05.2027');

      expect(r.outcome, ExpiryParseOutcome.unknown);
      expect(shown(r), '2027-05-12');
    });

    test('iki etiketsiz kısa biçim: none (ambiguous değil)', () {
      expect(parse('05/27 ve 06/28').outcome, ExpiryParseOutcome.none);
    });

    test('etiketli kısa + etiketsiz sağlam: etiketli expiry kazanır', () {
      final r = parse('12.03.2026\nSKT 05/27');

      expect(r.outcome, ExpiryParseOutcome.expiry);
      expect(shown(r), '2027-05');
    });

    test(
      'kısa etiketsiz tarih tek başına, etiketli üretim yanında: production',
      () {
        final r = parse('ÜRETİM 01.01.2026 ve 05/27');

        expect(r.outcome, ExpiryParseOutcome.production);
      },
    );
  });

  test('sonuç yalnız ayrıştırılmış alanları taşır (ham metin yok)', () {
    final c = parse('SKT 12.05.2027 gizli-fixture-metni').candidate!;

    expect(
      [c.kind, c.confidence, c.year, c.month, c.day],
      [ExpiryKind.expiry, ExpiryConfidence.labeled, 2027, 5, 12],
    );
  });
}
