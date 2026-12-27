import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/diagnostics/scan_observers.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/frame_quality_port.dart';
import 'package:mobile_app/domain/ports/text_reader_port.dart';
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

/// Reads the n-th text on the n-th call.
class _Texts extends FakeTextReader {
  final List<String> results;

  _Texts(this.results);

  @override
  Future<OcrReading> readText(Uint8List jpegBytes) {
    result = results[calls % results.length];

    return super.readText(jpegBytes);
  }
}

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

  void make({FakeFrameSource? source}) {
    frames = source ?? FakeFrameSource();
    frames.onRequestCapture = () {
      requests++;
      // The start sentence is over by the next frame (FakeTts never ends one).
      if (tts.spoken.lastOrNull == TextReadingController.scanStartSpeech) {
        tts.finishCurrent();
      }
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
      ],
    );
  }

  /// Everything spoken except the start sentence (it has its own test).
  List<String> spoken() => [
    for (final t in tts.spoken)
      if (t != TextReadingController.scanStartSpeech) t,
  ];

  TextReadingController controller() =>
      container.read(textReadingControllerProvider.notifier);

  setUp(() {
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
      expect(text.calls, 0);
      expect(spoken().single, startsWith('Barkod: 8 6 9 0'));
      expect(
        container.read(textReadingControllerProvider).kind.toString(),
        contains('barcode'),
      );
    },
  );

  test('every guided scan starts with the spoken instruction', () async {
    barcodes.hitOn = 3;
    make();

    for (var press = 1; press <= 2; press++) {
      await controller().readText();
      await pumpEventQueue();

      expect(
        tts.spoken.where((t) => t == TextReadingController.scanStartSpeech),
        hasLength(press),
      );
      barcodes.hitOn = barcodes.calls + 3;
      tts.finishCurrent();
      await pumpEventQueue();
    }

    expect(tts.spoken.first, TextReadingController.scanStartSpeech);
    expect(tts.spoken.last, startsWith('Barkod: 8 6 9 0'));
  });

  test('English: the start sentence and the unclear notes', () {
    L10n.current = AppLanguage.en;
    addTearDown(() => L10n.current = AppLanguage.tr);

    expect(TextReadingController.scanStartSpeech, startsWith('Scanning'));
    expect(TextReadingController.unclearTextSpeech, contains('not clear'));
    expect(TextReadingController.partlyUnclearSpeech, contains('not clear'));
  });

  test('no barcode: two large frames that agree are enough', () async {
    make();

    await controller().readText();
    await pumpEventQueue();

    expect(frames.requested.last, CaptureResolution.uxga);
    expect(
      frames.requested.where((r) => r == CaptureResolution.uxga),
      hasLength(2),
    );
    expect(frames.requested.first, CaptureResolution.svga);
    // frameAt puts the request number into the bytes.
    expect(text.seen, [
      [(requests - 1) % 256],
      [requests % 256],
    ]);
    expect(requests, barcodes.calls + 2, reason: 'not scanned for barcodes');
  });

  test('frames that differ: a third is read and the words vote', () async {
    text = _Texts(['süt tozo', 'sut tozu', 'süt tozu']);
    make();

    await controller().readText();
    await pumpEventQueue();

    expect(text.calls, 3);
    expect(container.read(textReadingControllerProvider).text, 'süt tozu');
  });

  test('stopping between the frames ends quietly', () async {
    text = _Texts(['a1b', 'c2d', 'e3f']);
    make();

    final reply = frames.onRequestCapture!;

    frames.onRequestCapture = () {
      if (frames.requested.last == CaptureResolution.uxga) {
        controller().stopReading();
      }
      reply();
    };

    await controller().readText();
    await pumpEventQueue();

    expect(
      frames.requested.where((r) => r == CaptureResolution.uxga),
      hasLength(1),
    );
    expect(text.calls, 0);
    expect(
      container.read(textReadingControllerProvider).phase,
      TextReadingPhase.idle,
    );
    expect(container.read(announcementHoldProvider).active, isFalse);
  });

  test('no reply to the large request: recent scan frames are read', () async {
    final timeout = TextReadingController.textFrameTimeout;

    TextReadingController.textFrameTimeout = const Duration(milliseconds: 30);
    addTearDown(() => TextReadingController.textFrameTimeout = timeout);
    make();

    // Older glasses firmware: the unknown resolution is ignored.
    final reply = frames.onRequestCapture!;

    frames.onRequestCapture = () {
      if (frames.requested.last != CaptureResolution.uxga) reply();
    };

    await controller().readText();
    await pumpEventQueue();

    expect(frames.requested.last, CaptureResolution.uxga);
    expect(
      frames.requested.where((r) => r == CaptureResolution.uxga),
      hasLength(1),
      reason: 'not asked again',
    );
    expect(text.calls, 2);
    expect(requests, barcodes.calls);
    expect(logs, contains(contains('buyuk_kare=yok')));
  });

  test('a found barcode never asks for the large frame', () async {
    barcodes.hitOn = 2;
    make();

    await controller().readText();

    expect(frames.requested, everyElement(CaptureResolution.svga));
  });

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
    'budget spent: says "Barkod bulunamadı." then the OCR reading follows',
    () async {
      make();

      await controller().readText();
      await pumpEventQueue();

      expect(barcodes.calls, greaterThan(1));
      expect(text.calls, 2);
      expect(spoken().first, kScanNotFoundSpeech);

      tts.finishCurrent();
      await pumpEventQueue();

      expect(spoken(), [kScanNotFoundSpeech, 'Metin: Etiket yazısı']);
      expect(
        container.read(textReadingControllerProvider).text,
        'Etiket yazısı',
      );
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

      expect(spoken().first, kScanHintTexts[ScanHint.dark]);

      tts.finishCurrent();
      await pumpEventQueue();

      expect(spoken().last, startsWith('Barkod: 8 6 9 0'));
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

    expect(spoken(), isNot(contains(kScanHintTexts[ScanHint.dark])));
    expect(spoken().first, 'Başka konuşma.');
    expect(spoken().last, startsWith('Barkod: 8 6 9 0'));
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
      expect(spoken(), isEmpty);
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
    await pumpEventQueue();

    expect(spoken().last, startsWith('Barkod: 8 6 9 0'));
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
      await pumpEventQueue();

      expect(spoken().last, startsWith('Barkod: 8 6 9 0'));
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
      "Önce Başlat'a basın.",
    );
  });
}
