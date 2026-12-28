import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/text/scan_session.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/frame_quality_port.dart';
import 'package:mobile_app/domain/ports/torch_port.dart';
import 'package:mobile_app/domain/services/frame_quality.dart';
import 'package:mobile_app/domain/services/scan_guidance.dart';

const _good = FrameQuality(blurScore: 3000, meanBrightness: 150, glareRatio: 0);
const _dark = FrameQuality(blurScore: 5, meanBrightness: 10, glareRatio: 0);
const _blurry = FrameQuality(blurScore: 30, meanBrightness: 150, glareRatio: 0);

const _secret = 'SECRET-BARCODE-VALUE';

class _Quality implements FrameQualityPort {
  /// Quality of frame n (1-based); the last entry repeats.
  List<FrameQuality?> script;
  int calls = 0;
  Object? failWith;

  _Quality(this.script);

  @override
  Future<FrameQualityMeasure?> measure(Uint8List jpeg) async {
    calls++;

    if (failWith != null) throw failWith!;

    final q = script[(calls - 1).clamp(0, script.length - 1)];

    return q == null ? null : FrameQualityMeasure(q, 7);
  }
}

class _Torch implements TorchPort {
  bool supported = true;
  final List<bool> calls = [];
  bool failing = false;

  @override
  bool get torchSupported => supported;

  @override
  Future<void> setTorch(bool on) async {
    calls.add(on);

    if (failing) throw StateError('no torch');
  }
}

/// Fake camera: every capture takes [captureTime] of fake time.
class _Rig {
  final List<String> log = [];
  final List<ScanHint> hints = [];
  int captures = 0;
  int scans = 0;
  int inFlight = 0;
  int maxInFlight = 0;
  Duration captureTime = const Duration(milliseconds: 400);

  /// Barcode found on this scan number (1-based); null: never.
  int? hitOn;
  Object? scanError;

  /// When set, what scan number n finds; [hitOn] is then not used.
  List<BarcodeResult> Function(int scan)? codes;

  /// Captures from this number on fail.
  int? captureFailsFrom;

  Future<CameraFrame> capture(Duration timeout) async {
    captures++;

    if (captureFailsFrom != null && captures >= captureFailsFrom!) {
      throw StateError('camera gone');
    }

    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;

    try {
      await Future<void>.delayed(captureTime);
    } finally {
      inFlight--;
    }

    return CameraFrame(
      sequence: captures,
      receivedAt: DateTime(2026),
      jpegBytes: Uint8List.fromList([captures]),
      width: 800,
      height: 600,
    );
  }

  Future<List<BarcodeResult>> scan(Uint8List jpeg) async {
    scans++;

    if (scanError != null) throw scanError!;

    if (codes != null) return codes!(scans);

    return scans == hitOn
        ? [const BarcodeResult(value: _secret, format: 'ean13')]
        : const [];
  }
}

ScanSession _session(
  _Rig rig,
  FakeAsync async,
  _Quality quality, {
  Duration budget = const Duration(seconds: 15),
  Duration spacing = const Duration(milliseconds: 250),
  TorchPort? torch,
  ScanGuidance? guidance,
}) => ScanSession(
  capture: rig.capture,
  scan: rig.scan,
  quality: quality,
  onHint: rig.hints.add,
  torch: torch,
  guidance: guidance,
  budget: budget,
  spacing: spacing,
  log: rig.log.add,
  id: 1,
  clock: () => async.elapsed,
);

/// Runs [session], advances fake time and returns the outcome.
ScanOutcome _finish(FakeAsync async, ScanSession session, {int seconds = 40}) {
  ScanOutcome? outcome;
  Object? error;

  session.run().then<void>(
    (o) => outcome = o,
    onError: (Object e) {
      error = e;
    },
  );
  async.elapse(Duration(seconds: seconds));
  async.flushMicrotasks();

  if (error != null) throw error!;

  return outcome!;
}

void main() {
  test('sharpest: recent frames only, the sharpest first', () {
    fakeAsync((async) {
      // One frame per 650 ms: the sharp first frame is too old at the end.
      final out = _finish(
        async,
        _session(
          _Rig(),
          async,
          _Quality([
            _good,
            ...List.filled(8, _blurry),
            const FrameQuality(
              blurScore: 900,
              meanBrightness: 150,
              glareRatio: 0,
            ),
            _blurry,
          ]),
          budget: const Duration(seconds: 8),
        ),
      );
      final kept = out.sharpest.map((f) => f.sequence).toList();

      expect(kept, hasLength(kScanKeepFrames));
      expect(kept.first, 10);
      expect(kept, isNot(contains(1)));
    });
  });

  test('a barcode on the 5th frame: stops there', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 5;
      final out = _finish(async, _session(rig, async, _Quality([_good])));

      expect(out.hit?.value, _secret);
      expect(out.frames, hasLength(5));
      expect(rig.captures, 5);
      expect(rig.scans, 5);
      expect(out.frames.last.result, 'bulundu');
      expect(out.frames.first.result, 'yok');
      expect(out.cancelled, isFalse);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('no further frame after the first barcode', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 1;
      final q = _Quality([_good]);
      final out = _finish(async, _session(rig, async, q));

      expect(out.frames, hasLength(1));
      expect(rig.captures, 1);
      expect(q.calls, 1);
    });
  });

  test('only one frame is in flight at a time', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 6;

      _finish(async, _session(rig, async, _Quality([_good])));

      expect(rig.maxInFlight, 1);
    });
  });

  test('budget spent: no barcode, last frame kept for the OCR fallback', () {
    fakeAsync((async) {
      final rig = _Rig();
      final out = _finish(async, _session(rig, async, _Quality([_good])));

      expect(out.hit, isNull);
      expect(out.cancelled, isFalse);
      expect(out.lastFrame, isNotNull);
      expect(out.lastFrame!.sequence, rig.captures);
      // 15 s budget, ~650 ms per frame
      expect(out.frames.length, inInclusiveRange(15, 30));
      expect(out.totalMs, inInclusiveRange(15000, 16000));
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('the budget is settable', () {
    fakeAsync((async) {
      final rig = _Rig();
      final out = _finish(
        async,
        _session(
          rig,
          async,
          _Quality([_good]),
          budget: const Duration(seconds: 3),
        ),
      );

      expect(out.totalMs, inInclusiveRange(3000, 4000));
      expect(out.frames.length, lessThan(8));
    });
  });

  test('the first frame is taken even with no budget', () {
    fakeAsync((async) {
      final rig = _Rig();
      final out = _finish(
        async,
        _session(rig, async, _Quality([_good]), budget: Duration.zero),
      );

      expect(out.frames, hasLength(1));
      expect(out.lastFrame, isNotNull);
    });
  });

  test('cancel during the pause ends the session at once, no timer left', () {
    fakeAsync((async) {
      final rig = _Rig();
      final session = _session(
        rig,
        async,
        _Quality([_good]),
        spacing: const Duration(hours: 1),
        budget: const Duration(hours: 2),
      );
      ScanOutcome? out;

      session.run().then((o) => out = o);
      async.elapse(const Duration(seconds: 2));

      expect(rig.captures, 1, reason: 'now inside the long pause');
      expect(out, isNull);

      session.cancel();
      async.flushMicrotasks();

      expect(out, isNotNull);
      expect(out!.cancelled, isTrue);
      expect(async.pendingTimers, isEmpty);

      async.elapse(const Duration(hours: 3));

      expect(rig.captures, 1, reason: 'no frame after cancel');
    });
  });

  test('cancel while a capture never answers: the session still ends', () {
    fakeAsync((async) {
      final rig = _Rig()..captureTime = const Duration(hours: 5);
      final session = _session(rig, async, _Quality([_good]));
      ScanOutcome? out;

      session.run().then((o) => out = o);
      async.elapse(const Duration(seconds: 1));
      session.cancel();
      async.flushMicrotasks();

      expect(out, isNotNull);
      expect(out!.cancelled, isTrue);
      expect(out!.frames, isEmpty);
      expect(rig.captures, 1);
    });
  });

  test('cancel is idempotent and cancel before run gives an empty result', () {
    fakeAsync((async) {
      final rig = _Rig();
      final session = _session(rig, async, _Quality([_good]))
        ..cancel()
        ..cancel();
      final out = _finish(async, session);

      expect(out.cancelled, isTrue);
      expect(rig.captures, 0);
    });
  });

  test('two dark frames: hint "dark", torch on, torch off at the end', () {
    fakeAsync((async) {
      final rig = _Rig();
      final torch = _Torch();
      final out = _finish(
        async,
        _session(
          rig,
          async,
          _Quality([_dark]),
          torch: torch,
          budget: const Duration(seconds: 3),
        ),
      );

      expect(rig.hints, contains(ScanHint.dark));
      expect(torch.calls.first, isTrue);
      expect(torch.calls.last, isFalse);
      expect(torch.calls.where((c) => c), hasLength(1), reason: 'on once');
      expect(out.torchUsed, isTrue);
    });
  });

  test('the torch is off again after a barcode was found in the dark', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 4;
      final torch = _Torch();

      _finish(async, _session(rig, async, _Quality([_dark]), torch: torch));

      expect(torch.calls, [true, false]);
    });
  });

  test('no torch capability: never touched, scan unaffected', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 4;
      final torch = _Torch()..supported = false;
      final out = _finish(
        async,
        _session(rig, async, _Quality([_dark]), torch: torch),
      );

      expect(torch.calls, isEmpty);
      expect(out.hit, isNotNull);
      expect(out.torchUsed, isFalse);
    });
  });

  test('a torch that fails is ignored silently', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 4;
      final torch = _Torch()..failing = true;
      final out = _finish(
        async,
        _session(rig, async, _Quality([_dark]), torch: torch),
      );

      expect(out.hit, isNotNull);
      expect(out.torchUsed, isFalse);
    });
  });

  test('blurry or plain frames give no aiming hint', () {
    for (final quality in [_blurry, _good]) {
      fakeAsync((async) {
        final rig = _Rig();

        _finish(async, _session(rig, async, _Quality([quality])));

        expect(rig.hints, isEmpty);
      });
    }
  });

  test('a barcode ends the session before any hint is spoken', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 2;

      _finish(async, _session(rig, async, _Quality([_good])));

      expect(rig.hints, isEmpty);
    });
  });

  test('a failing barcode reader counts as "no barcode", scan goes on', () {
    fakeAsync((async) {
      final rig = _Rig()..scanError = StateError('ml kit');
      final out = _finish(
        async,
        _session(
          rig,
          async,
          _Quality([_good]),
          budget: const Duration(seconds: 2),
        ),
      );

      expect(out.hit, isNull);
      expect(out.frames.every((f) => f.result == 'hata'), isTrue);
      expect(out.frames.length, greaterThan(1));
    });
  });

  test('quality that cannot be measured does not stop the scan', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 3;
      final q = _Quality([null])..failWith = StateError('decode');
      final out = _finish(async, _session(rig, async, q));

      expect(out.hit, isNotNull);
      expect(out.frames.first.kind, '-');
      expect(out.frames.first.blur, isNull);
    });
  });

  test('frame table carries the numbers, timings and result class', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 2;
      final out = _finish(
        async,
        _session(rig, async, _Quality([_blurry, _good])),
      );

      final first = out.frames.first;

      expect(first.index, 1);
      expect(first.blur, 30);
      expect(first.brightness, 150);
      expect(first.glare, 0);
      expect(first.kind, 'blurry');
      expect(first.captureMs, greaterThanOrEqualTo(0));
      expect(first.analysisMs, 7);
      expect(out.frames[1].kind, 'ok');
    });
  });

  test('the first capture timing out is rethrown (camera failure)', () {
    fakeAsync((async) {
      final session = ScanSession(
        capture: (t) async => throw TimeoutException('no frame'),
        scan: (_) async => const [],
        quality: _Quality([_good]),
        onHint: (_) {},
        clock: () => async.elapsed,
      );
      Object? error;

      session.run().then<void>(
        (_) {},
        onError: (Object e) {
          error = e;
        },
      );
      async.flushMicrotasks();

      expect(error, isA<TimeoutException>());
    });
  });

  test('three timeouts in a row after some frames end the scan early', () {
    fakeAsync((async) {
      var n = 0;
      final rig = _Rig();
      final session = ScanSession(
        capture: (t) async {
          n++;
          if (n > 1) throw TimeoutException('slow');

          return rig.capture(t);
        },
        scan: rig.scan,
        quality: _Quality([_good]),
        onHint: (_) {},
        clock: () => async.elapsed,
      );
      final out = _finish(async, session);

      expect(out.frames, hasLength(1));
      expect(n, 4);
      expect(out.lastFrame, isNotNull);
    });
  });

  test('[SCAN] log lines carry only numbers, classes and codes', () {
    fakeAsync((async) {
      final rig = _Rig()..hitOn = 12;

      _finish(async, _session(rig, async, _Quality([_dark, _dark, _good])));

      expect(rig.log, isNotEmpty);
      expect(rig.log.every((l) => l.startsWith('[SCAN] oturum=1')), isTrue);
      expect(rig.log.any((l) => l.contains(_secret)), isFalse);
      expect(rig.log.any((l) => l.contains('ean13')), isFalse);
      expect(rig.log.any((l) => l.contains('ipucu=karanlik')), isTrue);
      expect(rig.log.last, contains('sonuc=bulundu'));
      expect(rig.log.last, contains('kare=12'));
      expect(rig.log.first, contains('bulaniklik='));
      expect(rig.log.first, contains('analiz_ms=7'));
    });
  });

  test('summary line says iptal when cancelled', () {
    fakeAsync((async) {
      final rig = _Rig();
      final session = _session(rig, async, _Quality([_good]));

      session.run();
      async.elapse(const Duration(seconds: 1));
      session.cancel();
      async.flushMicrotasks();

      expect(rig.log.last, contains('sonuc=iptal'));
    });
  });

  group('product codes first', () {
    const itf = BarcodeResult(value: 'SECRET-ITF', format: 'itf');
    const ean = BarcodeResult(value: _secret, format: 'ean13');

    // One frame per 650 ms (400 capture + 250 pause).
    ScanOutcome run(
      FakeAsync async,
      _Rig rig, {
      Duration budget = const Duration(seconds: 15),
    }) =>
        _finish(async, _session(rig, async, _Quality([_good]), budget: budget));

    test('one frame with both: the product code ends the scan at once', () {
      fakeAsync((async) {
        final rig = _Rig()..codes = (_) => const [itf, ean];
        final out = run(async, rig);

        expect(out.hit, ean);
        expect(out.frames, hasLength(1));
      });
    });

    test('only another code, then a product code within 2 s', () {
      fakeAsync((async) {
        final rig = _Rig()..codes = (n) => n < 3 ? const [itf] : const [ean];
        final out = run(async, rig);

        expect(out.hit, ean);
        expect(out.frames.map((f) => f.result), ['diger', 'diger', 'bulundu']);
      });
    });

    test('no product code: 2 more seconds, then the other code', () {
      fakeAsync((async) {
        final rig = _Rig()..codes = (n) => n < 3 ? const [] : const [itf];
        final out = run(async, rig);

        expect(out.hit, itf);
        expect(out.cancelled, isFalse);
        // Third frame ends at 1.7 s; the wait runs from there.
        expect(out.totalMs, inInclusiveRange(3700, 4100));
        expect(rig.log.join(' '), isNot(contains('SECRET')));
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('the wait does not extend the scan budget', () {
      fakeAsync((async) {
        final rig = _Rig()..codes = (_) => const [itf];
        final out = run(async, rig, budget: const Duration(seconds: 1));

        expect(out.hit, itf);
        expect(out.totalMs, inInclusiveRange(1000, 1400));
      });
    });

    test('a camera failure during the wait keeps the other code', () {
      fakeAsync((async) {
        final rig = _Rig()
          ..codes = ((_) => const [itf])
          ..captureFailsFrom = 2;
        final out = run(async, rig);

        expect(out.hit, itf);
      });
    });

    test('cancel during the wait: nothing is reported', () {
      fakeAsync((async) {
        final rig = _Rig()..codes = (_) => const [itf];
        final session = _session(rig, async, _Quality([_good]));
        ScanOutcome? out;

        session.run().then((o) => out = o);
        async.elapse(const Duration(seconds: 1));
        session.cancel();
        async.flushMicrotasks();

        expect(out!.hit, isNull);
        expect(out!.cancelled, isTrue);
      });
    });
  });
}
