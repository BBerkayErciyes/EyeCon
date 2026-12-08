import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

// Fixture texts are invented and generic.

const _later =
    'Okunan son kullanma tarihi 12 Mayıs 2027. '
    'Okuma hatası olabilir; etiketi kontrol edin.';

final RegExp _noClaim = RegExp(
  'güvenli|geçmemiş|sorun yok|tüketilebilir',
  caseSensitive: false,
);

void main() {
  late FakeTts tts;
  late FakeBarcodeReader barcodes;
  late FakeTextReader reader;
  late ProviderContainer container;
  late List<String> logs;

  Future<void> start({List<String> profile = const []}) async {
    final settings = InMemorySettingsRepository();

    await settings.save(UserSettings(allergenProfile: profile));

    final frames = FakeFrameSource();

    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));

    container = makeContainer(
      overrides: [
        metricsLogProvider.overrideWithValue(logs.add),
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
        // Fake clock: "today" is 20 Nov 2026.
        expiryClockProvider.overrideWithValue(() => DateTime(2026, 11, 20, 10)),
      ],
    );
    container.read(userSettingsControllerProvider);
    await pumpEventQueue();
  }

  /// Reads once and lets every queued sentence finish.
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
    logs = [];
  });

  test(
    'etiketli SKT: okuma AYNEN söylenir, tarih cümlesi ARDINDAN eklenir',
    () async {
      reader.result = 'Fındıklı bisküvi\nSKT 12.05.2027';
      await start();
      await read();

      expect(tts.spoken, ['Metin: Fındıklı bisküvi SKT 12.05.2027', _later]);
    },
  );

  test(
    'tarih cümlesi okumayı KESMEZ: okuma sürerken beklemede kalır',
    () async {
      reader.result = 'Fındıklı bisküvi SKT 12.05.2027';
      await start();

      await container.read(textReadingControllerProvider.notifier).readText();
      await pumpEventQueue();

      // The reading is being spoken; the date sentence has not started and
      // nothing was stopped.
      expect(tts.spoken, ['Metin: Fındıklı bisküvi SKT 12.05.2027']);
      expect(tts.stopCount, 0);

      tts.finishCurrent();
      await pumpEventQueue();

      expect(tts.spoken.last, _later);
      expect(tts.stopCount, 0);
    },
  );

  test('tarih yok: eski davranış aynen (yalnız okuma, ek cümle yok)', () async {
    reader.result = 'Merhaba dünya';
    await start();
    await read();

    expect(tts.spoken, ['Metin: Merhaba dünya']);
    expect(logs.where((l) => l.startsWith('[EXPIRY]')), [
      predicate<String>(
        (l) => l.startsWith('[EXPIRY] sonuç=none sınıf=none süre='),
      ),
    ]);
  });

  test('metin hiç yoksa: tarih ayrıştırması çalışmaz', () async {
    reader.result = '  ';
    await start();
    await read();

    expect(tts.spoken, ['Metin bulunamadı.']);
    expect(logs.where((l) => l.startsWith('[EXPIRY]')), isEmpty);
  });

  test('geçmiş tarih: temkinli geçmiş cümlesi', () async {
    reader.result = 'Deneme EXP 01.01.2020';
    await start();
    await read();

    expect(tts.spoken, [
      'Metin: Deneme EXP 01.01.2020',
      'Okunan tarih geçmiş görünüyor. Etiketi kontrol edin.',
    ]);
  });

  test('yakın tarih (7 gün içinde)', () async {
    reader.result = 'Deneme SKT 25.11.2026';
    await start();
    await read();

    expect(tts.spoken.last, contains('Tarih yakın görünüyor.'));
  });

  test('ay-yıl biçimi: ayın son gününe göre değerlendirilir', () async {
    reader.result = 'Deneme SKT 11/26';
    await start();
    await read();

    // 30 Nov 2026 is 10 days away: not past, not "close" (> 7).
    expect(tts.spoken.last, contains('Kasım 2026'));
    expect(tts.spoken.last, isNot(contains('geçmiş')));
    expect(tts.spoken.last, isNot(contains('yakın')));
  });

  test('etiketsiz tek tarih: tür belli değil cümlesi', () async {
    reader.result = 'Deneme ürünü 12.05.2027';
    await start();
    await read();

    expect(tts.spoken.last, kUnknownText);
  });

  test('üretim tarihi expiry sayılmaz', () async {
    reader.result = 'ÜRETİM TARİHİ 01.01.2026';
    await start();
    await read();

    expect(tts.spoken.last, kUnknownText);
    expect(tts.spoken.last, isNot(contains('son kullanma tarihi 1')));
  });

  test('alerjen notu varsa sıra: okuma, alerjen, tarih', () async {
    reader.result = 'İçindekiler: şeker, SÜT tozu. SKT 12.05.2027';
    await start(profile: ['en:milk']);
    await read();

    expect(tts.spoken, hasLength(3));
    expect(tts.spoken[1], startsWith('Metinde şu alerjenlerle ilgili'));
    expect(tts.spoken[2], _later);
  });

  test('barkod bulunduysa OCR ve tarih ayrıştırması çalışmaz', () async {
    barcodes.result = const [
      BarcodeResult(value: '8690000000011', format: 'ean13'),
    ];
    reader.result = 'SKT 12.05.2027';
    await start();
    await read();

    expect(reader.calls, 0);
    expect(logs.where((l) => l.startsWith('[EXPIRY]')), isEmpty);
    expect(tts.spoken.join(' '), isNot(contains('son kullanma tarihi')));
  });

  test('günlük: yalnız sınıflar ve süre; metin, tarih, eşleşme YOK', () async {
    reader.result = 'Gizli deneme metni SKT 12.05.2027';
    await start();
    await read();

    final lines = logs.where((l) => l.startsWith('[EXPIRY]')).toList();

    expect(lines, hasLength(1));
    expect(
      lines.single,
      matches(RegExp(r'^\[EXPIRY\] sonuç=expiry sınıf=later süre=\d+$')),
    );

    final all = logs.join('\n');

    expect(all, isNot(contains('2027')));
    expect(all, isNot(contains('12.05')));
    expect(all, isNot(contains('Gizli deneme')));
  });

  test(
    'günlük sınıfları: ambiguous / unknown / production / pastDue',
    () async {
      for (final (text, line) in [
        ('01.01.2026 ve 12.05.2027', 'sonuç=ambiguous sınıf=undetermined'),
        ('Deneme 12.05.2027', 'sonuç=unknown sınıf=undetermined'),
        ('ÜRETİM 01.01.2026', 'sonuç=production sınıf=undetermined'),
        ('SKT 01.01.2020', 'sonuç=expiry sınıf=pastDue'),
      ]) {
        logs = [];
        tts = FakeTts();
        reader.result = text;
        await start();
        await read();

        expect(
          logs.firstWhere((l) => l.startsWith('[EXPIRY]')),
          contains(line),
          reason: text,
        );
      }
    },
  );

  test('hiçbir söylenen cümlede güvence yok', () async {
    for (final text in [
      'SKT 12.05.2027',
      'SKT 01.01.2020',
      'SKT 22.11.2026',
      '12.05.2027',
      '01.01.2026 ve 12.05.2027',
      'ÜRETİM 01.01.2026',
    ]) {
      tts = FakeTts();
      reader.result = text;
      await start();
      await read();

      for (final spoken in tts.spoken.skip(1)) {
        expect(_noClaim.hasMatch(spoken), isFalse, reason: spoken);
      }
    }
  });

  test('eşik ayarlanabilir: expiryWithinDays', () async {
    TextReadingController.expiryWithinDays = 30;
    addTearDown(() => TextReadingController.expiryWithinDays = 7);

    reader.result = 'SKT 12.12.2026';
    await start();
    await read();

    expect(tts.spoken.last, contains('Tarih yakın görünüyor.'));
  });
}

const kUnknownText =
    'Bir tarih okundu, ama son kullanma tarihi olduğu belli değil. '
    'Etiketi kontrol edin.';
