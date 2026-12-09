import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/product/open_food_facts_adapter.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/frame_quality_port.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';
import 'package:mobile_app/domain/services/allergen_text_scan.dart';
import 'package:mobile_app/domain/services/frame_quality.dart';
import 'package:mobile_app/domain/services/scan_guidance.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

/// State machine of the barcode + ingredients flow, on a FAKE clock: every
/// frame request moves the clock one second, so a 40 s session runs in
/// milliseconds. Product answers come from the recorded Open Food Facts
/// fixtures (test/fixtures/off).
const _good = FrameQuality(blurScore: 3000, meanBrightness: 150, glareRatio: 0);
const _dark = FrameQuality(blurScore: 5, meanBrightness: 10, glareRatio: 0);
const _barcode = BarcodeResult(value: '8690000000001', format: 'ean13');

class _Quality implements FrameQualityPort {
  FrameQuality quality = _good;

  @override
  Future<FrameQualityMeasure?> measure(Uint8List jpeg) async =>
      FrameQualityMeasure(quality, 1);
}

class _Barcodes extends FakeBarcodeReader {
  int? hitOn;

  @override
  Future<List<BarcodeResult>> read(Uint8List jpegBytes) async {
    await super.read(jpegBytes);

    return calls == hitOn ? const [_barcode] : const [];
  }
}

class _FixtureHttp implements ProductHttpClient {
  final int status;
  final String body;

  _FixtureHttp(this.status, this.body);

  @override
  Future<ProductHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async => ProductHttpResponse(status, body);
}

class _Port implements ProductInfoPort {
  Future<ProductInfoResult> Function(String) handler = (_) async =>
      const ProductNotFound();
  int asked = 0;

  @override
  Future<ProductInfoResult> lookup(String barcode) {
    asked++;

    return handler(barcode);
  }
}

Future<ProductInfoResult> Function(String) _fixture(String name, int status) {
  final body = File('test/fixtures/off/$name.json').readAsStringSync();

  return (code) => OpenFoodFactsAdapter(
    http: _FixtureHttp(status, body),
    userAgent: 'EyeCon/test (x)',
  ).lookup('12345678');
}

const _notFoundPrompt =
    "Ürün Open Food Facts'te bulunamadı. Şimdi içindekiler kısmına bakacağız. "
    'Ürünün içindekiler yazısını kameraya gösterin.';
const _unavailablePrompt =
    'Ürün bilgisi alınamadı. Şimdi içindekiler kısmına bakacağız. '
    'Ürünün içindekiler yazısını kameraya gösterin.';

void main() {
  late FakeFrameSource frames;
  late FakeTextReader text;
  late FakeTts tts;
  late _Barcodes barcodes;
  late _Port port;
  late _Quality quality;
  late FakeModePort modePort;
  late InMemorySettingsRepository settings;
  late ProviderContainer container;
  late Duration now;
  late int requests;
  void Function(int request)? onRequest;
  bool Function(int request)? skipFrameAt;

  Future<void> make({
    bool lookupOn = true,
    List<String> profile = const [],
    bool device = false,
  }) async {
    settings = InMemorySettingsRepository();
    await settings.save(
      UserSettings(productLookupEnabled: lookupOn, allergenProfile: profile),
    );
    frames = FakeFrameSource();
    frames.onRequestCapture = () {
      requests++;
      now += const Duration(seconds: 1);
      onRequest?.call(requests);
      if (!(skipFrameAt?.call(requests) ?? false)) {
        frames.controller.add(frameAt(requests, DateTime.now()));
      }
    };
    container = makeContainer(
      overrides: [
        metricsLogProvider.overrideWithValue((_) {}),
        barcodeReaderProvider.overrideWithValue(barcodes),
        eventLogRepositoryProvider.overrideWithValue(
          InMemoryEventLogRepository(),
        ),
        recognitionRepositoryProvider.overrideWithValue(
          InMemoryRecognitionRepository(),
        ),
        settingsRepositoryProvider.overrideWithValue(settings),
        frameSourceProvider.overrideWithValue(frames),
        textReaderProvider.overrideWithValue(text),
        ttsProvider.overrideWithValue(tts),
        frameQualityProvider.overrideWithValue(quality),
        productInfoPortProvider.overrideWithValue(port),
        productLookupConfiguredProvider.overrideWithValue(true),
        if (device) ...[
          appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
          modePortProvider.overrideWithValue(modePort),
        ],
      ],
    );
    container.read(userSettingsControllerProvider);
    await pumpEventQueue();
  }

  TextReadingController controller() =>
      container.read(textReadingControllerProvider.notifier);
  TextReadingState current() => container.read(textReadingControllerProvider);

  Future<void> drain() async {
    for (var i = 0; i < 12; i++) {
      await pumpEventQueue();
      tts.finishCurrent();
    }
    await pumpEventQueue();
  }

  Future<void> run() async {
    await controller().readText();
    await drain();
  }

  setUp(() {
    now = Duration.zero;
    requests = 0;
    onRequest = null;
    skipFrameAt = null;
    text = FakeTextReader();
    tts = FakeTts();
    barcodes = _Barcodes();
    port = _Port();
    quality = _Quality();
    modePort = FakeModePort();
    TextReadingController.sessionClock = () => now;
    TextReadingController.ingredientsSpacing = const Duration(milliseconds: 1);
    TextReadingController.frameTimeout = const Duration(milliseconds: 200);
    TextReadingController.barcodePolicy = const BarcodeScanPolicy(
      guided: true,
      spacing: Duration(milliseconds: 1),
      budget: Duration(seconds: 15),
    );
  });

  tearDown(() {
    TextReadingController.sessionClock = null;
    TextReadingController.ingredientsSpacing = const Duration(
      milliseconds: 600,
    );
    TextReadingController.ingredientsBudget = const Duration(seconds: 20);
    TextReadingController.sessionCap = const Duration(seconds: 40);
    TextReadingController.lookupTimeout = const Duration(seconds: 5);
    TextReadingController.frameTimeout = kTextCaptureTimeout;
    TextReadingController.barcodePolicy = BarcodeScanPolicy.single;
  });

  group('barcode not found', () {
    test('15 s over: said AND shown ONCE, the session ENDS', () async {
      await make();

      await run();

      expect(tts.spoken.where((s) => s == kScanNotFoundSpeech), hasLength(1));
      expect(
        tts.spoken.last,
        kScanNotFoundSpeech,
        reason: 'no hint is spoken after the end sentence',
      );
      expect(current().message, kScanNotFoundSpeech);
      expect(current().isBusy, isFalse);
      expect(controller().sessionActive, isFalse);
      expect(port.asked, 0, reason: 'nothing to look up');
      expect(text.calls, 0, reason: 'no OCR of the last frame');
      expect(now, lessThanOrEqualTo(const Duration(seconds: 17)));
    });
  });

  group('lookup answers (recorded Open Food Facts fixtures)', () {
    setUp(() => barcodes.hitOn = 2);

    test(
      'true notFound -> its own sentence, then the ingredients scan',
      () async {
        port.handler = _fixture('not_found_99999999999999', 404);
        text.result = 'İçindekiler: şeker, süt tozu, kakao';
        await make(profile: const ['en:milk']);

        await run();

        expect(tts.spoken[0], 'Barkod okundu, ürün aranıyor.');
        expect(tts.spoken[1], _notFoundPrompt);
        expect(tts.spoken[2], startsWith('Dikkat: metinde süt geçiyor.'));
        expect(current().allergenNote, tts.spoken[2]);
        expect(current().text, contains('süt tozu'));
      },
    );

    test(
      'found, allergens_tags empty (cola) -> ingredients, NOT "not found"',
      () async {
        port.handler = _fixture('cola_no_allergens_5449000000996', 200);
        text.result = 'İçindekiler: su, şeker, aroma verici';
        await make();

        await run();

        expect(tts.spoken[1], _unavailablePrompt);
        expect(tts.spoken.join(' '), isNot(contains("Open Food Facts'te")));
        expect(text.calls, greaterThan(0));
      },
    );

    test(
      'found with allergens (Nutella) -> the result, no ingredients scan',
      () async {
        port.handler = _fixture('nutella_3017620422003', 200);
        await make(profile: const ['en:milk']);

        await run();

        expect(tts.spoken, hasLength(2));
        expect(tts.spoken[1], contains('Dikkat: süt var.'));
        expect(text.calls, 0);
        expect(controller().sessionActive, isFalse);
      },
    );

    test(
      'Open Food Facts path, NO match with the allergies: not a guarantee, check the label',
      () async {
        port.handler = _fixture('nutella_3017620422003', 200);
        await make(profile: const ['en:eggs']);

        await run();

        final said = tts.spoken[1];

        expect(said, contains('bu bir garanti değildir'));
        expect(said, contains('etiketi kontrol edin'));
        expect(said, isNot(startsWith('Dikkat')));
        expect(
          RegExp('guvenli|icermiyor|alerjen yok').hasMatch(foldTurkish(said)),
          isFalse,
          reason: said,
        );
        expect(text.calls, 0);
      },
    );

    test('timeout -> "Ürün bilgisi alınamadı" prompt', () async {
      TextReadingController.lookupTimeout = const Duration(milliseconds: 30);
      port.handler = (_) => Completer<ProductInfoResult>().future;
      text.result = 'İçindekiler: şeker';
      await make();

      await run();

      expect(tts.spoken[1], _unavailablePrompt);
    });

    test('no network -> "Ürün bilgisi alınamadı" prompt', () async {
      port.handler = (_) async => const ProductNetworkUnavailable();
      text.result = 'İçindekiler: şeker';
      await make();

      await run();

      expect(tts.spoken[1], _unavailablePrompt);
    });

    test('lookup disabled -> prompt first, no "searching" sentence', () async {
      text.result = 'İçindekiler: şeker';
      await make(lookupOn: false);

      await run();

      expect(port.asked, 0);
      expect(tts.spoken.first, _unavailablePrompt);
    });

    test(
      'found without allergens but OFF text names one (Turkish text) -> result, no scan',
      () async {
        port.handler = (_) async => const ProductFound(
          barcode: '8690000000001',
          name: 'Bisküvi',
          ingredientsText:
              'Buğday unu, şeker, süt tozu. Eser miktarda fındık içerebilir.',
        );
        await make(profile: const ['en:milk', 'en:nuts']);

        await run();

        expect(
          tts.spoken.last,
          startsWith('Bisküvi. Dikkat: metinde süt geçiyor.'),
        );
        expect(tts.spoken.last, contains('izi içerebilir'));
        expect(text.calls, 0);
      },
    );

    test(
      'found, empty allergens, OFF text without a hit -> label scan',
      () async {
        port.handler = (_) async => const ProductFound(
          barcode: '8690000000001',
          name: 'Su',
          ingredientsText: 'Su, tuz',
        );
        text.result = 'İçindekiler: su, tuz';
        await make(profile: const ['en:milk']);

        await run();

        expect(tts.spoken[1], _unavailablePrompt);
        expect(text.calls, greaterThan(0));
      },
    );
  });

  group('ingredients reading', () {
    setUp(() => barcodes.hitOn = 1);

    Future<void> noLookup(String ocr, {List<String> profile = const []}) async {
      text.result = ocr;
      await make(lookupOn: false, profile: profile);
      await run();
    }

    test('no text at all: said AND shown once, the session ENDS', () async {
      await noLookup('', profile: const ['en:milk']);

      expect(
        tts.spoken.where((s) => s == kIngredientsNotFoundSpeech),
        hasLength(1),
      );
      expect(current().message, kIngredientsNotFoundSpeech);
      expect(current().isBusy, isFalse);
      expect(controller().sessionActive, isFalse);
      // 20 s suggested time, one frame a second.
      expect(requests, inInclusiveRange(20, 23));
    });

    test('heading found: stops at once (one frame)', () async {
      await noLookup('İçindekiler: şeker, tuz');

      expect(requests, 2, reason: 'barcode frame + one ingredients frame');
    });

    test('40 letters without a heading are enough too', () async {
      await noLookup(
        'şeker bitkisel yağ nişasta kakao tuz vanilin aroma verici',
      );

      expect(requests, 2);
    });

    test(
      'a little text, no heading: scans to the end, then NO comparison',
      () async {
        await noLookup('Kakao tuz', profile: const ['en:milk']);

        expect(tts.spoken.last, kAllergenIncompleteSpeech);
        expect(current().allergenNote, kAllergenIncompleteSpeech);
        expect(requests, greaterThan(15));
      },
    );

    test('match is spoken AND in the state (own line)', () async {
      await noLookup(
        'İçindekiler: şeker, süt tozu, fındık',
        profile: const ['en:milk', 'en:nuts'],
      );

      // Spoken with the SHORT labels, shown with the long ones.
      expect(tts.spoken.last, startsWith('Dikkat: metinde '));
      expect(tts.spoken.last, contains('kabuklu yemiş'));
      expect(tts.spoken.last, isNot(contains('sert kabuklu yemişler')));
      expect(current().allergenNote, contains('sert kabuklu yemişler'));
      expect(current().allergenNote, startsWith('Dikkat: metinde '));
    });

    test('whole session capped at 40 s of scanning', () async {
      TextReadingController.sessionCap = const Duration(seconds: 25);
      barcodes.hitOn = 14;
      await noLookup('');

      // 14 s barcode, then at most the 11 s that are left of the cap.
      expect(now, lessThanOrEqualTo(const Duration(seconds: 27)));
    });

    test('hints: a dark scene is spoken a limited number of times', () async {
      quality.quality = _dark;
      // The sentences are spoken while the scan runs (as on the phone).
      onRequest = (_) => tts.finishCurrent();
      await noLookup('');

      final dark = tts.spoken.where((s) => s == kScanHintTexts[ScanHint.dark]);

      expect(dark.length, inInclusiveRange(1, 4));
      expect(
        tts.spoken.where((s) => s == kIngredientsNotFoundSpeech),
        hasLength(1),
      );
    });

    test('"closer" hint is given when only a little text is read', () async {
      onRequest = (_) => tts.finishCurrent();
      await noLookup('Kakao tuz');

      expect(tts.spoken, contains(kScanHintTexts[ScanHint.closer]));
    });
  });

  group('cancel (second double press)', () {
    test(
      'during the barcode scan: silent, state reset, hold released',
      () async {
        await make();
        onRequest = (n) {
          if (n == 3) controller().cancelSession();
        };

        await run();

        expect(tts.spoken, isEmpty);
        expect(current().phase, TextReadingPhase.idle);
        expect(controller().sessionActive, isFalse);
        expect(container.read(announcementHoldProvider).active, isFalse);
        expect(requests, lessThanOrEqualTo(4));
      },
    );

    test('during the ingredients scan: nothing new is spoken', () async {
      barcodes.hitOn = 1;
      text.result = 'Kakao';
      await make(lookupOn: false);

      var spokenAtCancel = -1;

      onRequest = (n) {
        if (n == 5) {
          spokenAtCancel = tts.spoken.length;
          controller().cancelSession();
        }
      };

      await run();

      expect(spokenAtCancel, greaterThanOrEqualTo(0));
      expect(tts.spoken.length, spokenAtCancel);
      expect(current().phase, TextReadingPhase.idle);
      expect(current().allergenNote, isNull);
      expect(container.read(announcementHoldProvider).active, isFalse);
    });

    test('during the lookup: the answer is not spoken', () async {
      barcodes.hitOn = 1;
      final gate = Completer<ProductInfoResult>();

      port.handler = (_) => gate.future;
      await make();

      final reading = controller().readText();

      await pumpEventQueue();
      controller().cancelSession();
      gate.complete(
        const ProductFound(
          barcode: '8690000000001',
          name: 'Ürün',
          allergenTags: ['en:milk'],
        ),
      );
      await reading;
      await drain();

      expect(tts.spoken.where((s) => s.contains('Alerjen')), isEmpty);
      expect(current().phase, TextReadingPhase.idle);
    });

    test('a new session can start right after a cancel', () async {
      await make();
      onRequest = (n) {
        if (n == 2) controller().cancelSession();
      };
      await run();
      onRequest = null;
      barcodes.hitOn = barcodes.calls + 1;
      port.handler = (_) async => const ProductFound(
        barcode: '8690000000001',
        name: 'Ürün',
        allergenTags: ['en:milk'],
      );

      await run();

      expect(tts.spoken.last, contains('Alerjen: süt'));
    });
  });

  group('glasses disconnect mid-scan', () {
    ModeState gone() => const ModeState(power: PowerState.grace);

    test('barcode phase: cancelled at once, one sentence, no OCR', () async {
      await make(device: true);
      skipFrameAt = (n) => n == 3;
      onRequest = (n) {
        if (n == 3) modePort.emit(gone());
      };

      await run();

      expect(tts.spoken, [TextReadingController.glassesLostSpeech]);
      expect(current().message, TextReadingController.glassesLostSpeech);
      expect(text.calls, 0, reason: 'the stale frame is NOT read');
      expect(barcodes.calls, 2);
      expect(controller().sessionActive, isFalse);
      expect(container.read(announcementHoldProvider).active, isFalse);
    });

    test('ingredients phase: no OCR after the disconnect', () async {
      barcodes.hitOn = 1;
      text.result = 'Kakao';
      await make(lookupOn: false, device: true);
      skipFrameAt = (n) => n == 4;
      onRequest = (n) {
        if (n == 4) modePort.emit(gone());
      };

      await run();

      expect(tts.spoken.last, TextReadingController.glassesLostSpeech);
      expect(text.calls, 2, reason: 'frames 2 and 3 only');
      expect(current().allergenNote, isNull);
    });
  });

  group('spam', () {
    test('each not-found sentence is said once per session', () async {
      await make();
      await run();

      expect(tts.spoken.where((s) => s == kScanNotFoundSpeech), hasLength(1));

      barcodes.hitOn = barcodes.calls + 1;
      await make(lookupOn: false);
      await run();

      expect(
        tts.spoken.where((s) => s == kIngredientsNotFoundSpeech),
        hasLength(1),
      );
    });
  });

  group('banned words', () {
    test('no sentence of the flow says safe / free of / no allergen', () async {
      final banned = RegExp('guvenli|icermiyor|alerjen yok');
      final said = <String>[];

      for (final ocr in [
        '',
        'Kakao',
        'İçindekiler: su, tuz',
        'İçindekiler: süt',
      ]) {
        barcodes = _Barcodes()..hitOn = 1;
        text = FakeTextReader()..result = ocr;
        tts = FakeTts();
        now = Duration.zero;
        requests = 0;
        await make(lookupOn: false, profile: const ['en:milk']);
        await run();
        said.addAll(tts.spoken);
        said.add(current().message ?? '');
        said.add(current().allergenNote ?? '');
      }

      said.addAll([
        kScanNotFoundSpeech,
        kIngredientsNotFoundSpeech,
        _notFoundPrompt,
        _unavailablePrompt,
        TextReadingController.glassesLostSpeech,
        ...kScanHintTexts.values,
      ]);

      expect(said.where((s) => s.isNotEmpty), isNotEmpty);

      for (final s in said) {
        expect(banned.hasMatch(foldTurkish(s)), isFalse, reason: s);
      }
    });
  });
}
