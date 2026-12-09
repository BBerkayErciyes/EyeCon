import 'dart:async';
import 'dart:typed_data';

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
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/frame_quality_port.dart';
import 'package:mobile_app/domain/ports/torch_port.dart';
import 'package:mobile_app/domain/services/frame_quality.dart';
import 'package:mobile_app/domain/services/scan_guidance.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

const _good = FrameQuality(blurScore: 3000, meanBrightness: 150, glareRatio: 0);
const _dark = FrameQuality(blurScore: 5, meanBrightness: 10, glareRatio: 0);

const _barcode = BarcodeResult(value: '8690000000001', format: 'ean13');

class _Quality implements FrameQualityPort {
  final FrameQuality quality;

  _Quality(this.quality);

  @override
  Future<FrameQualityMeasure?> measure(Uint8List jpeg) async =>
      FrameQualityMeasure(quality, 3);
}

/// Finds a barcode on the n-th call (1-based); never when [hitOn] is null.
class _Barcodes extends FakeBarcodeReader {
  int? hitOn;

  @override
  Future<List<BarcodeResult>> read(Uint8List jpegBytes) async {
    await super.read(jpegBytes);

    return calls == hitOn ? const [_barcode] : const [];
  }
}

/// A product with allergen data: the session ends with ONE product announcement
/// (no ingredients scan), so these tests stay about the barcode scan itself.
class _KnownProduct implements ProductInfoPort {
  @override
  Future<ProductInfoResult> lookup(String barcode) async => ProductFound(
    barcode: barcode,
    name: 'Ürün',
    allergenTags: const ['en:milk'],
  );
}

const _productSpeech =
    'Ürün. Alerjen: süt. Veri topluluk kaynaklıdır, etiketi kontrol edin.';

class _TorchFrames extends FakeFrameSource implements TorchPort {
  final List<bool> torch = [];

  @override
  bool get torchSupported => true;

  @override
  Future<void> setTorch(bool on) async => torch.add(on);
}

void main() {
  late FakeFrameSource frames;
  late FakeTextReader text;
  late FakeTts tts;
  late _Barcodes barcodes;
  late int requests;
  late List<String> logs;
  late FrameQuality quality;
  late ProviderContainer container;
  late InMemorySettingsRepository settings;

  void make({FakeFrameSource? source}) {
    frames = source ?? FakeFrameSource();
    frames.onRequestCapture = () {
      requests++;
      frames.controller.add(frameAt(requests, DateTime.now()));
    };
    container = makeContainer(
      overrides: [
        metricsLogProvider.overrideWithValue(logs.add),
        barcodeReaderProvider.overrideWithValue(barcodes),
        eventLogRepositoryProvider.overrideWithValue(
          InMemoryEventLogRepository(),
        ),
        recognitionRepositoryProvider.overrideWithValue(
          InMemoryRecognitionRepository(),
        ),
        frameSourceProvider.overrideWithValue(frames),
        textReaderProvider.overrideWithValue(text),
        ttsProvider.overrideWithValue(tts),
        frameQualityProvider.overrideWithValue(_Quality(quality)),
        settingsRepositoryProvider.overrideWithValue(settings),
        productInfoPortProvider.overrideWithValue(_KnownProduct()),
        productLookupConfiguredProvider.overrideWithValue(true),
      ],
    );
    container.read(userSettingsControllerProvider);
  }

  /// Speaks every queued sentence to its end.
  Future<void> drain() async {
    for (var i = 0; i < 8; i++) {
      await pumpEventQueue();
      tts.finishCurrent();
    }
    await pumpEventQueue();
  }

  TextReadingController controller() =>
      container.read(textReadingControllerProvider.notifier);

  setUp(() async {
    settings = InMemorySettingsRepository();
    await settings.save(const UserSettings(productLookupEnabled: true));
    requests = 0;
    logs = [];
    quality = _good;
    text = FakeTextReader()..result = 'Etiket yazısı';
    tts = FakeTts();
    barcodes = _Barcodes();
    TextReadingController.barcodePolicy = const BarcodeScanPolicy(
      guided: true,
      spacing: Duration(milliseconds: 5),
      budget: Duration(milliseconds: 600),
    );
  });

  tearDown(() {
    TextReadingController.barcodePolicy = BarcodeScanPolicy.single;
    barcodeSessionObserver = null;
    barcodeScanObserver = null;
  });

  test('the app default is the guided policy, tests run single-frame', () {
    expect(BarcodeScanPolicy.guidedScan.guided, isTrue);
    expect(BarcodeScanPolicy.guidedScan.budget, const Duration(seconds: 15));
    expect(BarcodeScanPolicy.single.guided, isFalse);
    expect(const BarcodeScanPolicy().guided, isFalse);
  });

  test(
    'found on the 3rd frame: only the barcode is read, OCR never runs',
    () async {
      barcodes.hitOn = 3;
      make();

      await controller().readText();
      await pumpEventQueue();

      expect(barcodes.calls, 3);
      expect(requests, 3);
      await drain();

      expect(text.calls, 0);
      expect(tts.spoken, ['Barkod okundu, ürün aranıyor.', _productSpeech]);
      expect(
        container.read(textReadingControllerProvider).kind.toString(),
        contains('barcode'),
      );
    },
  );

  test(
    'the session reaches the developer observer with a frame table',
    () async {
      BarcodeSession? seen;

      barcodeSessionObserver = (s) => seen = s;
      barcodes.hitOn = 3;
      make();

      await controller().readText();

      expect(seen, isNotNull);
      expect(seen!.found, isTrue);
      expect(seen!.attempts, 3);
      expect(seen!.frames, hasLength(3));
      expect(seen!.frames.first.kind, 'ok');
      expect(seen!.frames.last.result, 'bulundu');
    },
  );

  test(
    'budget spent: the not-found sentence is spoken AND shown, the session ENDS (no OCR)',
    () async {
      make();

      await controller().readText();
      await drain();

      final state = container.read(textReadingControllerProvider);

      expect(barcodes.calls, greaterThan(1));
      expect(text.calls, 0, reason: 'no OCR of the last frame any more');
      expect(tts.spoken, [kScanNotFoundSpeech]);
      expect(state.message, kScanNotFoundSpeech);
      expect(state.isBusy, isFalse);
      expect(controller().sessionActive, isFalse);
      expect(container.read(announcementHoldProvider).active, isFalse);
    },
  );

  test(
    'a dark scene: the hint is spoken, and it never cuts the result',
    () async {
      quality = _dark;
      barcodes.hitOn = 6;
      make();

      final interrupted = <String>[];
      final sub = container
          .read(announcementQueueProvider)
          .interrupted
          .listen((a) => interrupted.add(a.key));

      addTearDown(sub.cancel);

      await controller().readText();
      await pumpEventQueue();

      expect(tts.spoken.first, kScanHintTexts[ScanHint.dark]);

      tts.finishCurrent();
      await pumpEventQueue();

      await drain();

      expect(tts.spoken.last, _productSpeech);
      expect(
        interrupted.where((k) => k.startsWith('ocr:')),
        isEmpty,
        reason: 'the result must never be interrupted',
      );
    },
  );

  test('a hint still waiting when the barcode is found is dropped', () async {
    quality = _dark;
    barcodes.hitOn = 6;
    make();

    // Something else is being spoken, so the hint can only wait behind it.
    container
        .read(announcementQueueProvider)
        .enqueue(
          const Announcement(
            key: 'busy',
            text: 'Başka konuşma.',
            priority: AnnouncementPriority.critical,
          ),
        );
    await pumpEventQueue();

    await controller().readText();
    await pumpEventQueue();

    tts.finishCurrent();
    await pumpEventQueue();
    tts.finishCurrent();
    await pumpEventQueue();

    await drain();

    expect(tts.spoken, isNot(contains(kScanHintTexts[ScanHint.dark])));
    expect(tts.spoken.first, 'Başka konuşma.');
    expect(tts.spoken.last, _productSpeech);
  });

  test(
    'cancelScan: ends quietly, no speech, hold released, no more frames',
    () async {
      make();

      final reading = controller().readText();

      await Future<void>.delayed(const Duration(milliseconds: 60));

      final before = requests;

      controller().cancelScan();
      await reading;
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(before, greaterThan(0));
      expect(requests, before, reason: 'no frame is requested after cancel');
      expect(tts.spoken, isEmpty);
      expect(text.calls, 0);
      expect(
        container.read(textReadingControllerProvider).phase,
        TextReadingPhase.idle,
      );
      expect(container.read(announcementHoldProvider).active, isFalse);
    },
  );

  test('closing the container mid-scan stops the scan', () async {
    make();

    unawaited(controller().readText());
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final before = requests;

    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(requests, before);
  });

  test('a new reading can start after a cancelled one', () async {
    barcodes.hitOn = 2;
    make();

    final first = controller().readText();

    controller().cancelScan();
    await first;

    barcodes.hitOn = barcodes.calls + 2;
    await controller().readText();
    await drain();

    expect(tts.spoken.last, _productSpeech);
  });

  test(
    'torch: a source with a torch gets it in the dark and loses it at the end',
    () async {
      quality = _dark;
      barcodes.hitOn = 5;

      final source = _TorchFrames();

      make(source: source);

      await controller().readText();

      expect(source.torch, [true, false]);
    },
  );

  test(
    'torch: a source without the capability (glasses) is unaffected',
    () async {
      quality = _dark;
      barcodes.hitOn = 4;
      make();

      await controller().readText();
      await drain();

      expect(tts.spoken.last, _productSpeech);
    },
  );

  test(
    '[SCAN] lines are numeric: no barcode value, no format, no text',
    () async {
      barcodes.hitOn = 3;
      make();

      await controller().readText();

      final scan = logs.where((l) => l.startsWith('[SCAN]')).toList();

      expect(scan, isNotEmpty);
      expect(scan.any((l) => l.contains('8690000000001')), isFalse);
      expect(scan.any((l) => l.contains('ean13')), isFalse);
      expect(scan.any((l) => l.contains('Etiket')), isFalse);
      expect(logs.any((l) => l.contains('8690000000001')), isFalse);
      expect(scan.last, contains('sonuc=bulundu'));
    },
  );

  test('no camera: same failure message as before', () async {
    make();
    frames.requestCaptureError = StateError('off');

    await controller().readText();

    expect(
      container.read(textReadingControllerProvider).phase,
      TextReadingPhase.failed,
    );
    expect(
      container.read(textReadingControllerProvider).message,
      'Önce asistanı başlatın.',
    );
  });
}
