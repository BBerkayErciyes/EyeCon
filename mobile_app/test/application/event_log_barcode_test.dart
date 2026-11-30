import 'dart:async';
import 'dart:convert';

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
  Completer<ProductInfoResult>? gate;
  ProductInfoResult result = const ProductNotFound();

  @override
  Future<ProductInfoResult> lookup(String barcode) =>
      gate?.future ?? Future.value(result);
}

/// The barcode number must not appear in the EventLog payload in any form:
/// whole, truncated or as a long fragment. It stays in the RecognitionRecord.
void main() {
  // 70 digits: longer than the old 64 character truncation.
  final longNumber = List.generate(70, (i) => (i % 9) + 1).join();
  const ean = '8690504010123';

  late FakeTts tts;
  late _Port port;
  late InMemoryEventLogRepository eventLog;
  late InMemoryRecognitionRepository recognitions;
  late ProviderContainer container;

  Future<void> run(
    String number, {
    bool lookupOn = false,
    String format = 'ean13',
  }) async {
    final frames = FakeFrameSource();

    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));

    final settings = InMemorySettingsRepository();

    await settings.save(UserSettings(productLookupEnabled: lookupOn));

    container = ProviderContainer(
      overrides: [
        metricsLogProvider.overrideWithValue((_) {}),
        barcodeReaderProvider.overrideWithValue(
          FakeBarcodeReader()
            ..result = [BarcodeResult(value: number, format: format)],
        ),
        eventLogRepositoryProvider.overrideWithValue(eventLog),
        recognitionRepositoryProvider.overrideWithValue(recognitions),
        settingsRepositoryProvider.overrideWithValue(settings),
        frameSourceProvider.overrideWithValue(frames),
        textReaderProvider.overrideWithValue(FakeTextReader()),
        ttsProvider.overrideWithValue(tts),
        productInfoPortProvider.overrideWithValue(port),
        productLookupConfiguredProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);
    container.read(userSettingsControllerProvider);
    await pumpEventQueue();

    await container.read(textReadingControllerProvider.notifier).readText();

    for (var i = 0; i < 8; i++) {
      await pumpEventQueue();
      tts.finishCurrent();
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await pumpEventQueue();
  }

  Map<String, Object?> barcodeEvent() =>
      eventLog.entries.singleWhere((e) => e.type == EventType.barcode).payload;

  void expectNumberAbsent(String number) {
    final text = jsonEncode(barcodeEvent());

    expect(text, isNot(contains(number)), reason: 'whole number');
    expect(text, isNot(contains(number.substring(0, 6))), reason: 'prefix');
    expect(
      text,
      isNot(contains(number.substring(number.length - 6))),
      reason: 'suffix',
    );
    expect(barcodeEvent().containsKey('value'), isFalse);
  }

  setUp(() {
    tts = FakeTts();
    port = _Port();
    eventLog = InMemoryEventLogRepository();
    recognitions = InMemoryRecognitionRepository();
  });

  tearDown(
    () => TextReadingController.lookupTimeout = const Duration(seconds: 5),
  );

  test('lookup off: kind, format, length and "disabled" only', () async {
    await run(ean);

    expect(barcodeEvent(), {
      'kind': 'barcode',
      'format': 'ean13',
      'length': 13,
      'lookup': 'disabled',
    });
    expectNumberAbsent(ean);
  });

  test('a 70 digit value is not written, not even truncated', () async {
    await run(longNumber);

    expect(barcodeEvent()['length'], 70);
    expectNumberAbsent(longNumber);
  });

  test('QR code content is not written either', () async {
    await run('https://eyecon.test/secret-path', format: 'qrCode');

    expect(jsonEncode(barcodeEvent()), isNot(contains('secret-path')));
    expect(barcodeEvent()['lookup'], 'disabled');
  });

  test('lookup outcome classes are recorded, never the number', () async {
    port.result = const ProductFound(barcode: ean, name: 'X');
    await run(ean, lookupOn: true);

    expect(barcodeEvent()['lookup'], 'found');
    expectNumberAbsent(ean);
  });

  test('not found / no network classes', () async {
    port.result = const ProductNotFound();
    await run(ean, lookupOn: true);
    expect(barcodeEvent()['lookup'], 'notFound');

    eventLog = InMemoryEventLogRepository();
    port.result = const ProductNetworkUnavailable();
    await run(ean, lookupOn: true);
    expect(barcodeEvent()['lookup'], 'networkUnavailable');
    expectNumberAbsent(ean);
  });

  test('timeout class', () async {
    TextReadingController.lookupTimeout = const Duration(milliseconds: 20);
    port.gate = Completer<ProductInfoResult>();
    await run(ean, lookupOn: true);

    expect(barcodeEvent()['lookup'], 'timeout');
    expectNumberAbsent(ean);
  });

  test(
    'the RecognitionRecord keeps the number (Son sonuç / Tekrar oku)',
    () async {
      await run(ean);

      final records = await recognitions.recent();

      expect(records.single.payload['value'], ean);
      expect(records.single.kind, RecognitionKind.barcode);
    },
  );
}
