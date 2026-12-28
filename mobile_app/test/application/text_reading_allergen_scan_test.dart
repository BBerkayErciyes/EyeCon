import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';

import '../fakes/fakes.dart';

class _Port implements ProductInfoPort {
  @override
  Future<ProductInfoResult> lookup(String barcode) async => const ProductFound(
    barcode: '8690000000011',
    name: 'Çikolata',
    allergenTags: ['en:milk'],
  );
}

final RegExp _safeClaim = RegExp(
  'içermiyor|güvenli|güvende|alerjensiz',
  caseSensitive: false,
);

void main() {
  late FakeTts tts;
  late FakeBarcodeReader barcodes;
  late FakeTextReader reader;
  late ProviderContainer container;
  final logged = <String>[];

  Future<void> start({
    List<String> profile = const [],
    bool lookupOn = false,
  }) async {
    final settings = InMemorySettingsRepository();

    await settings.save(
      UserSettings(productLookupEnabled: lookupOn, allergenProfile: profile),
    );

    final frames = FakeFrameSource();

    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));

    container = ProviderContainer(
      overrides: [
        metricsLogProvider.overrideWithValue(logged.add),
        barcodeReaderProvider.overrideWithValue(barcodes),
        recognitionRepositoryProvider.overrideWithValue(
          InMemoryRecognitionRepository(),
        ),
        eventLogRepositoryProvider.overrideWithValue(
          InMemoryEventLogRepository(),
        ),
        settingsRepositoryProvider.overrideWithValue(settings),
        frameSourceProvider.overrideWithValue(frames),
        textReaderProvider.overrideWithValue(reader),
        ttsProvider.overrideWithValue(tts),
        productInfoPortProvider.overrideWithValue(_Port()),
        productLookupConfiguredProvider.overrideWithValue(true),
      ],
    );
    container.read(userSettingsControllerProvider);
    await pumpEventQueue();
  }

  Future<void> read() async {
    await container.read(textReadingControllerProvider.notifier).readText();

    for (var i = 0; i < 8; i++) {
      await pumpEventQueue();
      tts.finishCurrent();
    }
    await pumpEventQueue();
  }

  setUp(() {
    tts = FakeTts();
    barcodes = FakeBarcodeReader();
    reader = FakeTextReader();
    logged.clear();
  });

  tearDown(() => container.dispose());

  test('match: text first, then ONE allergen sentence', () async {
    reader.result = 'İÇİNDEKİLER: şeker, SÜT tozu';
    await start(profile: ['en:milk']);
    await read();

    expect(tts.spoken, [
      'Metin: İÇİNDEKİLER: şeker, SÜT tozu',
      'Metinde şu alerjenlerle ilgili sözcükler geçiyor: süt. '
          'Okuma hatası olabilir; etiketi kontrol edin.',
    ]);
  });

  test('allergen word in an UNSURE line is still announced', () async {
    reader.result = 'İçindekiler: şeker';
    reader.allText = 'İçindekiler: şeker SÜT tozu xqv';
    await start(profile: ['en:milk']);
    await read();

    expect(tts.spoken, [
      'Metin: İçindekiler: şeker',
      startsWith('Metinde şu alerjenlerle ilgili sözcükler geçiyor: süt.'),
      TextReadingController.partlyUnclearSpeech,
    ]);
  });

  test('only unsure lines: says so, and the allergen is announced', () async {
    reader.allText = 'SÜT tozu xqv';
    await start(profile: ['en:milk']);
    await read();

    expect(tts.spoken, [
      TextReadingController.unclearTextSpeech,
      startsWith('Metinde şu alerjenlerle ilgili sözcükler geçiyor: süt.'),
    ]);
  });

  test('unsure noise without words is not mentioned', () async {
    reader.result = 'Islak havlu';
    reader.allText = 'Islak havlu | , i';
    await start(profile: []);
    await read();

    expect(tts.spoken, ['Metin: Islak havlu']);
  });

  test('ingredient list without a match: check-it-yourself sentence', () async {
    reader.result = 'İçindekiler: şeker, tuz';
    await start(profile: ['en:milk']);
    await read();

    expect(tts.spoken, hasLength(2));
    expect(
      tts.spoken.last,
      'Seçtiğiniz alerjenler için içindekiler metninde eşleşme bulunamadı. '
      'Okuma eksik olabilir; etiketi kendiniz kontrol edin.',
    );
    expect(tts.spoken.last, isNot(matches(_safeClaim)));
  });

  test(
    'text that is not an ingredient list: nothing about allergens',
    () async {
      reader.result = 'Açılış saati 09.00';
      await start(profile: ['en:milk']);
      await read();

      expect(tts.spoken, ['Metin: Açılış saati 09.00']);
    },
  );

  test('no allergen chosen: silent', () async {
    reader.result = 'İçindekiler: süt, buğday';
    await start();
    await read();

    expect(tts.spoken, ['Metin: İçindekiler: süt, buğday']);
  });

  test('read text and the allergen list are not logged', () async {
    reader.result = 'İçindekiler: süt, fındık';
    await start(profile: ['en:milk', 'en:nuts']);
    await read();

    final all = logged.join('\n').toLowerCase();

    expect(all, isNot(contains('fındık')));
    expect(all, isNot(contains('süt')));
    expect(all, isNot(contains('en:milk')));
    expect(all, isNot(contains('alerjenlerle')));
  });

  test(
    'barcode with product data (lookup on): OFF result only, no text scan',
    () async {
      barcodes.result = const [
        BarcodeResult(value: '8690000000011', format: 'ean13'),
      ];
      reader.result = 'İçindekiler: süt';
      await start(profile: ['en:milk'], lookupOn: true);
      await read();

      expect(reader.calls, 0, reason: 'OCR is not even run');
      expect(tts.spoken.join(' '), contains('Dikkat: süt var.'));
      expect(tts.spoken.join(' '), isNot(contains('Metinde şu alerjenlerle')));
    },
  );
}
