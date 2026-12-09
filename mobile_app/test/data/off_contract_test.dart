// Contract tests for the Open Food Facts adapter.
//
// ALL JSON below is hand-written, not a live response. Field names follow the
// public documentation and have NOT been checked against the real service.
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/diagnostics/diagnostics.dart';
import 'package:mobile_app/application/diagnostics/scan_observers.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/product/cached_product_info.dart';
import 'package:mobile_app/data/product/open_food_facts_adapter.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';
import 'package:mobile_app/domain/services/product_speech.dart';

import '../fakes/fakes.dart';

class _Http implements ProductHttpClient {
  int calls = 0;
  Object? response = const ProductHttpResponse(200, '{}');

  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    calls++;

    final r = response;

    if (r is ProductHttpResponse) return r;

    throw r!;
  }
}

String _body(String product) => '{"status":1,"product":$product}';

final RegExp _forbidden = RegExp(
  r'içermiyor|güvenli|güvende|alerjensiz|alerjen yok|sorun yok',
  caseSensitive: false,
);

void main() {
  late _Http http;
  late OpenFoodFactsAdapter adapter;
  var now = DateTime(2026, 11, 9, 12);

  setUp(() {
    http = _Http();
    now = DateTime(2026, 11, 9, 12);
    adapter = OpenFoodFactsAdapter(
      http: http,
      userAgent: 'EyeCon/test (x)',
      limiter: QueryRateLimiter(clock: () => now),
    );
  });

  Future<ProductInfoResult> parse(String body, {int status = 200}) {
    http.response = ProductHttpResponse(status, body);

    return adapter.lookup('8690000000011');
  }

  group('allergen and trace fields', () {
    test('unknown tag is kept normalized and spoken as "diğer"', () async {
      final r =
          await parse(
                _body(
                  '{"product_name":"X","allergens_tags":["en:Kiwi","en:milk"]}',
                ),
              )
              as ProductFound;

      expect(r.allergenTags, ['en:kiwi', 'en:milk']);
      expect(productSpeech(r), contains('diğer: en:kiwi'));
      expect(productSpeech(r), contains('süt'));
    });

    test('traces_tags present vs absent', () async {
      final withTraces =
          await parse(
                _body(
                  '{"product_name":"X","allergens_tags":["en:milk"],'
                  '"traces_tags":["en:nuts","en:soybeans"]}',
                ),
              )
              as ProductFound;
      final without =
          await parse(
                _body('{"product_name":"X","allergens_tags":["en:milk"]}'),
              )
              as ProductFound;

      expect(withTraces.traceTags, ['en:nuts', 'en:soybeans']);
      expect(without.traceTags, isEmpty);
    });

    test(
      'allergens_tags of the wrong type are treated as "no information"',
      () async {
        final r =
            await parse(
                  _body('{"product_name":"X","allergens_tags":"en:milk"}'),
                )
                as ProductFound;

        expect(r.hasAllergenInfo, isFalse);
      },
    );
  });

  group('names', () {
    test(
      'empty product_name with a filled generic_name: name stays unknown',
      () async {
        // Documents the current behaviour: generic_name is neither requested
        // (see OpenFoodFactsAdapter.fields) nor used.
        final r =
            await parse(
                  _body(
                    '{"product_name":"","generic_name":"Çikolata",'
                    '"allergens_tags":["en:milk"]}',
                  ),
                )
                as ProductFound;

        expect(r.name, isNull);
        expect(OpenFoodFactsAdapter.fields, isNot(contains('generic_name')));
        expect(productSpeech(r), startsWith('Ürün adı bilinmiyor.'));
      },
    );
  });

  group('robustness', () {
    test('unexpected extra fields are ignored', () async {
      final r =
          await parse(
                _body(
                  '{"product_name":"X","allergens_tags":["en:milk"],'
                  '"nutriments":{"fat":3},"brand_owner":42,"new_field":[1,2]}',
                ),
              )
              as ProductFound;

      expect(r.name, 'X');
      expect(r.allergenTags, ['en:milk']);
    });

    test(
      'broken JSON and wrong shapes are "other failure", never a crash',
      () async {
        for (final body in ['{', '[]', '"x"', 'null', '', '<html>']) {
          final r = await parse(body);

          expect(r, isA<ProductLookupFailure>(), reason: body);
          expect(
            (r as ProductLookupFailure).reason,
            ProductLookupFailureReason.badResponse,
            reason: body,
          );
        }
      },
    );

    test('status 1 without a product object is not found', () async {
      expect(await parse('{"status":1}'), isA<ProductNotFound>());
    });

    test('HTTP 500/502/504 are serviceUnavailable; 429 rateLimited', () async {
      for (final code in [500, 502, 504]) {
        final r = await parse('', status: code) as ProductLookupFailure;

        expect(r.reason, ProductLookupFailureReason.serviceUnavailable);
      }

      expect(
        ((await parse('', status: 429)) as ProductLookupFailure).reason,
        ProductLookupFailureReason.rateLimited,
      );
    });

    test('timeout and socket errors', () async {
      http.response = TimeoutException('slow');
      expect(
        ((await adapter.lookup('8690000000011')) as ProductLookupFailure)
            .reason,
        ProductLookupFailureReason.timeout,
      );

      http.response = const SocketException('down');
      expect(
        await adapter.lookup('8690000000011'),
        isA<ProductNetworkUnavailable>(),
      );
    });
  });

  group('no "contains no allergens" claim, on fixture results', () {
    test('every fixture x profile: speech and card are clean', () async {
      final fixtures = <String>[
        _body('{"product_name":"A","allergens_tags":["en:milk","en:gluten"]}'),
        _body('{"product_name":"B","allergens_tags":[]}'),
        _body('{"product_name":"C"}'),
        _body('{"product_name":"D","allergens_tags":["en:kiwi"]}'),
        _body('{"product_name":"E","traces_tags":["en:nuts"]}'),
        _body('{"product_name":"","generic_name":"F"}'),
        '{"status":0}',
        '{',
      ];
      final profiles = <List<String>>[
        const [],
        const ['en:milk'],
        const ['en:eggs'],
        const ['en:nuts', 'en:gluten'],
      ];

      for (final body in fixtures) {
        final result = await parse(body);

        for (final profile in profiles) {
          final spoken = productSpeech(result, allergenProfile: profile);
          final card = productCardLines(result, allergenProfile: profile);

          expect(_forbidden.hasMatch(spoken), isFalse, reason: spoken);
          expect(_forbidden.hasMatch(card.join(' ')), isFalse, reason: '$card');
          expect(card.last, kProductCardDisclaimer);
        }
      }
    });

    test('rate-limited, no-network and failure texts are clean too', () {
      for (final r in <ProductInfoResult>[
        const ProductNetworkUnavailable(),
        const ProductNotFound(),
        for (final reason in ProductLookupFailureReason.values)
          ProductLookupFailure(reason),
      ]) {
        expect(_forbidden.hasMatch(productSpeech(r)), isFalse);
      }
    });
  });

  group('cache TTL with a fake clock', () {
    test('found 30 days, not found 1 day, then a new query', () async {
      var t = DateTime(2026, 1, 1);
      final cache = InMemoryProductCache();
      final cached = CachedProductInfo(
        source: adapter,
        cache: cache,
        clock: () => t,
      );

      http.response = const ProductHttpResponse(
        200,
        '{"status":1,"product":{"product_name":"X"}}',
      );
      await cached.lookup('8690000000011');
      t = t.add(const Duration(days: 29, hours: 23));
      await cached.lookup('8690000000011');
      expect(http.calls, 1);
      t = t.add(const Duration(hours: 2));
      await cached.lookup('8690000000011');
      expect(http.calls, 2, reason: '30 days passed');

      http.response = const ProductHttpResponse(200, '{"status":0}');
      await cached.lookup('8690000000028');
      t = t.add(const Duration(hours: 23));
      await cached.lookup('8690000000028');
      expect(http.calls, 3);
      t = t.add(const Duration(hours: 2));
      await cached.lookup('8690000000028');
      expect(http.calls, 4, reason: '1 day passed');
    });

    test('limit reached: no network call and an appropriate result', () async {
      http.response = const ProductHttpResponse(
        200,
        '{"status":1,"product":{"product_name":"X"}}',
      );

      for (var i = 0; i < 10; i++) {
        await adapter.lookup('869000000${i.toString().padLeft(4, '0')}');
      }

      final before = http.calls;
      final blocked = await adapter.lookup('8690009999');

      expect(http.calls, before);
      expect(
        (blocked as ProductLookupFailure).reason,
        ProductLookupFailureReason.rateLimited,
      );
      expect(
        productSpeech(blocked),
        'Çok sık sorgulandı, biraz sonra tekrar deneyin.',
      );
    });
  });

  group('the barcode number stays out of logs and diagnostics', () {
    test(
      'metrics log lines, diagnostics log and export carry no number',
      () async {
        const number = '8690000000011';
        final lines = <String>[];
        final tts = FakeTts();
        final frames = FakeFrameSource();

        frames.onRequestCapture = () =>
            frames.controller.add(frameAt(1, DateTime.now()));

        final settings = InMemorySettingsRepository();

        await settings.save(const UserSettings(productLookupEnabled: true));

        final container = ProviderContainer(
          overrides: [
            metricsLogProvider.overrideWithValue(lines.add),
            barcodeReaderProvider.overrideWithValue(
              FakeBarcodeReader()
                ..result = const [
                  BarcodeResult(value: number, format: 'ean13'),
                ],
            ),
            recognitionRepositoryProvider.overrideWithValue(
              InMemoryRecognitionRepository(),
            ),
            eventLogRepositoryProvider.overrideWithValue(
              InMemoryEventLogRepository(),
            ),
            settingsRepositoryProvider.overrideWithValue(settings),
            frameSourceProvider.overrideWithValue(frames),
            textReaderProvider.overrideWithValue(FakeTextReader()),
            ttsProvider.overrideWithValue(tts),
            productInfoPortProvider.overrideWithValue(_NotFoundPort()),
            productLookupConfiguredProvider.overrideWithValue(true),
          ],
        );
        addTearDown(container.dispose);

        container.read(userSettingsControllerProvider);
        await pumpEventQueue();

        final log = DiagnosticsLog(clock: DateTime.now);
        final collector = DiagnosticsCollector(log: log);

        await container.read(textReadingControllerProvider.notifier).readText();

        for (var i = 0; i < 8; i++) {
          await pumpEventQueue();
          tts.finishCurrent();
        }

        final snapshot = DiagnosticsSnapshot(
          barcodeScanStats: collector.barcodeScanStats,
          barcodeScansFound: collector.barcodeScansFound,
          productOutcomes: Map.of(collector.productOutcomes),
          productCacheHits: collector.productCacheHits,
        );

        expect(snapshot.productOutcome(ProductLookupOutcome.notFound), 1);
        expect(lines.join('\n'), isNot(contains(number)));
        expect(log.export(), isNot(contains(number)));
        expect(snapshot.export(), isNot(contains(number)));

        await collector.dispose();
      },
    );
  });
}

class _NotFoundPort implements ProductInfoPort {
  @override
  Future<ProductInfoResult> lookup(String barcode) async =>
      const ProductNotFound();
}
