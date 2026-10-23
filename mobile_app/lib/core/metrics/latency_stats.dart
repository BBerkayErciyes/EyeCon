class LatencyStats {
  final int count;
  final Duration min;
  final Duration p50;
  final Duration p95;
  final Duration max;
  final Duration mean;

  const LatencyStats._({
    required this.count,
    required this.min,
    required this.p50,
    required this.p95,
    required this.max,
    required this.mean,
  });

  factory LatencyStats.from(List<Duration> samples) {
    if (samples.isEmpty) {
      throw ArgumentError('En az bir örnek gerekli.');
    }

    final sorted = [...samples]..sort();
    final totalMicros = sorted.fold<int>(0, (sum, d) => sum + d.inMicroseconds);

    return LatencyStats._(
      count: sorted.length,
      min: sorted.first,
      p50: _percentile(sorted, 0.50),
      p95: _percentile(sorted, 0.95),
      max: sorted.last,
      mean: Duration(microseconds: totalMicros ~/ sorted.length),
    );
  }

  /// En yakın sıra (nearest-rank) yöntemi.
  static Duration _percentile(List<Duration> sorted, double fraction) {
    final rank = (fraction * sorted.length).ceil().clamp(1, sorted.length);
    return sorted[rank - 1];
  }

  @override
  String toString() {
    String ms(Duration d) => (d.inMicroseconds / 1000).toStringAsFixed(1);

    return 'n=$count  p50=${ms(p50)} ms  p95=${ms(p95)} ms  '
        'ort=${ms(mean)} ms  min=${ms(min)}  max=${ms(max)}';
  }
}
