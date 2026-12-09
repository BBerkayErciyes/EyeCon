import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/product/product_lookup_controller.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';
import 'package:mobile_app/domain/services/allergen_labels.dart';
import 'package:mobile_app/domain/services/product_speech.dart';

class _Port implements ProductInfoPort {
  int calls = 0;

  @override
  Future<ProductInfoResult> lookup(String barcode) async {
    calls++;

    return const ProductFound(
      barcode: '1',
      name: 'Çikolata',
      allergenTags: ['en:milk'],
    );
  }
}

final RegExp _forbidden = RegExp(
  r'içermiyor|güvenli|güvende|alerjensiz|alerjen yok|sorun yok',
  caseSensitive: false,
);

void main() {
  const withAllergens = ProductFound(
    barcode: '1',
    name: 'Çikolata',
    allergenTags: ['en:milk', 'en:gluten'],
    traceTags: ['en:nuts'],
  );
  const noAllergenData = ProductFound(barcode: '2', name: 'Bisküvi');

  group('allergen labels', () {
    test('all 14 tags map to Turkish', () {
      expect(kAllergenLabelsTr, hasLength(14));
      expect(allergenLabelTr('en:milk'), 'süt');
      expect(allergenLabelTr('en:gluten'), 'gluten');
      expect(allergenLabelTr('en:eggs'), 'yumurta');
      expect(allergenLabelTr('en:peanuts'), 'yer fıstığı');
      expect(
        allergenLabelTr('en:nuts'),
        'sert kabuklu yemişler (fındık, ceviz, badem, antep fıstığı...)',
      );
      expect(allergenLabelTr('en:soybeans'), 'soya');
      expect(allergenLabelTr('en:fish'), 'balık');
      expect(allergenLabelTr('en:crustaceans'), 'kabuklu deniz ürünleri');
      expect(allergenLabelTr('en:sesame-seeds'), 'susam');
      expect(allergenLabelTr('en:mustard'), 'hardal');
      expect(allergenLabelTr('en:celery'), 'kereviz');
      expect(allergenLabelTr('en:lupin'), 'acı bakla');
      expect(allergenLabelTr('en:molluscs'), 'yumuşakçalar');
      expect(
        allergenLabelTr('en:sulphur-dioxide-and-sulphites'),
        'sülfit (kükürt dioksit)',
      );
    });

    test('unknown tag is read as "diğer: <ham>"', () {
      expect(allergenLabelTr('en:kiwi'), 'diğer: en:kiwi');
      expect(allergenLabelTr(' EN:Milk '), 'süt', reason: 'normalized');
    });

    test('normalizeAllergenTags: lowercase, unique, sorted', () {
      expect(normalizeAllergenTags(['EN:Milk', 'en:milk', ' ', 'en:egg']), [
        'en:egg',
        'en:milk',
      ]);
    });
  });

  group('productSpeech', () {
    test('1) found + allergens', () {
      expect(
        productSpeech(withAllergens),
        'Çikolata. Alerjen: süt, gluten. '
        'Veri topluluk kaynaklıdır, etiketi kontrol edin.',
      );
    });

    test(
      '2) found + empty allergens: "bilgisi bulunamadı", never "içermiyor"',
      () {
        expect(
          productSpeech(noAllergenData),
          'Bisküvi. Alerjen bilgisi bulunamadı. Etiketi kontrol edin.',
        );
      },
    );

    test('3) not found', () {
      expect(productSpeech(const ProductNotFound()), 'Ürün veritabanında yok.');
    });

    test('4) no network', () {
      expect(
        productSpeech(const ProductNetworkUnavailable()),
        'İnternet yok, ürün bilgisi alınamadı.',
      );
    });

    test('5a) profile match comes first', () {
      expect(
        productSpeech(withAllergens, allergenProfile: ['en:milk']),
        startsWith('Dikkat: süt var. Çikolata. Alerjen: süt, gluten.'),
      );
    });

    test('5a) trace match is worded as a trace', () {
      expect(
        productSpeech(withAllergens, allergenProfile: ['en:nuts']),
        startsWith('Dikkat: kabuklu yemiş izi içerebilir. Çikolata.'),
      );
    });

    test('5b) no match: guarantee disclaimer', () {
      final text = productSpeech(withAllergens, allergenProfile: ['en:eggs']);

      expect(
        text,
        endsWith(
          'Seçtiğiniz alerjenler görünmüyor, ancak bu bir garanti değildir.',
        ),
      );
      expect(text, isNot(contains('Dikkat')));
    });

    test('no allergen data + profile: no "görünmüyor" reassurance', () {
      final text = productSpeech(noAllergenData, allergenProfile: ['en:milk']);

      expect(text, isNot(contains('görünmüyor')));
      expect(text, contains('Alerjen bilgisi bulunamadı'));
    });

    test('missing name is spoken as unknown', () {
      expect(
        productSpeech(const ProductFound(barcode: '3')),
        startsWith('Ürün adı bilinmiyor.'),
      );
    });

    test('no output ever claims "no allergens" or "safe"', () {
      final results = <ProductInfoResult>[
        withAllergens,
        noAllergenData,
        const ProductFound(barcode: '4'),
        const ProductNotFound(),
        const ProductNetworkUnavailable(),
        for (final r in ProductLookupFailureReason.values)
          ProductLookupFailure(r),
      ];
      final profiles = <List<String>>[
        const [],
        const ['en:milk'],
        const ['en:eggs'],
        const ['en:nuts'],
        const ['en:milk', 'en:gluten', 'en:eggs'],
      ];

      for (final result in results) {
        for (final profile in profiles) {
          final text = productSpeech(result, allergenProfile: profile);

          expect(
            _forbidden.hasMatch(text),
            isFalse,
            reason: 'forbidden claim in: $text',
          );

          final card = productCardLines(result, allergenProfile: profile);

          expect(card.last, kProductCardDisclaimer, reason: 'always shown');
          expect(
            _forbidden.hasMatch(card.join(' ')),
            isFalse,
            reason: 'forbidden claim on card: $card',
          );
        }
      }
    });
  });

  group('ProductLookupController', () {
    test('switch off (default): null and the port is never called', () async {
      final port = _Port();
      final controller = ProductLookupController(
        port: port,
        settings: () => const UserSettings(),
      );

      expect(await controller.speechFor('8690000000011'), isNull);
      expect(port.calls, 0, reason: 'barcode must not leave the phone');
    });

    test('switch on: speech uses the stored allergen profile', () async {
      final port = _Port();
      final controller = ProductLookupController(
        port: port,
        settings: () => const UserSettings(
          productLookupEnabled: true,
          allergenProfile: ['en:milk'],
        ),
      );

      expect(
        await controller.speechFor('8690000000011'),
        startsWith('Dikkat: süt var.'),
      );
      expect(port.calls, 1);
    });
  });

  group('Open Food Facts path: spoken labels and the no-match sentence', () {
    const nutsProduct = ProductFound(
      barcode: '3',
      name: 'Krema',
      allergenTags: ['en:nuts', 'en:milk'],
      traceTags: ['en:celery'],
    );

    test(
      'spoken match / trace / list use SHORT labels, the card the long ones',
      () {
        final spoken = productSpeech(
          nutsProduct,
          allergenProfile: const ['en:nuts', 'en:celery'],
        );
        final card = productCardLines(
          nutsProduct,
          allergenProfile: const ['en:nuts', 'en:celery'],
        ).join(' ');

        expect(spoken, startsWith('Dikkat: kabuklu yemiş var.'));
        expect(spoken, contains('Alerjen: kabuklu yemiş, süt.'));
        expect(spoken, isNot(contains('(')));
        expect(card, contains('sert kabuklu yemişler (fındık'));
      },
    );

    test(
      'data present, none of the chosen allergens: not a guarantee + check the label',
      () {
        final spoken = productSpeech(
          nutsProduct,
          allergenProfile: const ['en:eggs'],
        );

        expect(spoken, contains('bu bir garanti değildir'));
        expect(spoken, contains('etiketi kontrol edin'));
        expect(spoken, isNot(contains('Dikkat')));
        expect(_forbidden.hasMatch(spoken), isFalse, reason: spoken);
        final card = productCardLines(
          nutsProduct,
          allergenProfile: const ['en:eggs'],
        ).join(' ');
        expect(_forbidden.hasMatch(card), isFalse, reason: card);
      },
    );
  });
}
