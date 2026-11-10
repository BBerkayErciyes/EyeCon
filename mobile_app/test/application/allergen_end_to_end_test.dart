import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/product/product_lookup_controller.dart';
import 'package:mobile_app/data/product/open_food_facts_adapter.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

/// Scripted HTTP: no real network. The JSON shapes follow the public Open Food
/// Facts documentation and were NOT checked against a live response.
class _Http implements ProductHttpClient {
  Object response = const ProductHttpResponse(200, '{}');

  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    final r = response;

    if (r is ProductHttpResponse) return r;

    throw r;
  }
}

String _json(String tags, String traces) =>
    '{"status":1,"product":{"product_name":"Deneme Ürünü","brands":"M",'
    '"allergens_tags":$tags,"traces_tags":$traces}}';

final RegExp _safeClaim = RegExp(
  'içermiyor|güvenli|güvende|alerjensiz|alerjen yok|alerjen içermez',
  caseSensitive: false,
);

void main() {
  late _Http http;

  Future<String?> speak({
    required bool on,
    required List<String> profile,
    bool configured = true,
  }) async {
    final controller = ProductLookupController(
      port: OpenFoodFactsAdapter(
        http: http,
        userAgent: 'EyeCon/test',
        limiter: QueryRateLimiter(clock: DateTime.now),
      ),
      settings: () =>
          UserSettings(productLookupEnabled: on, allergenProfile: profile),
      configured: () => configured,
    );

    return (await controller.resolve('8690000000011'))?.speech;
  }

  setUp(() => http = _Http());

  Matcher noSafeClaim() => isNot(matches(_safeClaim));

  test('matching allergen: "Dikkat" first, no safe claim', () async {
    http.response = ProductHttpResponse(
      200,
      _json('["en:milk","en:gluten"]', '[]'),
    );

    final text = await speak(on: true, profile: ['en:milk']);

    expect(text, startsWith('Dikkat: süt var.'));
    expect(text, noSafeClaim());
  });

  test('matching trace: "izi içerebilir"', () async {
    http.response = ProductHttpResponse(
      200,
      _json('["en:gluten"]', '["en:nuts"]'),
    );

    final text = await speak(on: true, profile: ['en:nuts']);

    expect(
      text,
      startsWith(
        'Dikkat: sert kabuklu yemişler (fındık, ceviz, badem, antep fıstığı...) izi içerebilir.',
      ),
    );
    expect(text, noSafeClaim());
  });

  test(
    'product found but no allergen data: says so, nothing reassuring',
    () async {
      http.response = ProductHttpResponse(200, _json('[]', '[]'));

      final text = await speak(on: true, profile: ['en:milk']);

      expect(
        text,
        contains('Alerjen bilgisi bulunamadı. Etiketi kontrol edin.'),
      );
      expect(text, isNot(contains('görünmüyor')), reason: 'no false comfort');
      expect(text, noSafeClaim());
    },
  );

  test(
    'allergen data without a match: "garanti değildir", no safe claim',
    () async {
      http.response = ProductHttpResponse(200, _json('["en:gluten"]', '[]'));

      final text = await speak(on: true, profile: ['en:milk']);

      expect(text, contains('bu bir garanti değildir'));
      expect(text, noSafeClaim());
    },
  );

  test('product not found', () async {
    http.response = const ProductHttpResponse(200, '{"status":0}');

    final text = await speak(on: true, profile: ['en:milk']);

    expect(text, 'Ürün veritabanında yok.');
    expect(text, noSafeClaim());
  });

  test('no network', () async {
    http.response = const SocketException('offline');

    final text = await speak(on: true, profile: ['en:milk']);

    expect(text, 'İnternet yok, ürün bilgisi alınamadı.');
    expect(text, noSafeClaim());
  });

  test(
    'lookup off or not configured: nothing is asked, nothing is claimed',
    () async {
      http.response = ProductHttpResponse(200, _json('["en:milk"]', '[]'));

      expect(await speak(on: false, profile: ['en:milk']), isNull);
      expect(
        await speak(on: true, profile: ['en:milk'], configured: false),
        isNull,
      );
    },
  );

  test(
    'no allergens chosen: product is read, no allergen warning sentence',
    () async {
      http.response = ProductHttpResponse(
        200,
        _json('["en:milk"]', '["en:nuts"]'),
      );

      final text = await speak(on: true, profile: const []);

      expect(text, isNot(contains('Dikkat')));
      expect(text, contains('Alerjen: süt.'));
      expect(
        text,
        isNot(contains('garanti')),
        reason: 'nothing was chosen to check',
      );
      expect(text, noSafeClaim());
    },
  );

  test('an unknown tag is spoken, not swallowed', () async {
    http.response = ProductHttpResponse(
      200,
      _json('["en:celery","en:kiwi"]', '[]'),
    );

    final text = await speak(on: true, profile: const []);

    expect(text, contains('kereviz'));
    expect(text, contains('diğer: en:kiwi'));
  });
}
