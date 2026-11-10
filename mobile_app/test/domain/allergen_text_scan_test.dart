import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/allergen_keywords.dart';
import 'package:mobile_app/domain/services/allergen_labels.dart';
import 'package:mobile_app/domain/services/allergen_text_scan.dart';

final RegExp _safeClaim = RegExp(
  'içermiyor|güvenli|güvende|alerjensiz|alerjen yok|alerjen içermez|'
  'icermiyor|guvenli|guvende',
  caseSensitive: false,
);

const _milk = 'en:milk';
const _gluten = 'en:gluten';
const _peanuts = 'en:peanuts';
const _nuts = 'en:nuts';
const _sulphites = 'en:sulphur-dioxide-and-sulphites';

void main() {
  group('foldTurkish', () {
    test('İ/I/ı/i and diacritics', () {
      expect(foldTurkish('İÇİNDEKİLER'), 'icindekiler');
      expect(foldTurkish('ICINDEKILER'), 'icindekiler');
      expect(
        foldTurkish('Buğday ŞEKER Çavdar Ölçü Süt'),
        'bugday seker cavdar olcu sut',
      );
      expect(foldTurkish('yoğurt'), 'yogurt');
    });
  });

  group('scanAllergenWords', () {
    test('match and no match', () {
      expect(scanAllergenWords('Süt tozu, şeker', [_milk]), [_milk]);
      expect(scanAllergenWords('Şeker, tuz, su', [_milk, _gluten]), isEmpty);
    });

    test('only the chosen allergens are looked for', () {
      expect(scanAllergenWords('Buğday unu, süt', [_milk]), [_milk]);
    });

    test('capital İ/I and lost diacritics still match', () {
      expect(scanAllergenWords('İÇİNDEKİLER: BUĞDAY, SÜT', [_gluten, _milk]), [
        _gluten,
        _milk,
      ]);
      expect(scanAllergenWords('ICINDEKILER: BUGDAY UNU', [_gluten]), [
        _gluten,
      ]);
      expect(scanAllergenWords('findik ezmesi', [_nuts]), [_nuts]);
      expect(scanAllergenWords('FINDIK', [_nuts]), [_nuts]);
      expect(scanAllergenWords('kukurt dioksit', [_sulphites]), [_sulphites]);
    });

    test('"süt" alone and "sütlü" both warn; start of a word only', () {
      expect(scanAllergenWords('süt', [_milk]), [_milk]);
      expect(scanAllergenWords('sütlü çikolata', [_milk]), [_milk]);
      expect(scanAllergenWords('sut', [_milk]), [_milk]);
      expect(scanAllergenWords('ürsüt', [_milk]), isEmpty);
    });

    test('"fıstık" is ambiguous: warns peanut AND nuts', () {
      expect(scanAllergenWords('fıstık ezmesi', [_peanuts]), [_peanuts]);
      expect(scanAllergenWords('fıstık ezmesi', [_nuts]), [_nuts]);
    });

    test('"yer fıstığı" is peanut only; "antep fıstığı" is nuts only', () {
      expect(scanAllergenWords('yer fıstığı', [_peanuts]), [_peanuts]);
      expect(scanAllergenWords('yer fıstığı', [_nuts]), isEmpty);
      expect(scanAllergenWords('antep fıstığı', [_nuts]), [_nuts]);
      expect(scanAllergenWords('antep fıstığı', [_peanuts]), isEmpty);
    });

    test('E220-E228 in several spellings, not E229 / E2200', () {
      expect(scanAllergenWords('koruyucu E220', [_sulphites]), [_sulphites]);
      expect(scanAllergenWords('E 224, e-228', [_sulphites]), [_sulphites]);
      expect(scanAllergenWords('E229', [_sulphites]), isEmpty);
      expect(scanAllergenWords('E2200', [_sulphites]), isEmpty);
    });

    test('whole-word entries do not fire inside other words', () {
      expect(scanAllergenWords('soyad', ['en:soybeans']), isEmpty);
      expect(scanAllergenWords('soy sauce', ['en:soybeans']), ['en:soybeans']);
      expect(scanAllergenWords('eggplant', ['en:eggs']), isEmpty);
      expect(scanAllergenWords('2 eggs', ['en:eggs']), ['en:eggs']);
    });

    test('English words', () {
      expect(scanAllergenWords('Ingredients: skimmed milk powder', [_milk]), [
        _milk,
      ]);
      expect(scanAllergenWords('wheat flour, barley malt', [_gluten]), [
        _gluten,
      ]);
    });

    test('unknown tag in the profile is ignored', () {
      expect(scanAllergenWords('süt', ['en:kiwi']), isEmpty);
    });

    test('every known allergen has at least one root', () {
      for (final tag in kAllergenLabelsTr.keys) {
        expect(kAllergenRoots[tag], isNotEmpty, reason: tag);
      }
    });
  });

  group('allergenTextNote', () {
    test('match: one sentence listing the allergens', () {
      expect(
        allergenTextNote('İçindekiler: süt, buğday', [_milk, _gluten]),
        'Metinde şu alerjenlerle ilgili sözcükler geçiyor: gluten, süt. '
        'Okuma hatası olabilir; etiketi kontrol edin.',
      );
    });

    test('no match on an ingredient list: asks to check', () {
      expect(
        allergenTextNote('İçindekiler: şeker, tuz', [_milk]),
        'Seçtiğiniz alerjenler için içindekiler metninde eşleşme bulunamadı. '
        'Okuma eksik olabilir; etiketi kendiniz kontrol edin.',
      );
      expect(
        allergenTextNote('INGREDIENTS: sugar', [_milk]),
        kAllergenNoMatchSpeech,
      );
    });

    test('no match and not an ingredient list: says nothing', () {
      expect(allergenTextNote('Açık: 09.00 - 18.00', [_milk]), isNull);
    });

    test('no allergen chosen: silent even with a match', () {
      expect(allergenTextNote('İçindekiler: süt', const []), isNull);
      expect(allergenTextNote('İçindekiler: şeker', const []), isNull);
    });

    test('no assuring wording in any output', () {
      final all = kAllergenLabelsTr.keys.toList();
      final outputs = <String?>[
        for (final text in [
          'İçindekiler: süt, buğday, fıstık, E220',
          'İçindekiler: şeker',
          'ingredients: sugar',
          'merhaba',
        ])
          allergenTextNote(text, all),
        allergenTextNote('İçindekiler: şeker', [_milk]),
        kAllergenNoMatchSpeech,
      ];

      for (final o in outputs.whereType<String>()) {
        expect(o, isNot(matches(_safeClaim)), reason: o);
      }
    });
  });
}
