import 'dart:typed_data';

import '../../core/metrics/latency_stats.dart';
import '../../domain/ports/object_detector_port.dart';

/// Benchmark için tek bir kare. `capture` kameradan alma süresidir (asset
/// karesinde sıfır); `width/height` 0 ise bilinmiyor.
class BenchFrame {
  final Uint8List jpeg;
  final Duration capture;
  final int width;
  final int height;

  const BenchFrame(
    this.jpeg, {
    this.capture = Duration.zero,
    this.width = 0,
    this.height = 0,
  });
}

class BenchmarkResult {
  final String label;
  final int frames;
  final int skipped;

  /// Yalnızca model çıkarımı (eklenti `predict` süresi) ve çağrının toplamı
  /// (JPEG çözme + ön/son işlem dahil).
  final LatencyStats? inference;
  final LatencyStats? total;

  /// Kamera yakalama süresi; asset karesinde yok.
  final LatencyStats? capture;

  final double meanTopConfidence;
  final double meanDetections;
  final double meanFrameKb;
  final String frameSize;

  /// Bayt; platform vermiyorsa null.
  final int? rssBytes;
  final int? peakRssBytes;

  const BenchmarkResult({
    required this.label,
    required this.frames,
    required this.skipped,
    required this.inference,
    required this.total,
    required this.capture,
    required this.meanTopConfidence,
    required this.meanDetections,
    required this.meanFrameKb,
    required this.frameSize,
    required this.rssBytes,
    required this.peakRssBytes,
  });

  String _ms(Duration d) => (d.inMicroseconds / 1000).toStringAsFixed(0);

  /// `[BENCH]` satırları (günlüğe ve ekrana).
  List<String> lines() {
    String stats(String name, LatencyStats? s) => s == null
        ? '$name -'
        : '$name p50=${_ms(s.p50)} p95=${_ms(s.p95)} ms';

    String mb(int? bytes) =>
        bytes == null ? '-' : '${(bytes / 1048576).toStringAsFixed(0)} MB';

    return [
      '[BENCH] $label kare=$frames atlanan=$skipped',
      '[BENCH] ${stats('çıkarım', inference)} | ${stats('toplam', total)}'
          '${capture == null ? '' : ' | ${stats('yakalama', capture)}'}',
      '[BENCH] kalite: ort. en yüksek güven=${meanTopConfidence.toStringAsFixed(2)} '
          'ort. tespit=${meanDetections.toStringAsFixed(1)} '
          'kare=$frameSize ort. ${meanFrameKb.toStringAsFixed(0)} KB',
      '[BENCH] bellek: rss=${mb(rssBytes)} tepe=${mb(peakRssBytes)}',
    ];
  }
}

/// N kareyi seçili modelden geçirip gecikme (p50/p95), kalite ve bellek ölçer.
/// Kare kaynağı ve bellek ölçümü dışarıdan verilir (testte sahte).
class ModelBenchmark {
  final ObjectDetectorPort _detector;
  final Future<BenchFrame> Function() _nextFrame;
  final void Function(String line) _log;
  final int? Function()? _rss;
  final int? Function()? _peakRss;

  ModelBenchmark({
    required ObjectDetectorPort detector,
    required Future<BenchFrame> Function() nextFrame,
    required void Function(String line) log,
    int? Function()? rss,
    int? Function()? peakRss,
  })  : _detector = detector,
        _nextFrame = nextFrame,
        _log = log,
        _rss = rss,
        _peakRss = peakRss;

  /// [warmup] kare ölçüme katılmaz (ilk çıkarım başlatma maliyeti taşır).
  Future<BenchmarkResult> run({
    required String label,
    int frames = 30,
    int warmup = 3,
  }) async {
    if (frames < 1) throw ArgumentError('En az 1 kare gerekli.');

    await _detector.initialize();

    final inference = <Duration>[];
    final total = <Duration>[];
    final capture = <Duration>[];
    var sumTop = 0.0;
    var sumDetections = 0;
    var sumBytes = 0;
    var skipped = 0;
    var width = 0;
    var height = 0;
    var cameraFrames = false;

    for (var i = 0; i < frames + warmup; i++) {
      final frame = await _nextFrame();
      final watch = Stopwatch()..start();
      final result = await _detector.detect(frame.jpeg);

      watch.stop();

      if (i < warmup) continue;

      if (result == null) {
        skipped++;
        continue;
      }

      inference.add(result.timings.inference);
      total.add(watch.elapsed);
      sumDetections += result.detections.length;
      sumTop += result.detections
          .fold<double>(0, (best, d) => d.confidence > best ? d.confidence : best);
      sumBytes += frame.jpeg.length;

      if (frame.capture > Duration.zero) {
        cameraFrames = true;
        capture.add(frame.capture);
      }

      width = frame.width;
      height = frame.height;
    }

    final measured = inference.length;
    final n = measured == 0 ? 1 : measured;

    final benchmark = BenchmarkResult(
      label: label,
      frames: measured,
      skipped: skipped,
      inference: measured == 0 ? null : LatencyStats.from(inference),
      total: measured == 0 ? null : LatencyStats.from(total),
      capture: cameraFrames ? LatencyStats.from(capture) : null,
      meanTopConfidence: sumTop / n,
      meanDetections: sumDetections / n,
      meanFrameKb: sumBytes / n / 1024,
      frameSize: width > 0 ? '${width}x$height' : '-',
      rssBytes: _rss?.call(),
      peakRssBytes: _peakRss?.call(),
    );

    benchmark.lines().forEach(_log);

    return benchmark;
  }
}
