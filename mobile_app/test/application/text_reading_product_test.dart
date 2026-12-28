import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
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

import '../fakes/fakes.dart';
import '../support/test_container.dart';

class _ScriptedPort implements ProductInfoPort {
  final List<String> asked = [];
  Completer<ProductInfoResult>? gate;
  ProductInfoResult result = const ProductNotFound();

  @override
  Future<ProductInfoResult> lookup(String barcode) {
    asked.add(barcode);

    return gate?.future ?? Future.value(result);
  }
}

void main() {
  late FakeTts tts;
  late FakeBarcodeReader barcodes;
  late _ScriptedPort port;
  late InMemorySettingsRepository settings;
  late ProviderContainer container;
  var configured = true;

  TextReadingController controller() =>
      container.read(textReadingControllerProvider.notifier);

  TextReadingState current() => container.read(textReadingControllerProvider);

  Future<void> drain() async {
    for (var i = 0; i < 8; i++) {
      await pumpEventQueue();
      tts.finishCurrent();
    }
    await pumpEventQueue();
  }

  Future<void> start({
    bool lookupOn = true,
    List<String> profile = const [],
  }) async {
    settings = InMemorySettingsRepository();
    await settings.save(
      UserSettings(productLookupEnabled: lookupOn, allergenProfile: profile),
    );

    final frames = FakeFrameSource();

    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));

    container = makeContainer(
      overrides: [
        metricsLogProvider.overrideWithValue((_) {}),
        barcodeReaderProvider.overrideWithValue(barcodes),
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
        productInfoPortProvider.overrideWithValue(port),
        productLookupConfiguredProvider.overrideWithValue(configured),
      ],
    );
    // Load the persisted settings into the controller.
    container.read(userSettingsControllerProvider);
    await pumpEventQueue();
  }

  setUp(() {
    tts = FakeTts();
    barcodes = FakeBarcodeReader()
      ..result = const [BarcodeResult(value: '8690000000011', format: 'ean13')];
    port = _ScriptedPort();
    configured = true;
  });

  tearDown(() {
    TextReadingController.lookupTimeout = const Duration(seconds: 5);
  });

  test(
    'found with allergens: quick ack, then ONE product announcement',
    () async {
      port.result = const ProductFound(
        barcode: '8690000000011',
        name: 'Çikolata',
        allergenTags: ['en:milk', 'en:gluten'],
      );
      await start();

      await controller().readText();
      await drain();

      expect(port.asked, ['8690000000011']);
      expect(tts.spoken, [
        'Barkod okundu, ürün aranıyor.',
        'Ürün: Çikolata. Alerjen: süt, gluten. Etiketi kontrol edin.',
      ]);
      expect((current().product as ProductFound).name, 'Çikolata');
      expect(current().kind, RecognitionKind.barcode);
    },
  );

  test('profile match is spoken first ("Dikkat")', () async {
    port.result = const ProductFound(
      barcode: '8690000000011',
      name: 'Çikolata',
      allergenTags: ['en:milk'],
    );
    await start(profile: ['en:milk']);

    await controller().readText();
    await drain();

    expect(tts.spoken.last, startsWith('Dikkat: süt var.'));
  });

  test('found with empty allergens', () async {
    port.result = const ProductFound(barcode: '8690000000011', name: 'Bisküvi');
    await start();

    await controller().readText();
    await drain();

    expect(
      tts.spoken.last,
      'Ürün: Bisküvi. Alerjen bilgisi bulunamadı. Etiketi kontrol edin.',
    );
  });

  test('not found', () async {
    port.result = const ProductNotFound();
    await start();

    await controller().readText();
    await drain();

    expect(tts.spoken.last, 'Ürün veritabanında yok.');
  });

  test('no network', () async {
    port.result = const ProductNetworkUnavailable();
    await start();

    await controller().readText();
    await drain();

    expect(tts.spoken.last, 'İnternet yok, ürün bilgisi alınamadı.');
  });

  test('timeout after 5 s: "Ürün bilgisi alınamadı."', () async {
    TextReadingController.lookupTimeout = const Duration(milliseconds: 30);
    port.gate = Completer<ProductInfoResult>();
    await start();

    await controller().readText();
    await drain();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await drain();

    expect(tts.spoken.last, 'Ürün bilgisi alınamadı.');
    expect(current().product, isA<ProductLookupFailure>());
  });

  test('setting off: current barcode behaviour, port never called', () async {
    await start(lookupOn: false);

    await controller().readText();
    await drain();

    expect(port.asked, isEmpty);
    expect(tts.spoken, ['Barkod: 8 6 9 0 0 0 0 0 0 0 0 1 1']);
    expect(current().product, isNull);
  });

  test(
    'not configured: current barcode behaviour, port never called',
    () async {
      configured = false;
      await start();

      await controller().readText();
      await drain();

      expect(port.asked, isEmpty);
      expect(tts.spoken, ['Barkod: 8 6 9 0 0 0 0 0 0 0 0 1 1']);
    },
  );

  test('QR code and non-numeric values are never sent', () async {
    barcodes.result = const [
      BarcodeResult(value: 'https://eyecon.test/a', format: 'qrCode'),
    ];
    await start();

    await controller().readText();
    await drain();

    expect(port.asked, isEmpty);
    expect(tts.spoken.single, 'QR kod: https://eyecon.test/a');
  });

  test('the product announcements keep the ocr: key prefix', () async {
    port.result = const ProductNotFound();
    await start();

    final keys = <String>[];

    container
        .read(announcementQueueProvider)
        .started
        .listen((e) => keys.add(e.announcement.key));

    await controller().readText();
    await drain();

    expect(keys, hasLength(2));
    expect(keys.every((k) => k.startsWith('ocr:')), isTrue);
  });

  group('rate limit and cache through the real port stack', () {
    test(
      'cache hit: the HTTP client is asked once for the same barcode',
      () async {
        final http = _CountingHttp();
        final cached = CachedProductInfo(
          source: OpenFoodFactsAdapter(
            http: http,
            userAgent: 'EyeCon/test (x)',
          ),
          cache: InMemoryProductCache(),
        );

        await cached.lookup('8690000000011');
        await cached.lookup('8690000000011');

        expect(http.calls, 1);
      },
    );

    test('11th distinct query in a minute is refused locally', () async {
      final http = _CountingHttp();
      final adapter = OpenFoodFactsAdapter(
        http: http,
        userAgent: 'EyeCon/test (x)',
      );

      ProductInfoResult? last;

      for (var i = 0; i < 11; i++) {
        last = await adapter.lookup('869000000${i.toString().padLeft(4, '0')}');
      }

      expect(http.calls, 10);
      expect(
        (last! as ProductLookupFailure).reason,
        ProductLookupFailureReason.rateLimited,
      );
    });
  });

  test('observers see the scan time and the lookup outcome', () async {
    final scans = <bool>[];
    final outcomes = <ProductLookupOutcome>[];

    barcodeScanObserver = (elapsed, found) => scans.add(found);
    productLookupObserver = outcomes.add;
    addTearDown(() {
      barcodeScanObserver = null;
      productLookupObserver = null;
    });

    port.result = const ProductFound(barcode: '8690000000011', name: 'X');
    await start();

    await controller().readText();
    await drain();

    expect(scans, [true]);
    expect(outcomes, [ProductLookupOutcome.found]);
  });

  test('timeout is observed as a timeout outcome', () async {
    final outcomes = <ProductLookupOutcome>[];

    productLookupObserver = outcomes.add;
    addTearDown(() => productLookupObserver = null);
    TextReadingController.lookupTimeout = const Duration(milliseconds: 30);
    port.gate = Completer<ProductInfoResult>();
    await start();

    await controller().readText();
    await drain();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await drain();

    expect(outcomes, [ProductLookupOutcome.timeout]);
  });

  test(
    'lookup off + allergens chosen: says the lookup is off, never "safe"',
    () async {
      await start(lookupOn: false, profile: ['en:milk']);

      await controller().readText();
      await drain();

      expect(port.asked, isEmpty);
      expect(tts.spoken, [
        'Barkod: 8 6 9 0 0 0 0 0 0 0 0 1 1 '
            'Ürün bilgisi sorgusu kapalı; alerjenleri etiketten kontrol edin.',
      ]);
      expect(
        tts.spoken.join(' '),
        isNot(matches(RegExp('içermiyor|güvenli|güvende|alerjensiz'))),
      );
    },
  );

  test('lookup not configured + allergens chosen: same note', () async {
    configured = false;
    await start(profile: ['en:gluten']);

    await controller().readText();
    await drain();

    expect(port.asked, isEmpty);
    expect(tts.spoken.single, endsWith('etiketten kontrol edin.'));
  });

  test('lookup off, no allergens chosen: unchanged (no note)', () async {
    await start(lookupOn: false);

    await controller().readText();
    await drain();

    expect(tts.spoken, ['Barkod: 8 6 9 0 0 0 0 0 0 0 0 1 1']);
  });

  test('lookup off + allergens chosen, QR code: no product note', () async {
    barcodes.result = const [BarcodeResult(value: '1234567', format: 'qrCode')];
    await start(lookupOn: false, profile: ['en:milk']);

    await controller().readText();
    await drain();

    expect(
      tts.spoken.join(' '),
      isNot(contains('Ürün bilgisi sorgusu kapalı')),
    );
  });

  group('which codes are looked up', () {
    for (final format in ['ean13', 'ean8', 'upca', 'upce']) {
      test('$format is looked up', () async {
        barcodes.result = [
          BarcodeResult(value: '8690000000011', format: format),
        ];
        await start();

        await controller().readText();
        await drain();

        expect(port.asked, ['8690000000011']);
      });
    }

    for (final format in [
      'code128',
      'code39',
      'itf',
      'codabar',
      'dataMatrix',
      'unknown',
    ]) {
      test('$format with 13 digits is spoken, not looked up', () async {
        barcodes.result = [
          BarcodeResult(value: '8690000000011', format: format),
        ];
        await start(profile: const ['en:milk']);

        await controller().readText();
        await drain();

        expect(port.asked, isEmpty);
        expect(tts.spoken, ['Barkod: 8 6 9 0 0 0 0 0 0 0 0 1 1']);
      });
    }

    test('several codes: the product code wins over a larger one', () async {
      barcodes.result = const [
        BarcodeResult(value: '12345678901234', format: 'itf'),
        BarcodeResult(value: '8690000000011', format: 'ean13'),
      ];
      await start();

      await controller().readText();
      await drain();

      expect(port.asked, ['8690000000011']);
    });
  });
}

class _CountingHttp implements ProductHttpClient {
  int calls = 0;

  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    calls++;

    return const ProductHttpResponse(
      200,
      '{"status":1,"product":{"product_name":"X"}}',
    );
  }
}
