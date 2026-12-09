import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/product/open_food_facts_adapter.dart';
import 'package:mobile_app/domain/entities/product_info.dart';

/// Scripted HTTP client: no real network in any test.
class FakeProductHttp implements ProductHttpClient {
  final List<Uri> uris = [];
  final List<Map<String, String>> headersSeen = [];
  final List<Duration> timeouts = [];
  Object? response = const ProductHttpResponse(200, '{}');

  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    uris.add(uri);
    headersSeen.add(headers);
    timeouts.add(timeout);

    final r = response;

    if (r is ProductHttpResponse) return r;

    throw r!;
  }
}

// Small hand-written fixtures. Field names follow the public Open Food Facts
// documentation; they were NOT checked against a live response.
const String _foundJson = '''
{"code":"8690000000011","status":1,"status_verbose":"product found",
 "product":{"product_name":"Sütlü Çikolata","brands":"Marka",
  "allergens_tags":["en:milk","en:gluten"],"traces_tags":["en:nuts"],
  "ingredients_text":"şeker, süt tozu"}}
''';

const String _noAllergensJson = '''
{"code":"8690000000028","status":1,
 "product":{"product_name":"Bisküvi","brands":"Marka","allergens_tags":[]}}
''';

const String _notFoundJson =
    '{"code":"8690000000035","status":0,"status_verbose":"product not found"}';

void main() {
  late FakeProductHttp http;
  late DateTime now;
  late OpenFoodFactsAdapter adapter;

  setUp(() {
    http = FakeProductHttp();
    now = DateTime(2026, 11, 9, 12);
    adapter = OpenFoodFactsAdapter(
      http: http,
      userAgent: eyeconUserAgent('1.0.0'),
      limiter: QueryRateLimiter(clock: () => now),
    );
  });

  test(
    'ingredients: ingredients_text_tr is preferred, else ingredients_text',
    () async {
      http.response = const ProductHttpResponse(
        200,
        '{"status":1,"product":{"ingredients_text":"sugar, milk",'
        '"ingredients_text_tr":"şeker, süt"}}',
      );

      expect(
        ((await adapter.lookup('8690000000011')) as ProductFound)
            .ingredientsText,
        'şeker, süt',
      );

      http.response = const ProductHttpResponse(
        200,
        '{"status":1,"product":{"ingredients_text":"sugar, milk",'
        '"ingredients_text_tr":"  "}}',
      );

      expect(
        ((await adapter.lookup('8690000000011')) as ProductFound)
            .ingredientsText,
        'sugar, milk',
      );
    },
  );

  test(
    'request: https host, v2 path, fields, User-Agent, 5 s timeout',
    () async {
      http.response = const ProductHttpResponse(200, _foundJson);

      await adapter.lookup('8690000000011');

      final uri = http.uris.single;

      expect(uri.scheme, 'https');
      expect(uri.host, 'world.openfoodfacts.org');
      expect(uri.path, '/api/v2/product/8690000000011');
      expect(uri.queryParameters['fields'], OpenFoodFactsAdapter.fields);
      expect(
        http.headersSeen.single['User-Agent'],
        startsWith('EyeCon/1.0.0 ('),
      );
      expect(
        http.headersSeen.single['User-Agent'],
        contains('contact-placeholder@example.invalid'),
      );
      expect(http.timeouts.single, const Duration(seconds: 5));
    },
  );

  test('found: name, brand, normalized tags, ingredients', () async {
    http.response = const ProductHttpResponse(200, _foundJson);

    final result = await adapter.lookup('8690000000011') as ProductFound;

    expect(result.name, 'Sütlü Çikolata');
    expect(result.brand, 'Marka');
    expect(result.allergenTags, ['en:gluten', 'en:milk']);
    expect(result.traceTags, ['en:nuts']);
    expect(result.ingredientsText, 'şeker, süt tozu');
    expect(result.hasAllergenInfo, isTrue);
  });

  test('found with empty allergens: represented as "no information"', () async {
    http.response = const ProductHttpResponse(200, _noAllergensJson);

    final result = await adapter.lookup('8690000000028') as ProductFound;

    expect(result.allergenTags, isEmpty);
    expect(result.hasAllergenInfo, isFalse);
  });

  test('missing allergen field is also "no information"', () async {
    http.response = const ProductHttpResponse(
      200,
      '{"status":1,"product":{"product_name":"X"}}',
    );

    final result = await adapter.lookup('8690000000042') as ProductFound;

    expect(result.hasAllergenInfo, isFalse);
  });

  test('not found: status 0 and HTTP 404', () async {
    http.response = const ProductHttpResponse(200, _notFoundJson);
    expect(await adapter.lookup('8690000000035'), isA<ProductNotFound>());

    http.response = const ProductHttpResponse(404, _notFoundJson);
    expect(await adapter.lookup('8690000000035'), isA<ProductNotFound>());
  });

  test('network errors map to ProductNetworkUnavailable', () async {
    http.response = const SocketException('no route');
    expect(
      await adapter.lookup('8690000000011'),
      isA<ProductNetworkUnavailable>(),
    );
  });

  test('429 and 503 map to typed failures', () async {
    http.response = const ProductHttpResponse(429, '');
    expect(
      (await adapter.lookup('8690000000011') as ProductLookupFailure).reason,
      ProductLookupFailureReason.rateLimited,
    );

    http.response = const ProductHttpResponse(503, '');
    expect(
      (await adapter.lookup('8690000000011') as ProductLookupFailure).reason,
      ProductLookupFailureReason.serviceUnavailable,
    );
  });

  test('timeout maps to a typed failure', () async {
    http.response = TimeoutException('slow');

    expect(
      (await adapter.lookup('8690000000011') as ProductLookupFailure).reason,
      ProductLookupFailureReason.timeout,
    );
  });

  test('unreadable body and unexpected status are badResponse', () async {
    http.response = const ProductHttpResponse(200, 'not json');
    expect(
      (await adapter.lookup('8690000000011') as ProductLookupFailure).reason,
      ProductLookupFailureReason.badResponse,
    );

    http.response = const ProductHttpResponse(418, '');
    expect(
      (await adapter.lookup('8690000000011') as ProductLookupFailure).reason,
      ProductLookupFailureReason.badResponse,
    );
  });

  test('non-numeric barcode never reaches the network', () async {
    expect(await adapter.lookup('../etc?x=1'), isA<ProductNotFound>());
    expect(await adapter.lookup('12'), isA<ProductNotFound>());
    expect(http.uris, isEmpty);
  });

  group('QueryRateLimiter', () {
    test('10 queries per minute, the 11th is refused locally', () async {
      http.response = const ProductHttpResponse(200, _foundJson);

      for (var i = 0; i < 10; i++) {
        expect(await adapter.lookup('8690000000011'), isA<ProductFound>());
      }

      final eleventh = await adapter.lookup('8690000000011');

      expect(
        (eleventh as ProductLookupFailure).reason,
        ProductLookupFailureReason.rateLimited,
      );
      expect(http.uris, hasLength(10), reason: 'no 11th request was sent');

      now = now.add(const Duration(minutes: 1));

      expect(await adapter.lookup('8690000000011'), isA<ProductFound>());
    });

    test('window slides: old queries free their slot', () {
      var t = DateTime(2026, 1, 1);
      final limiter = QueryRateLimiter(maxQueries: 2, clock: () => t);

      expect(limiter.tryAcquire(), isTrue);
      t = t.add(const Duration(seconds: 30));
      expect(limiter.tryAcquire(), isTrue);
      expect(limiter.tryAcquire(), isFalse);
      t = t.add(const Duration(seconds: 31));
      expect(limiter.tryAcquire(), isTrue, reason: 'first one aged out');
    });
  });
}
