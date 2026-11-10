import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/application/diagnostics/diagnostics.dart';
import 'package:mobile_app/application/diagnostics/scan_observers.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';

import '../fakes/fakes.dart';

/// Answers per call: `results[n]` for the n-th scan (empty after the list).
class _SeqBarcodes extends FakeBarcodeReader {
  final List<List<BarcodeResult>> results;
  final void Function(int call)? onRead;

  _SeqBarcodes(this.results, {this.onRead});

  @override
  Future<List<BarcodeResult>> read(Uint8List jpegBytes) async {
    final index = calls;

    await super.read(jpegBytes);
    onRead?.call(index + 1);

    return index < results.length ? results[index] : const [];
  }
}

void main() {
  late FakeFrameSource frames;
  late FakeTextReader text;
  late InMemoryEventLogRepository eventLog;
  late FakeTts tts;
  late ProviderContainer container;
  // Some tests never call make(); a late container must not be touched then.
  var containerMade = false;
  late int requests;
  late bool answerRequests;
  late List<String> logs;

  Future<void> read() async {
    await container.read(textReadingControllerProvider.notifier).readText();
    await pumpEventQueue();
  }

  void make(_SeqBarcodes barcodes) {
    containerMade = true;
    container = ProviderContainer(
      overrides: [
        metricsLogProvider.overrideWithValue(logs.add),
        barcodeReaderProvider.overrideWithValue(barcodes),
        eventLogRepositoryProvider.overrideWithValue(eventLog),
        recognitionRepositoryProvider.overrideWithValue(
          InMemoryRecognitionRepository(),
        ),
        frameSourceProvider.overrideWithValue(frames),
        textReaderProvider.overrideWithValue(text),
        ttsProvider.overrideWithValue(tts),
      ],
    );
  }

  setUp(() {
    requests = 0;
    logs = [];
    answerRequests = true;
    containerMade = false;
    frames = FakeFrameSource();
    // Every request answers with a frame whose bytes are its request number.
    frames.onRequestCapture = () {
      requests++;

      if (answerRequests) {
        frames.controller.add(frameAt(requests, DateTime.now()));
      }
    };
    text = FakeTextReader()..result = 'Etiket yazısı';
    eventLog = InMemoryEventLogRepository();
    tts = FakeTts();
    TextReadingController.barcodePolicy = const BarcodeScanPolicy(
      spacing: Duration(milliseconds: 10),
      budget: Duration(seconds: 1),
    );
  });

  tearDown(() {
    TextReadingController.barcodePolicy = BarcodeScanPolicy.single;
    TextReadingController.frameTimeout = const Duration(seconds: 4);
    barcodeScanObserver = null;
    barcodeSessionObserver = null;
    if (containerMade) container.dispose();
  });

  test('found on the 2nd frame: stops there, OCR never runs', () async {
    final barcodes = _SeqBarcodes([
      const [],
      const [BarcodeResult(value: '8690000000001', format: 'ean13')],
    ]);

    make(barcodes);
    await read();

    expect(barcodes.calls, 2);
    expect(requests, 2);
    expect(text.calls, 0);
    expect(
      container.read(textReadingControllerProvider).kind.toString(),
      contains('barcode'),
    );
    expect(tts.spoken.single, startsWith('Barkod: 8 6 9'));
  });

  test('found on the 1st frame: one frame only (old behaviour)', () async {
    final barcodes = _SeqBarcodes([
      const [BarcodeResult(value: '8690000000001', format: 'ean13')],
    ]);

    make(barcodes);
    await read();

    expect(barcodes.calls, 1);
    expect(requests, 1);
  });

  test('not found in 3 frames: unchanged OCR path on the LAST frame', () async {
    final barcodes = _SeqBarcodes(const []);

    make(barcodes);
    await read();

    expect(barcodes.calls, 3, reason: 'never more than maxFrames');
    expect(requests, 3);
    expect(text.calls, 1);
    expect(text.seen.single, [3]);
    expect(tts.spoken, ['Etiket yazısı']);
  });

  test('one frame in flight: each request follows the previous scan', () async {
    final seenRequests = <int>[];
    final barcodes = _SeqBarcodes(
      const [],
      onRead: (call) => seenRequests.add(requests),
    );

    make(barcodes);
    await read();

    expect(seenRequests, [1, 2, 3], reason: 'scan k sees exactly k requests');
  });

  test('time budget: no 3rd frame when the budget is used up', () async {
    TextReadingController.barcodePolicy = const BarcodeScanPolicy(
      spacing: Duration(milliseconds: 60),
      budget: Duration(milliseconds: 100),
    );

    final barcodes = _SeqBarcodes(const []);

    make(barcodes);

    final watch = Stopwatch()..start();

    await read();

    expect(barcodes.calls, 2);
    expect(watch.elapsedMilliseconds, lessThan(1000));
    expect(text.calls, 1, reason: 'OCR still runs');
  });

  test(
    'a later frame that never arrives falls back to OCR on frame 1',
    () async {
      TextReadingController.frameTimeout = const Duration(milliseconds: 80);

      final barcodes = _SeqBarcodes(const []);

      make(barcodes);
      frames.onRequestCapture = () {
        requests++;

        if (requests == 1) frames.controller.add(frameAt(1, DateTime.now()));
      };
      await read();

      expect(barcodes.calls, 1);
      expect(text.seen.single, [1]);
    },
  );

  test(
    'scan counters: every scanned frame is counted, found only once',
    () async {
      final scans = <bool>[];

      barcodeScanObserver = (elapsed, found) => scans.add(found);

      make(
        _SeqBarcodes([
          const [],
          const [],
          const [BarcodeResult(value: '8690000000001', format: 'ean13')],
        ]),
      );
      await read();

      expect(scans, [false, false, true]);
    },
  );

  test('digit filter and event log unchanged on the retry path', () async {
    // 5 digits: not a product barcode, so no lookup and no extra speech.
    final barcodes = _SeqBarcodes([
      const [],
      const [BarcodeResult(value: '12345', format: 'code128')],
    ]);

    make(barcodes);
    await read();

    final events = await eventLog.recent();
    final payloads = events
        .where((e) => e.type == EventType.barcode)
        .map((e) => e.payload)
        .toList();

    expect(payloads.single, {
      'kind': 'barcode',
      'format': 'code128',
      'length': 5,
      'lookup': 'disabled',
    });
    expect(payloads.single.values.join(), isNot(contains('12345')));
    expect(tts.spoken.join(' '), isNot(contains('alerjen')));
  });

  test(
    '[BARCODE] log: one line per attempt and a session line, no values',
    () async {
      BarcodeSession? seen;

      barcodeSessionObserver = (s) => seen = s;

      make(
        _SeqBarcodes([
          const [],
          const [BarcodeResult(value: '8690000000001', format: 'ean13')],
        ]),
      );
      await read();

      final lines = logs.where((l) => l.startsWith('[BARCODE]')).toList();

      expect(lines.length, 3, reason: '2 attempts + session summary');
      expect(
        lines[0],
        matches(
          RegExp(
            r'^\[BARCODE\] oturum=\d+ deneme=1/3 kare=640x480 yakalama_ms=\d+ '
            r'tarama_ms=\d+ sonuc=yok$',
          ),
        ),
      );
      expect(lines[1], contains('deneme=2/3'));
      expect(lines[1], endsWith('sonuc=bulundu'));
      expect(
        lines[2],
        matches(
          RegExp(
            r'^\[BARCODE\] oturum=\d+ sonuc=bulundu deneme_sayisi=2 toplam_ms=\d+$',
          ),
        ),
      );
      // Privacy: no value, no URL, no path.
      final all = lines.join(' | ');

      expect(all, isNot(contains('8690000000001')));
      expect(all, isNot(contains('http')));
      expect(all, isNot(contains(RegExp(r'/[A-Za-z_.]'))), reason: 'no path');
      expect(all, isNot(contains(String.fromCharCode(92))));
      expect(seen!.attempts, 2);
      expect(seen!.found, isTrue);
      expect('${seen!.width}x${seen!.height}', '640x480');
      expect(
        (await eventLog.recent()).every(
          (e) => !e.toString().contains('BARCODE'),
        ),
        isTrue,
        reason: 'nothing goes to the EventLog',
      );
    },
  );

  test('[BARCODE] log marks a scan error and a miss', () async {
    final barcodes = _SeqBarcodes(const [])..failWith = StateError('x');

    make(barcodes);
    await read();

    final lines = logs.where((l) => l.startsWith('[BARCODE]')).toList();

    expect(lines.first, endsWith('sonuc=hata'));
    expect(lines.last, contains('sonuc=yok deneme_sayisi=3'));
  });

  test('snapshot shows the last capture size and the last session', () {
    const snapshot = DiagnosticsSnapshot(
      lastBarcodeSession: BarcodeSession(
        attempts: 2,
        found: true,
        totalMs: 900,
        width: 1280,
        height: 720,
      ),
    );

    expect(snapshot.lastCaptureSizeText, '1280x720');
    expect(snapshot.lastSessionText, '2 deneme, bulundu, 900 ms');
    expect(snapshot.export(), contains('Son yakalama çözünürlüğü: 1280x720'));
    expect(const DiagnosticsSnapshot().lastSessionText, 'veri yok');
  });
}
