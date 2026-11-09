/// App-side capture timeout (decision D8, `docs/device_protocol_v2.md` §7.8). The
/// capture controllers use the same value as their default `frameTimeout`.
const Duration kAppCaptureTimeout = Duration(seconds: 4);

/// SRS transfer target for one on-demand capture
/// (`docs/device_protocol_v2.md` D8, `docs/srs_v1_1_notes.md`).
const Duration kSrsCaptureTarget = Duration(seconds: 2);

/// Immutable statistics over the last [capacity] integer samples (default 200).
/// Memory is bounded: [add] returns a new value holding at most [capacity]
/// samples, oldest dropped first. No clock, no I/O.
class RollingStats {
  static const int defaultCapacity = 200;

  final int capacity;
  final List<int> _samples;

  /// Samples ever added, including the ones that fell out of the window.
  final int totalAdded;

  const RollingStats._(this.capacity, this._samples, this.totalAdded);

  const RollingStats.empty({this.capacity = defaultCapacity})
    : _samples = const [],
      totalAdded = 0;

  /// Samples currently in the window.
  int get count => _samples.length;

  bool get isEmpty => _samples.isEmpty;

  RollingStats add(int sample) {
    final next = [..._samples, sample];

    if (next.length > capacity) next.removeRange(0, next.length - capacity);

    return RollingStats._(capacity, List.unmodifiable(next), totalAdded + 1);
  }

  int? get min => isEmpty ? null : _samples.reduce((a, b) => a < b ? a : b);

  int? get max => isEmpty ? null : _samples.reduce((a, b) => a > b ? a : b);

  double? get mean =>
      isEmpty ? null : _samples.fold<int>(0, (a, b) => a + b) / count;

  /// Nearest-rank percentile, [p] in 1..100; null when empty.
  int? percentile(int p) {
    if (isEmpty) return null;

    final sorted = [..._samples]..sort();
    final rank = (p.clamp(1, 100) * sorted.length / 100).ceil();

    return sorted[rank - 1];
  }

  int? get p50 => percentile(50);

  int? get p95 => percentile(95);

  /// One line, e.g. `n=3 min=10 maks=30 ort=20 p50=20 p95=30`, or `veri yok`.
  String summary() => isEmpty
      ? 'veri yok'
      : 'n=$count min=$min maks=$max ort=${mean!.round()} p50=$p50 p95=$p95';
}

/// Capture timing statistics. [durations] holds only the captures that
/// completed (a timed-out capture would add ~4 s and hide the real transfer
/// times); timeouts are counted separately.
///
/// Threshold counters (cumulative since the last reset):
/// - [overSrsTarget]: completed captures slower than [kSrsCaptureTarget], plus
///   every timeout.
/// - [overAppTimeout]: timeouts, plus completed captures at or above
///   [kAppCaptureTimeout] (a result racing the timer).
class CaptureStats {
  final RollingStats durations;
  final int timeouts;
  final int overSrsTarget;
  final int overAppTimeout;

  const CaptureStats({
    this.durations = const RollingStats.empty(),
    this.timeouts = 0,
    this.overSrsTarget = 0,
    this.overAppTimeout = 0,
  });

  int get completed => durations.totalAdded;

  int get total => completed + timeouts;

  /// 0..1, or null before the first capture.
  double? get timeoutRate => total == 0 ? null : timeouts / total;

  CaptureStats record(Duration elapsed, {required bool timedOut}) {
    final over = timedOut || elapsed > kSrsCaptureTarget;
    final overApp = timedOut || elapsed >= kAppCaptureTimeout;

    return CaptureStats(
      durations: timedOut ? durations : durations.add(elapsed.inMilliseconds),
      timeouts: timeouts + (timedOut ? 1 : 0),
      overSrsTarget: overSrsTarget + (over ? 1 : 0),
      overAppTimeout: overAppTimeout + (overApp ? 1 : 0),
    );
  }

  String rateText() {
    final r = timeoutRate;

    return r == null ? 'veri yok' : '%${(r * 100).toStringAsFixed(1)}';
  }
}
