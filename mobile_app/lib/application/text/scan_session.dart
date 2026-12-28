import 'dart:async';
import 'dart:typed_data';

import '../../domain/entities/camera_frame.dart';
import '../../domain/ports/barcode_reader_port.dart';
import '../../domain/ports/frame_quality_port.dart';
import '../../domain/ports/torch_port.dart';
import '../../domain/services/frame_quality.dart';
import '../../domain/services/scan_guidance.dart';
import '../diagnostics/scan_observers.dart';

/// Time budget of one guided scan. Settable; the start value is a guess to be
/// judged on the phone.
const Duration kScanBudget = Duration(seconds: 15);

/// How long the scan goes on for a product code once only another code was
/// seen. Never past the scan budget.
const Duration kScanProductCodeWait = Duration(seconds: 2);

/// Pause between two frames so the camera can refocus.
const Duration kScanSpacing = Duration(milliseconds: 250);

/// Consecutive frame timeouts after which the scan gives up early.
const int kScanMaxTimeouts = 3;

/// Sharpest frames kept for the OCR, and how far back they may lie: older ones
/// may show another product.
const int kScanKeepFrames = 3;
const Duration kScanKeepAge = Duration(seconds: 4);

/// What a [ScanSession] ended with.
class ScanOutcome {
  /// The barcode found, null when none was. A product code when one was seen.
  final BarcodeResult? hit;

  /// The last captured frame (what the OCR fallback reads); null when no frame
  /// was captured at all.
  final CameraFrame? lastFrame;

  /// Up to [kScanKeepFrames] frames of the last [kScanKeepAge], sharpest first.
  final List<CameraFrame> sharpest;

  final List<ScanFrameRecord> frames;
  final bool cancelled;
  final int totalMs;
  final bool torchUsed;

  const ScanOutcome({
    this.hit,
    this.lastFrame,
    this.sharpest = const [],
    this.frames = const [],
    this.cancelled = false,
    this.totalMs = 0,
    this.torchUsed = false,
  });
}

/// A guided, time-budgeted barcode scan: ONE frame in flight at a time; for
/// every frame the barcode attempt and the quality measurement run together;
/// it stops at the first product code, when the budget is spent, or on [cancel].
/// When only another code is seen, it looks [productWait] longer (within the
/// budget) for a product code and then ends with that other code.
/// Hints go out through [onHint] (the caller speaks them); the session never
/// speaks and holds no timer other than the pause between frames, which
/// [cancel] cancels.
///
/// The frame source, the barcode reader and the quality port are injected, so
/// tests run it with fakes and a fake clock.
class ScanSession {
  final Future<CameraFrame> Function(Duration timeout) capture;
  final Future<List<BarcodeResult>> Function(Uint8List jpeg) scan;
  final FrameQualityPort quality;
  final void Function(ScanHint hint) onHint;
  final TorchPort? torch;
  final ScanGuidance guidance;
  final Duration budget;
  final Duration spacing;
  final Duration frameTimeout;
  final Duration productWait;
  final void Function(String line)? log;
  final int id;

  /// Monotonic time source; defaults to a [Stopwatch].
  final Duration Function()? _clock;

  final Completer<void> _cancelled = Completer<void>();
  Timer? _pauseTimer;
  Completer<void>? _pause;

  ScanSession({
    required this.capture,
    required this.scan,
    required this.quality,
    required this.onHint,
    this.torch,
    ScanGuidance? guidance,
    this.budget = kScanBudget,
    this.spacing = kScanSpacing,
    this.frameTimeout = const Duration(seconds: 4),
    this.productWait = kScanProductCodeWait,
    this.log,
    this.id = 0,
    Duration Function()? clock,
  }) : guidance = guidance ?? ScanGuidance(),
       _clock = clock;

  bool get isCancelled => _cancelled.isCompleted;

  /// Stops the session at the next safe point: no new frame is requested, the
  /// pause between frames ends at once, a capture still in flight is ignored.
  void cancel() {
    if (_cancelled.isCompleted) return;

    _cancelled.complete();
    _pauseTimer?.cancel();
    _pauseTimer = null;

    final pause = _pause;

    if (pause != null && !pause.isCompleted) pause.complete();
  }

  Future<ScanOutcome> run() async {
    final watch = Stopwatch()..start();
    final clock = _clock ?? () => watch.elapsed;
    final start = clock();
    Duration elapsed() => clock() - start;

    final frames = <ScanFrameRecord>[];
    final qualities = <FrameQuality>[];
    final recent = <({CameraFrame frame, double sharpness, Duration at})>[];
    CameraFrame? lastFrame;
    BarcodeResult? hit;
    // A code that is not a product code, kept in case no product code follows.
    BarcodeResult? other;
    var deadline = budget;
    var timeouts = 0;
    var torchOn = false;
    var torchUsed = false;

    Future<void> setTorch(bool on) async {
      final t = torch;

      if (t == null || !t.torchSupported) return;

      try {
        await t.setTorch(on);
        torchOn = on;
        torchUsed = torchUsed || on;
      } catch (_) {
        // No torch is not an error: the scan carries on in the dark.
      }
    }

    try {
      while (!isCancelled && hit == null) {
        final left = deadline - elapsed();

        // The first frame is always taken, whatever the budget.
        if (frames.isNotEmpty && left <= Duration.zero) break;

        final captureWatch = Stopwatch()..start();
        final CameraFrame? frame;

        try {
          frame = await _captureOrCancel(
            frames.isEmpty || left > frameTimeout ? frameTimeout : left,
          );
        } on TimeoutException {
          // Without any frame the caller reports the camera failure as before.
          if (frames.isEmpty && lastFrame == null) rethrow;

          timeouts++;

          if (timeouts >= kScanMaxTimeouts) break;

          continue;
        } catch (_) {
          // A code already seen must not be lost with a failing camera.
          if (other == null) rethrow;

          break;
        }

        if (frame == null) break; // cancelled while waiting

        timeouts = 0;
        lastFrame = frame;

        final captureMs = captureWatch.elapsedMilliseconds;
        final scanWatch = Stopwatch()..start();
        var scanMs = 0;
        var scanError = false;
        List<BarcodeResult> found = const [];

        final scanning = () async {
          try {
            found = await scan(frame!.jpegBytes);
          } catch (_) {
            scanError = true;
          }

          scanMs = scanWatch.elapsedMilliseconds;
        }();
        final measuring = _measure(frame.jpegBytes);

        await Future.wait<void>([scanning, measuring.then((_) {})]);

        final measure = await measuring;
        final q = measure?.quality;

        if (q != null) qualities.add(q);

        final now = elapsed();

        recent
          ..removeWhere((r) => now - r.at > kScanKeepAge)
          ..add((frame: frame, sharpness: q?.blurScore ?? 0, at: now));

        final best = preferredBarcode(found);

        if (best != null && best.isProductCode) {
          hit = best;
        } else if (best != null && other == null) {
          other = best;

          final until = elapsed() + productWait;

          if (until < deadline) deadline = until;
        }

        final record = ScanFrameRecord(
          index: frames.length + 1,
          blur: q?.blurScore,
          brightness: q?.meanBrightness,
          glare: q?.glareRatio,
          kind: q?.kind.name ?? '-',
          captureMs: captureMs,
          scanMs: scanMs,
          analysisMs: measure?.ms ?? 0,
          result: scanError
              ? 'hata'
              : hit != null
              ? 'bulundu'
              : best != null
              ? 'diger'
              : 'yok',
        );

        frames.add(record);
        _logFrame(record);

        if (hit != null || isCancelled) break;

        if (q != null && !torchOn) {
          final lastTwo = qualities.length >= 2
              ? qualities.sublist(qualities.length - 2)
              : const <FrameQuality>[];

          if (lastTwo.length == 2 && lastTwo.every((x) => x.isDark)) {
            await setTorch(true);
          }
        }

        final hint = guidance.next(recent: qualities, elapsed: elapsed());

        if (hint != null) {
          log?.call(
            '[SCAN] oturum=$id ipucu=${scanHintCode(hint)} '
            'sn=${elapsed().inSeconds}',
          );
          onHint(hint);
        }

        final pause = deadline - elapsed();

        if (pause <= Duration.zero) break;

        await _pauseFor(pause < spacing ? pause : spacing);
      }
    } finally {
      if (torchOn) await setTorch(false);
    }

    if (!isCancelled) hit ??= other;

    final total = elapsed();

    recent.sort((a, b) => b.sharpness.compareTo(a.sharpness));

    log?.call(
      '[SCAN] oturum=$id sonuc=${hit != null
          ? 'bulundu'
          : isCancelled
          ? 'iptal'
          : 'yok'} kare=${frames.length} toplam_ms=${total.inMilliseconds} '
      'meshale=${torchUsed ? 'kullanildi' : 'yok'}',
    );

    return ScanOutcome(
      hit: hit,
      lastFrame: lastFrame,
      sharpest: [for (final r in recent.take(kScanKeepFrames)) r.frame],
      frames: frames,
      cancelled: isCancelled && hit == null,
      totalMs: total.inMilliseconds,
      torchUsed: torchUsed,
    );
  }

  Future<FrameQualityMeasure?> _measure(Uint8List jpeg) async {
    try {
      return await quality.measure(jpeg);
    } catch (_) {
      return null;
    }
  }

  /// The capture, or null as soon as the session is cancelled (the abandoned
  /// capture ends by its own timeout; its outcome is ignored).
  Future<CameraFrame?> _captureOrCancel(Duration timeout) {
    final captured = capture(timeout);

    unawaited(captured.then<void>((_) {}, onError: (Object _) {}));

    return Future.any<CameraFrame?>([
      captured,
      _cancelled.future.then<CameraFrame?>((_) => null),
    ]);
  }

  Future<void> _pauseFor(Duration duration) {
    if (isCancelled || duration <= Duration.zero) return Future<void>.value();

    final pause = Completer<void>();

    _pause = pause;
    _pauseTimer = Timer(duration, () {
      if (!pause.isCompleted) pause.complete();
    });

    return pause.future;
  }

  void _logFrame(ScanFrameRecord r) => log?.call(
    '[SCAN] oturum=$id kare=${r.index} '
    'bulaniklik=${r.blur?.toStringAsFixed(1) ?? '-'} '
    'parlaklik=${r.brightness?.toStringAsFixed(1) ?? '-'} '
    'parlama=${r.glare?.toStringAsFixed(3) ?? '-'} sinif=${r.kind} '
    'yakalama_ms=${r.captureMs} tarama_ms=${r.scanMs} '
    'analiz_ms=${r.analysisMs} sonuc=${r.result}',
  );
}
