import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/product/open_food_facts_adapter.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/services/allergen_labels.dart';
import 'package:mobile_app/domain/services/product_speech.dart';

/// Responses recorded from the live Open Food Facts v2 API (only the fields
/// the adapter requests; public product data). They check the adapter and the
/// allergen mapping against real field names and tag formats, offline.
class _FixtureHttp implements ProductHttpClient {
  final int statusCode;
  final String body;

  _FixtureHttp(this.statusCode, this.body);

  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async => ProductHttpResponse(statusCode, body);
}

String _fixture(String name) =>
    File('test/fixtures/off/$name.json').readAsStringSync();

Future<ProductInfoResult> _lookup(
  String fixture,
  String barcode, {
  int status = 200,
}) => OpenFoodFactsAdapter(
  http: _FixtureHttp(status, _fixture(fixture)),
  userAgent: 'EyeCon/test (x)',
).lookup(barcode);

void main() {
  test('Nutella: name, brand, real allergen tags and empty traces', () async {
    final result = await _lookup('nutella_3017620422003', '3017620422003');

    expect(result, isA<ProductFound>());

    final p = result as ProductFound;

    expect(p.name, 'Nutella');
    expect(p.brand, 'Ferrero, Nutella');
    expect(p.allergenTags, ['en:milk', 'en:nuts', 'en:soybeans']);
    expect(p.traceTags, isEmpty);
    expect(p.ingredientsText, isNotEmpty);
    expect(p.hasAllergenInfo, isTrue);
  });

  test(
    'Prince: several allergens and one trace, all in the label map',
    () async {
      final p =
          await _lookup('prince_7622210449283', '7622210449283')
              as ProductFound;

      expect(p.allergenTags, [
        'en:eggs',
        'en:gluten',
        'en:milk',
        'en:soybeans',
      ]);
      expect(p.traceTags, ['en:eggs']);
      expect(
        p.allergenTags.every(kAllergenLabelsTr.containsKey),
        isTrue,
        reason: 'real tags must not fall into the "diğer:" bucket',
      );
    },
  );

  test('Barilla: one allergen, three traces, all mapped', () async {
    final p =
        await _lookup('barilla_spaghetti_8076800195057', '8076800195057')
            as ProductFound;

    expect(p.allergenTags, ['en:gluten']);
    expect(p.traceTags, ['en:eggs', 'en:mustard', 'en:soybeans']);
    expect(
      [...p.allergenTags, ...p.traceTags].every(kAllergenLabelsTr.containsKey),
      isTrue,
    );
  });

  for (final c in [
    ('cola_no_allergens_5449000000996', '5449000000996'),
    ('water_no_allergens_3068320114453', '3068320114453'),
  ]) {
    test(
      '${c.$2}: empty allergens_tags is "no information", never "safe"',
      () async {
        final p = await _lookup(c.$1, c.$2) as ProductFound;

        expect(p.allergenTags, isEmpty);
        expect(p.hasAllergenInfo, isFalse);

        final speech = productSpeech(p, allergenProfile: const ['en:milk']);

        expect(speech, contains('Alerjen bilgisi bulunamadı'));
        expect(speech, isNot(contains('görünmüyor')));
      },
    );
  }

  test(
    'unknown barcode: real 404 body (status 0) is ProductNotFound',
    () async {
      final result = await _lookup(
        'not_found_99999999999999',
        '99999999999999',
        status: 404,
      );

      expect(result, isA<ProductNotFound>());
    },
  );

  test(
    'the same status 0 body with HTTP 200 is also ProductNotFound',
    () async {
      final result = await _lookup(
        'not_found_99999999999999',
        '99999999999999',
      );

      expect(result, isA<ProductNotFound>());
    },
  );

  test('profile hit on a real allergen and on a real trace', () async {
    final nutella =
        await _lookup('nutella_3017620422003', '3017620422003') as ProductFound;
    final barilla =
        await _lookup('barilla_spaghetti_8076800195057', '8076800195057')
            as ProductFound;

    expect(
      productSpeech(nutella, allergenProfile: const ['en:milk']),
      contains('Dikkat: süt var.'),
    );
    expect(
      productSpeech(barilla, allergenProfile: const ['en:eggs']),
      contains('Dikkat: yumurta izi içerebilir.'),
    );
    expect(
      productSpeech(nutella, allergenProfile: const ['en:eggs']),
      contains('garanti değildir'),
    );
  });

  test(
    'requested fields: the recorded ones plus ingredients_text_tr (the Turkish '
    'text is preferred; this one field is NOT in the recorded fixtures)',
    () {
      expect(
        OpenFoodFactsAdapter.fields,
        'product_name,brands,allergens_tags,traces_tags,ingredients_text,'
        'ingredients_text_tr',
      );
    },
  );
}
