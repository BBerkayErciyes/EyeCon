import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/core/metrics/latency_stats.dart';

void main() {
  test('p50/p95 en yakın sıra yöntemiyle hesaplanır', () {
    final stats = LatencyStats.from([
      for (var ms = 100; ms >= 1; ms--) Duration(milliseconds: ms),
    ]);

    expect(stats.count, 100);
    expect(stats.min, const Duration(milliseconds: 1));
    expect(stats.p50, const Duration(milliseconds: 50));
    expect(stats.p95, const Duration(milliseconds: 95));
    expect(stats.max, const Duration(milliseconds: 100));
  });

  test('boş örnek listesi hata verir', () {
    expect(() => LatencyStats.from([]), throwsArgumentError);
  });
}
