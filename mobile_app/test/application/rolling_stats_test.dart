import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/diagnostics/rolling_stats.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';

RollingStats of(Iterable<int> values, {int capacity = 200}) =>
    values.fold(RollingStats.empty(capacity: capacity), (s, v) => s.add(v));

void main() {
  group('RollingStats', () {
    test('empty: no values, summary says veri yok', () {
      const s = RollingStats.empty();

      expect(s.count, 0);
      expect(s.min, isNull);
      expect(s.max, isNull);
      expect(s.mean, isNull);
      expect(s.p50, isNull);
      expect(s.p95, isNull);
      expect(s.summary(), 'veri yok');
    });

    test('single sample', () {
      final s = of([120]);

      expect(
        [s.count, s.min, s.max, s.mean, s.p50, s.p95],
        [1, 120, 120, 120.0, 120, 120],
      );
    });

    test('overflow: N+1 drops the oldest, totalAdded keeps counting', () {
      final s = of(List.generate(201, (i) => i + 1));

      expect(s.count, 200);
      expect(s.totalAdded, 201);
      expect(s.min, 2);
      expect(s.max, 201);
    });

    test('add does not mutate the previous value', () {
      const a = RollingStats.empty();
      final b = a.add(5);

      expect(a.count, 0);
      expect(b.count, 1);
    });

    test('percentiles use nearest rank', () {
      final s = of(List.generate(100, (i) => i + 1));

      expect(s.p50, 50);
      expect(s.p95, 95);
      expect(s.percentile(100), 100);
      expect(s.percentile(1), 1);
      expect(of([10, 20, 30, 40]).p50, 20);
      expect(of([30, 10, 20]).p95, 30);
    });

    test('mean and min/max', () {
      final s = of([10, 20, 60]);

      expect(s.mean, 30.0);
      expect(s.min, 10);
      expect(s.max, 60);
      expect(s.summary(), 'n=3 min=10 maks=60 ort=30 p50=20 p95=60');
    });
  });

  group('CaptureStats', () {
    CaptureStats rec(CaptureStats s, int ms, {bool timedOut = false}) =>
        s.record(Duration(milliseconds: ms), timedOut: timedOut);

    test('thresholds come from the protocol values', () {
      expect(kAppCaptureTimeout, kSrsCaptureTarget);
      expect(kTextCaptureTimeout, greaterThan(kAppCaptureTimeout));
      expect(TextReadingController.frameTimeout, kTextCaptureTimeout);
    });

    test('empty: no rate', () {
      const s = CaptureStats();

      expect(s.total, 0);
      expect(s.timeoutRate, isNull);
      expect(s.rateText(), 'veri yok');
    });

    test('totals, timeout rate and threshold counters', () {
      var s = const CaptureStats();

      s = rec(s, 1500);
      s = rec(s, 2000); // exactly the target: not over
      s = rec(s, 2001); // over the SRS target only
      s = rec(s, 3999);
      s = rec(s, 4000, timedOut: true);

      expect(s.completed, 4);
      expect(s.timeouts, 1);
      expect(s.total, 5);
      expect(s.timeoutRate, 0.2);
      expect(s.rateText(), '%20.0');
      expect(s.overSrsTarget, 3); // 2001, 3999, timeout
      expect(s.overAppTimeout, 1); // timeout only
      expect(s.durations.count, 4); // the timeout is not a duration sample
      expect(s.durations.max, 3999);
    });

    test(
      'a completed capture at the 4 s limit counts as over the app limit',
      () {
        final s = rec(const CaptureStats(), 4000);

        expect(s.overAppTimeout, 1);
        expect(s.timeouts, 0);
      },
    );
  });
}
