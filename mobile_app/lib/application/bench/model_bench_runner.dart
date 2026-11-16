import 'dart:typed_data';

import '../../core/metrics/latency_stats.dart';
import '../../domain/ports/object_detector_port.dart';
import 'model_comparison.dart' show BenchTarget;

/// One detected class on the measured frame (name and confidence only).
class BenchClassHit {
  final String className;
  final double confidence;

  const BenchClassHit(this.className, this.confidence);
}

/// Result of one variant in one round ("ileri" or "ters").
class ModelBenchRow {
  /// File stem, e.g. `yolo26n_int8`.
  final String variant;
  final String round;

  /// Timed inferences that produced a result / that were dropped (detector busy).
  final int measured;
  final int skipped;

  /// Median and p95 of the model inference time; null when nothing was measured.
  final Duration? median;
  final Duration? p95;

  /// Detections of the first measured inference (same frame every time).
  final int detectionCount;
  final double meanTopConfidence;
  final List<BenchClassHit> classes;

  /// Set when this variant failed; the runner moved on to the next one.
  final String? error;

  const ModelBenchRow({
    required this.variant,
    required this.round,
    this.measured = 0,
    this.skipped = 0,
    this.median,
    this.p95,
    this.detectionCount = 0,
    this.meanTopConfidence = 0,
    this.classes = const [],
    this.error,
  });

  bool get failed => error != null;

  /// `chair 0.71, tv 0.55 (+2)`: strongest [max] classes, highest confidence first.
  String classSummary({int max = 6}) {
    if (classes.isEmpty) return '-';

    final shown = classes
        .take(max)
        .map((c) => '${c.className} ${c.confidence.toStringAsFixed(2)}')
        .join(', ');
    final rest = classes.length - max;

    return rest > 0 ? '$shown (+$rest)' : shown;
  }
}

/// Progress of a running measurement: [done] of [total] steps (one step is
/// one variant in one round).
typedef ModelBenchProgress = void Function(int done, int total, String label);

/// Measures every variant on ONE in-memory frame: [warmup] untimed plus
/// [measures] timed inferences per variant, first in the given order
/// ("ileri"), then in REVERSE order ("ters") so a warm-up or thermal effect
/// shows as a difference between the two rounds of the same variant.
///
/// One inference at a time; the previous variant's detector is disposed before
/// the next one is created. A failing variant is reported and skipped.
/// Logs `[MODEL-BENCH]` lines with variant name, round and numbers only.
class ModelBenchRunner {
  final ObjectDetectorPort Function(String assetPath) _detectorFor;
  final void Function(String line) _log;
  final int warmup;
  final int measures;

  ModelBenchRunner({
    required ObjectDetectorPort Function(String assetPath) detectorFor,
    required void Function(String line) log,
    this.warmup = 3,
    this.measures = 15,
  }) : _detectorFor = detectorFor,
       _log = log {
    if (warmup < 0) throw ArgumentError('warmup >= 0 olmalı.');
    if (measures < 1) throw ArgumentError('measures >= 1 olmalı.');
  }

  /// Rows completed so far are returned when [isCancelled] turns true; the
  /// variant being measured at that moment is dropped (no partial row).
  Future<List<ModelBenchRow>> run({
    required Uint8List jpeg,
    required List<BenchTarget> targets,
    bool Function()? isCancelled,
    ModelBenchProgress? onProgress,
    void Function(ModelBenchRow row)? onRow,
  }) async {
    final rows = <ModelBenchRow>[];
    final rounds = <(String, List<BenchTarget>)>[
      ('ileri', targets),
      ('ters', targets.reversed.toList()),
    ];
    final total = targets.length * 2;
    var done = 0;

    _log(
      '[MODEL-BENCH] başladı varyant=${targets.length} '
      'ısınma=$warmup ölçüm=$measures',
    );

    for (final (round, list) in rounds) {
      for (final target in list) {
        if (isCancelled?.call() ?? false) {
          _log('[MODEL-BENCH] iptal tamamlanan=$done/$total');

          return rows;
        }

        final stem = target.name.split('/').last;

        onProgress?.call(done, total, '$stem ($round)');

        final row = await _measure(jpeg, target, stem, round, isCancelled);

        if (row == null) {
          _log('[MODEL-BENCH] iptal tamamlanan=$done/$total');

          return rows;
        }

        rows.add(row);
        onRow?.call(row);
        done++;
      }
    }

    onProgress?.call(done, total, 'bitti');
    _log('[MODEL-BENCH] bitti satır=${rows.length}');

    return rows;
  }

  /// Null when cancelled midway.
  Future<ModelBenchRow?> _measure(
    Uint8List jpeg,
    BenchTarget target,
    String stem,
    String round,
    bool Function()? isCancelled,
  ) async {
    final detector = _detectorFor(target.assetPath);

    try {
      await detector.initialize();

      final samples = <Duration>[];
      var skipped = 0;
      var sumTop = 0.0;
      var firstCount = 0;
      var classes = const <BenchClassHit>[];

      for (var i = 0; i < warmup + measures; i++) {
        if (isCancelled?.call() ?? false) return null;

        final result = await detector.detect(jpeg);

        if (i < warmup) continue;

        if (result == null) {
          skipped++;
          continue;
        }

        if (samples.isEmpty) {
          firstCount = result.detections.length;
          classes = [
            for (final d in result.detections)
              BenchClassHit(d.className, d.confidence),
          ]..sort((a, b) => b.confidence.compareTo(a.confidence));
        }

        samples.add(result.timings.inference);
        sumTop += result.detections.fold<double>(
          0,
          (best, d) => d.confidence > best ? d.confidence : best,
        );
      }

      if (samples.isEmpty) {
        _log(
          '[MODEL-BENCH] varyant=$stem tur=$round ölçülemedi atlanan=$skipped',
        );

        return ModelBenchRow(
          variant: stem,
          round: round,
          skipped: skipped,
          error: 'ölçülemedi',
        );
      }

      final stats = LatencyStats.from(samples);
      final row = ModelBenchRow(
        variant: stem,
        round: round,
        measured: samples.length,
        skipped: skipped,
        median: stats.p50,
        p95: stats.p95,
        detectionCount: firstCount,
        meanTopConfidence: sumTop / samples.length,
        classes: classes,
      );

      _log(
        '[MODEL-BENCH] varyant=$stem tur=$round n=${row.measured} '
        'atlanan=$skipped medyan=${_ms(row.median!)} ms p95=${_ms(row.p95!)} ms '
        'tespit=$firstCount ort-güven=${row.meanTopConfidence.toStringAsFixed(2)}',
      );

      return row;
    } catch (_) {
      // The error text can carry file paths; only the fact is logged.
      _log('[MODEL-BENCH] varyant=$stem tur=$round HATA');

      return ModelBenchRow(variant: stem, round: round, error: 'hata');
    } finally {
      try {
        await detector.dispose();
      } catch (_) {}
    }
  }

  static String _ms(Duration d) => (d.inMicroseconds / 1000).toStringAsFixed(0);
}
