import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/application/diagnostics/product_lookup_self_test.dart';
import 'package:mobile_app/data/product/native_product_http_client.dart';
import 'package:mobile_app/data/product/open_food_facts_adapter.dart';
import 'package:mobile_app/domain/entities/product_info.dart';

const _channel = MethodChannel('eyecon/product_lookup_http');

class _Plain implements ProductHttpClient {
  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async => const ProductHttpResponse(200, '{}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <MethodCall>[];
  Future<Object?> Function(MethodCall)? script;

  setUp(() {
    calls.clear();
    script = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);

          return script!(call);
        });
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );

  OpenFoodFactsAdapter adapter({Duration? timeout}) => OpenFoodFactsAdapter(
    http: NativeProductHttpClient(),
    userAgent: 'EyeCon/test',
    timeout: timeout ?? const Duration(seconds: 5),
    limiter: QueryRateLimiter(clock: DateTime.now),
  );

  const found =
      '{"status":1,"product":{"product_name":"Fındık Ezmesi",'
      '"allergens_tags":["en:nuts"],"traces_tags":["en:milk"]}}';

  test(
    'success: 200 answer becomes ProductFound, sent over the channel',
    () async {
      script = (_) async => {'status': 200, 'body': found, 'network': 'mobil'};

      final result = await adapter().lookup('3017620422003');

      expect(result, isA<ProductFound>());
      expect((result as ProductFound).allergenTags, ['en:nuts']);
      expect(calls.single.method, 'get');

      final args = calls.single.arguments as Map;

      expect(args['url'], contains('/api/v2/product/3017620422003'));
      expect(args['timeoutMs'], 5000);
      expect((args['headers'] as Map)['User-Agent'], 'EyeCon/test');
    },
  );

  test('404 -> not found', () async {
    script = (_) async => {'status': 404, 'body': '', 'network': 'mobil'};

    expect(await adapter().lookup('3017620422003'), isA<ProductNotFound>());
  });

  test('503 -> service unavailable (existing class)', () async {
    script = (_) async => {'status': 503, 'body': '', 'network': 'mobil'};

    final result = await adapter().lookup('3017620422003');

    expect(
      (result as ProductLookupFailure).reason,
      ProductLookupFailureReason.serviceUnavailable,
    );
  });

  test('no mobile data -> ProductNetworkUnavailable', () async {
    script = (_) async =>
        throw PlatformException(code: 'no_network', message: 'x');

    expect(
      await adapter().lookup('3017620422003'),
      isA<ProductNetworkUnavailable>(),
    );
  });

  test('native timeout -> timeout failure', () async {
    script = (_) async => throw PlatformException(code: 'timeout');

    final result = await adapter().lookup('3017620422003');

    expect(
      (result as ProductLookupFailure).reason,
      ProductLookupFailureReason.timeout,
    );
  });

  test('other native error -> other failure (bad response class)', () async {
    script = (_) async => throw PlatformException(code: 'other');

    final result = await adapter().lookup('3017620422003');

    expect(
      (result as ProductLookupFailure).reason,
      ProductLookupFailureReason.badResponse,
    );
  });

  test(
    'Dart-side deadline: timeout AND the mobile data request is released',
    () async {
      final never = Completer<Object?>();

      script = (call) =>
          call.method == 'get' ? never.future : Future.value(null);

      final result = await adapter(
        timeout: const Duration(milliseconds: 50),
      ).lookup('3017620422003');

      expect(
        (result as ProductLookupFailure).reason,
        ProductLookupFailureReason.timeout,
      );
      await pumpEventQueue();
      expect(calls.map((c) => c.method), ['get', 'cancel']);
    },
  );

  test('errors never carry the URL or the barcode', () async {
    script = (_) async => throw PlatformException(
      code: 'no_network',
      message: 'https://world.openfoodfacts.org/api/v2/product/3017620422003',
    );

    try {
      await NativeProductHttpClient().get(
        Uri.parse(
          'https://world.openfoodfacts.org/api/v2/product/3017620422003',
        ),
        headers: const {},
        timeout: const Duration(seconds: 1),
      );
      fail('should throw');
    } on SocketException catch (e) {
      expect(e.toString(), isNot(contains('3017620422003')));
      expect(e.toString(), isNot(contains('http')));
    }
  });

  group('adapter selection', () {
    final native = NativeProductHttpClient();
    final plain = _Plain();

    test('Android + glasses -> native', () {
      expect(
        selectProductHttpClient(
          android: true,
          glasses: true,
          native: native,
          fallback: plain,
        ),
        same(native),
      );
    });

    test('everything else -> existing client', () {
      for (final (android, glasses) in [
        (true, false),
        (false, true),
        (false, false),
      ]) {
        expect(
          selectProductHttpClient(
            android: android,
            glasses: glasses,
            native: native,
            fallback: plain,
          ),
          same(plain),
        );
      }
    });
  });

  group('developer self test', () {
    test(
      'reports class, status, network, tags; logs only the public barcode',
      () async {
        script = (_) async => {
          'status': 200,
          'body': found,
          'network': 'mobil',
        };

        final lines = <String>[];
        final report = await ProductLookupSelfTest(
          http: NativeProductHttpClient(),
          userAgent: 'EyeCon/test',
          log: lines.add,
        ).run();

        expect(report.result, ProductSelfTestClass.found);
        expect(report.statusCode, 200);
        expect(report.network, 'mobil');
        expect(report.productName, 'Fındık Ezmesi');
        expect(report.allergenTags, ['en:nuts']);
        expect(report.traceTags, ['en:milk']);
        expect(lines, hasLength(1));
        expect(lines.single, contains(kProductSelfTestBarcode));
      },
    );

    test('no network is shown as such, without a status', () async {
      script = (_) async => throw PlatformException(code: 'no_network');

      final report = await ProductLookupSelfTest(
        http: NativeProductHttpClient(),
        userAgent: 'EyeCon/test',
      ).run();

      expect(report.result, ProductSelfTestClass.noNetwork);
      expect(report.statusCode, isNull);
    });
  });
}
