import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile_app/application/dev/dev_monitor.dart';
import 'package:mobile_app/application/diagnostics/diagnostics.dart';
import 'package:mobile_app/data/mocks/dev_mock_source.dart';

void main() {
  group('mockTofMm', () {
    test('is a deterministic triangle wave inside [min, max]', () {
      expect(mockTofMm(0), 150);
      expect(mockTofMm(7), 2800);
      expect(mockTofMm(14), 150);
      expect(mockTofMm(3.5), mockTofMm(3.5));

      for (var t = 0.0; t < 30; t += 0.37) {
        final mm = mockTofMm(t);

        expect(mm, inInclusiveRange(150, 2800));
      }
    });
  });

  group('DevMockSource through DevMonitor', () {
    test('produces ToF, frames, status and button entries, labelled MOCK', () {
      fakeAsync((async) {
        var now = DateTime(2026, 12, 6, 12);

        DateTime clock() => now;

        final source = DevMockSource(clock: clock)..start();
        final monitor = DevMonitor(
          feed: source.asFeed(),
          clock: clock,
          log: DiagnosticsLog(clock: clock),
        );

        // Advance both the fake timers and the injected clock together.
        for (var i = 0; i < 120; i++) {
          async.elapse(const Duration(milliseconds: 100));
          now = now.add(const Duration(milliseconds: 100));
        }

        final s = monitor.snapshot();

        expect(s.isMock, isTrue);
        expect(s.sourceLabel, 'MOCK');
        expect(s.tofA.hasData, isTrue);
        expect(s.tofB.hasData, isTrue);
        expect(s.tofA.stale, isFalse);
        expect(s.framesReceived, greaterThan(30));
        expect(s.frameFps, closeTo(5.0, 1.0));
        expect(s.lastFrame, isNotNull);
        expect(s.buttons, isNotEmpty);
        expect(s.status?.batteryPercent, 76);

        monitor.dispose();
        source.dispose();
        async.flushMicrotasks();
      });
    });
  });
}
