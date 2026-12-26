import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/thermal_policy_reference.dart';

/// Runs the firmware's 1 Hz loop on a fake clock: sample, median of the last 3,
/// step. Returns the state after the whole temperature series.
ThermalRefState _run(
  List<int> temps, {
  ThermalRefState start = const ThermalRefState(ThermalRefLevel.normal, 0),
  void Function(int second, ThermalRefState state)? onTick,
}) {
  var state = start;

  fakeAsync((async) {
    final history = <int>[];
    var second = 0;

    Timer.periodic(const Duration(seconds: 1), (timer) {
      if (second >= temps.length) {
        timer.cancel();

        return;
      }

      final t = temps[second];

      if (history.isEmpty) history.addAll([t, t, t]);
      if (history.isNotEmpty && second > 0) {
        history
          ..removeAt(0)
          ..add(t);
      }

      state = step(
        state,
        median3(history[0], history[1], history[2]),
        async.elapsed.inMilliseconds,
      );
      onTick?.call(second, state);
      second++;
    });

    async.elapse(Duration(seconds: temps.length + 1));
  });

  return state;
}

void main() {
  group('levelForTemp (entry thresholds 70 / 75 / 80, provisional)', () {
    test('boundaries', () {
      expect(levelForTemp(69), ThermalRefLevel.normal);
      expect(levelForTemp(70), ThermalRefLevel.warming);
      expect(levelForTemp(74), ThermalRefLevel.warming);
      expect(levelForTemp(75), ThermalRefLevel.hot);
      expect(levelForTemp(79), ThermalRefLevel.hot);
      expect(levelForTemp(80), ThermalRefLevel.critical);
    });
  });

  group('level actions', () {
    test('warming caps the stream at 5 fps and keeps the JPEG quality', () {
      expect(warmingThrottles, isTrue);
      expect(warmingFps, 5);
      expect(warmingQualityAdd, 0);
    });

    test('protection mode (camera off) from HOT up, never below', () {
      expect(cameraOffAt(ThermalRefLevel.normal), isFalse);
      expect(cameraOffAt(ThermalRefLevel.warming), isFalse);
      expect(cameraOffAt(ThermalRefLevel.hot), isTrue);
      expect(cameraOffAt(ThermalRefLevel.critical), isTrue);
    });
  });

  group('median3', () {
    test('every ordering returns the middle value', () {
      for (final p in [
        [1, 2, 3],
        [1, 3, 2],
        [2, 1, 3],
        [2, 3, 1],
        [3, 1, 2],
        [3, 2, 1],
        [5, 5, 9],
        [9, 5, 5],
      ]) {
        final expected = ([...p]..sort())[1];

        expect(median3(p[0], p[1], p[2]), expected, reason: '$p');
      }
    });
  });

  group('step', () {
    const normal = ThermalRefState(ThermalRefLevel.normal, 0);

    test('rising is immediate and may skip levels', () {
      expect(step(normal, 71, 1000).level, ThermalRefLevel.warming);
      expect(step(normal, 82, 1000).level, ThermalRefLevel.critical);
      expect(step(normal, 82, 1000).sinceMs, 1000);
    });

    test('no fall before 30 s, then it falls at 30 s', () {
      const warming = ThermalRefState(ThermalRefLevel.warming, 0);

      expect(step(warming, 50, 29999).level, ThermalRefLevel.warming);
      expect(step(warming, 50, 30000).level, ThermalRefLevel.normal);
    });

    test('hysteresis: needs 4 C below the entry threshold', () {
      const warming = ThermalRefState(ThermalRefLevel.warming, 0);

      expect(step(warming, 66, 60000).level, ThermalRefLevel.warming);
      expect(step(warming, 65, 60000).level, ThermalRefLevel.normal);

      const hot = ThermalRefState(ThermalRefLevel.hot, 0);

      expect(step(hot, 71, 60000).level, ThermalRefLevel.hot);
      expect(step(hot, 70, 60000).level, ThermalRefLevel.warming);

      const critical = ThermalRefState(ThermalRefLevel.critical, 0);

      expect(step(critical, 76, 60000).level, ThermalRefLevel.critical);
      expect(step(critical, 75, 60000).level, ThermalRefLevel.hot);
    });

    test('falls one level at a time and each fall restarts the 30 s', () {
      const critical = ThermalRefState(ThermalRefLevel.critical, 0);
      final hot = step(critical, 40, 30000);

      expect(hot.level, ThermalRefLevel.hot);
      expect(step(hot, 40, 31000).level, ThermalRefLevel.hot);
      expect(step(hot, 40, 60000).level, ThermalRefLevel.warming);
    });
  });

  group('1 Hz loop on a fake clock', () {
    test('a single spike sample is removed by the 3-sample median', () {
      final temps = [...List.filled(5, 55), 90, ...List.filled(5, 55)];
      final seen = <ThermalRefLevel>{};

      _run(temps, onTick: (_, state) => seen.add(state.level));

      expect(seen, {ThermalRefLevel.normal});
    });

    test('two high samples in a row do raise the level', () {
      final state = _run([55, 55, 85, 85, 85]);

      expect(state.level, ThermalRefLevel.critical);
    });

    test('a reading oscillating around 70 does not chatter', () {
      final temps = [for (var i = 0; i < 120; i++) i.isEven ? 69 : 71];
      final changes = <int>[];
      var last = ThermalRefLevel.normal;

      _run(
        temps,
        onTick: (second, state) {
          if (state.level != last) {
            changes.add(second);
            last = state.level;
          }
        },
      );

      expect(changes.length, lessThanOrEqualTo(1));
    });

    test('cools down only after 30 s at the new low reading', () {
      final temps = [
        ...List.filled(5, 72), // warming
        ...List.filled(60, 40),
      ];
      final fallAt = <int>[];
      var last = ThermalRefLevel.normal;

      _run(
        temps,
        onTick: (second, state) {
          if (state.level != last) {
            if (state.level == ThermalRefLevel.normal) fallAt.add(second);
            last = state.level;
          }
        },
      );

      // Entered warming around second 0 (ticks are 1 s apart, first at 1 s).
      expect(fallAt, hasLength(1));
      expect(fallAt.single, greaterThanOrEqualTo(30));
    });
  });
}
