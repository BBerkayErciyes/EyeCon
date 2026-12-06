import 'package:flutter_test/flutter_test.dart';

import 'package:mobile_app/application/dev/button_log.dart';
import 'package:mobile_app/application/dev/dev_recorder.dart';
import 'package:mobile_app/application/dev/dev_monitor.dart';
import 'package:mobile_app/application/dev/fps_meter.dart';
import 'package:mobile_app/application/dev/session_csv.dart';
import 'package:mobile_app/application/dev/tof_tracker.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/dev_feed.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';

void main() {
  final t0 = DateTime(2026, 12, 6, 12);

  group('FpsMeter', () {
    test('is null with fewer than two events', () {
      final m = FpsMeter();

      expect(m.fps(t0), isNull);
      m.record(t0);
      expect(m.fps(t0), isNull);
    });

    test('computes events per second over the window', () {
      final m = FpsMeter();

      // 11 events, 100 ms apart: 10 intervals in 1.0 s = 10 fps.
      for (var i = 0; i <= 10; i++) {
        m.record(t0.add(Duration(milliseconds: i * 100)));
      }

      expect(m.fps(t0.add(const Duration(seconds: 1))), closeTo(10.0, 1e-9));
      expect(m.total, 11);
    });

    test('drops old events and goes back to null when the stream stalls', () {
      final m = FpsMeter();

      m.record(t0);
      m.record(t0.add(const Duration(milliseconds: 100)));
      expect(m.fps(t0.add(const Duration(milliseconds: 100))), isNotNull);
      expect(m.fps(t0.add(const Duration(seconds: 5))), isNull);
    });

    test('reset clears events and the total', () {
      final m = FpsMeter()
        ..record(t0)
        ..record(t0.add(const Duration(milliseconds: 50)));

      m.reset();
      expect(m.total, 0);
      expect(m.fps(t0), isNull);
    });
  });

  group('ToFTracker', () {
    DistanceReading reading(
      TofSide side,
      int mm,
      DateTime at, {
      RangeStatus status = RangeStatus.valid,
    }) => DistanceReading(
      side: side,
      status: status,
      distanceMm: mm,
      timestamp: at,
    );

    test('no data before the first message', () {
      final v = ToFTracker(TofSide.right).view(t0);

      expect(v.hasData, isFalse);
      expect(v.stale, isTrue);
      expect(v.meters, isNull);
      expect(v.expected, isNull);
    });

    test('ignores the other side and tracks age', () {
      final tracker = ToFTracker(TofSide.right)
        ..update(reading(TofSide.left, 900, t0))
        ..update(reading(TofSide.right, 1234, t0));

      final v = tracker.view(t0.add(const Duration(milliseconds: 120)));

      expect(v.distanceMm, 1234);
      expect(v.meters, 1.234);
      expect(v.age, const Duration(milliseconds: 120));
      expect(v.stale, isFalse);
      expect(tracker.count, 1);
    });

    test('becomes stale after 0.5 s without data', () {
      final tracker = ToFTracker(TofSide.right)
        ..update(reading(TofSide.right, 500, t0));

      expect(
        tracker.view(t0.add(const Duration(milliseconds: 500))).stale,
        isFalse,
      );
      expect(
        tracker.view(t0.add(const Duration(milliseconds: 501))).stale,
        isTrue,
      );
      expect(tracker.view(t0.add(const Duration(seconds: 2))).expected, isNull);
    });

    test('an invalid status has no expected duty', () {
      final tracker = ToFTracker(TofSide.left)
        ..update(reading(TofSide.left, 800, t0, status: RangeStatus.invalid));

      final v = tracker.view(t0);

      expect(v.valid, isFalse);
      expect(v.expected, isNull);
    });
  });

  group('expectedDuty (40 + 60 * (2.0 - d) / 1.8)', () {
    test('40 percent at 2.0 m is the hold edge, formula just inside', () {
      expect(expectedDuty(2.0).zone, DutyZone.hold);
      expect(expectedDuty(2.0).percent, isNull);
      expect(expectedDuty(1.99).percent, 40);
    });

    test('100 percent at 0.2 m and closer', () {
      expect(expectedDuty(0.2).percent, 100);
      expect(expectedDuty(0.05).zone, DutyZone.max);
      expect(expectedDuty(0.05).percent, 100);
    });

    test('linear in between', () {
      // d = 1.1: 40 + 60 * 0.9 / 1.8 = 70
      expect(expectedDuty(1.1).percent, 70);
      // d = 0.87: 40 + 60 * 1.13 / 1.8 = 77.67 -> 78
      expect(expectedDuty(0.87).percent, 78);
      expect(expectedDuty(0.87).zone, DutyZone.ramp);
    });

    test('hold zone has no number, above 2.5 m is off', () {
      expect(expectedDuty(2.2).zone, DutyZone.hold);
      expect(expectedDuty(2.2).percent, isNull);
      expect(expectedDuty(2.5).zone, DutyZone.hold);
      expect(expectedDuty(2.51).zone, DutyZone.off);
      expect(expectedDuty(2.51).percent, 0);
    });
  });

  group('ButtonLog', () {
    ButtonEvent button(ButtonGesture g, ButtonSide s, int sec) => ButtonEvent(
      gesture: g,
      side: s,
      at: t0.add(Duration(seconds: sec)),
    );

    test('keeps the newest first and counts per side and gesture', () {
      final log = ButtonLog()
        ..addButton(button(ButtonGesture.single, ButtonSide.left, 1))
        ..addButton(button(ButtonGesture.double, ButtonSide.right, 2))
        ..addButton(button(ButtonGesture.single, ButtonSide.right, 3));

      expect(log.entries.first.kind, ButtonKind.single);
      expect(log.entries.first.side, ButtonSide.right);
      expect(log.countOfSide(ButtonSide.right), 2);
      expect(log.countOfSide(ButtonSide.left), 1);
      expect(log.countOfKind(ButtonKind.single), 2);
      expect(log.total, 3);
    });

    test('is bounded to 30 entries but counters keep counting', () {
      final log = ButtonLog();

      for (var i = 0; i < 45; i++) {
        log.addButton(button(ButtonGesture.single, ButtonSide.left, i));
      }

      expect(log.entries.length, ButtonLog.capacity);
      expect(log.entries.length, 30);
      expect(log.total, 45);
      // The oldest 15 were dropped: the last entry is event number 15.
      expect(log.entries.last.at, t0.add(const Duration(seconds: 15)));
    });

    test('hold time is never invented and actions are labelled by gesture', () {
      final log = ButtonLog()
        ..addButton(button(ButtonGesture.triple, ButtonSide.left, 1))
        ..addSos(SosEvent(at: t0.add(const Duration(seconds: 2))));

      expect(log.entries.every((e) => e.holdSeconds == null), isTrue);
      expect(log.entries.first.kind, ButtonKind.sosHold);
      expect(log.entries.first.side, isNull);
      expect(log.entries.first.expectedAction, contains('kuru'));
      expect(log.entries.last.expectedAction, 'mod döngüsü');
      // SOS is not a button press: per-side counters stay untouched.
      expect(log.countOfSide(ButtonSide.left), 1);
    });
  });

  group('CsvRedactor', () {
    test('masks the SSID, IPv4 addresses and password values', () {
      final r = CsvRedactor(secrets: ['EyeCon-554C']);
      final out = r.sanitize(
        'joined eyecon-554c at 192.168.4.1:8765, password: hunter2 done',
      );

      expect(out, isNot(contains('554C')));
      expect(out.toLowerCase(), isNot(contains('554c')));
      expect(out, isNot(contains('192.168')));
      expect(out, isNot(contains('hunter2')));
      expect(out, contains('[ssid]'));
      expect(out, contains('[gizli]'));
    });

    test('ignores empty secrets and leaves normal text alone', () {
      final r = CsvRedactor(secrets: ['', '  ']);

      expect(r.sanitize('A=1.234 B=0.870'), 'A=1.234 B=0.870');
    });
  });

  group('SessionCsv and DevRecorder', () {
    DevSnapshot snapshot(DateTime at, {int? mmA, int? mmB}) {
      final a = ToFTracker(kTofASide);
      final b = ToFTracker(kTofBSide);

      if (mmA != null) {
        a.update(
          DistanceReading(
            side: kTofASide,
            status: RangeStatus.valid,
            distanceMm: mmA,
            timestamp: at,
          ),
        );
      }
      if (mmB != null) {
        b.update(
          DistanceReading(
            side: kTofBSide,
            status: RangeStatus.valid,
            distanceMm: mmB,
            timestamp: at,
          ),
        );
      }

      return DevSnapshot(
        at: at,
        sourceLabel: 'MOCK',
        isMock: true,
        tofA: a.view(at),
        tofB: b.view(at),
        frameFps: 9.5,
        detectFps: null,
        framesReceived: 3,
        lastFrame: null,
        status: null,
        connection: null,
        link: null,
        buttons: const [],
        buttonCountsBySide: const {},
        buttonCountsByKind: const {},
      );
    }

    test('header and a row with empty cells for missing data', () {
      final csv = SessionCsv();

      // 1.2346 (not 1.2345: that double is 1.23449999..., which rounds down to 1.234).
      csv.addRow(elapsedSeconds: 1.5, tofAMeters: 1.2346, tofAStatus: 'valid');

      final lines = csv.text.trim().split('\n');

      expect(lines.first, SessionCsv.columns.join(','));
      expect(lines[1], '1.50,1.235,valid,,,,,,,');
      expect(csv.rows, 1);
    });

    test(
      'rows never contain an SSID, an IP or text from outside the numbers/enums',
      () {
        final rec = DevRecorder()..start(t0);

        rec.sample(
          snapshot(
            t0.add(const Duration(milliseconds: 250)),
            mmA: 900,
            mmB: 1500,
          ),
        );

        final text = rec.text;

        expect(text, contains('0.25,0.900,valid,1.500,valid,9.5,'));
        expect(RegExp(r'\d+\.\d+\.\d+\.\d+').hasMatch(text), isFalse);
      },
    );

    test('button events are joined into the next row once', () {
      final rec = DevRecorder()..start(t0);

      rec.noteButton(
        ButtonLogEntry(
          at: t0,
          side: ButtonSide.left,
          kind: ButtonKind.single,
          expectedAction: 'x',
        ),
      );
      rec.noteButton(
        ButtonLogEntry(
          at: t0,
          side: null,
          kind: ButtonKind.sosHold,
          expectedAction: 'x',
        ),
      );
      rec.sample(snapshot(t0.add(const Duration(milliseconds: 250))));
      rec.sample(snapshot(t0.add(const Duration(milliseconds: 500))));

      final rows = rec.text.trim().split('\n');

      expect(rows[1], endsWith('single_left+sosHold'));
      expect(rows[2].endsWith(','), isTrue);
    });

    test('is bounded and stop keeps the text for export', () {
      final csv = SessionCsv();

      for (var i = 0; i < SessionCsv.maxRows + 5; i++) {
        csv.addRow(elapsedSeconds: i.toDouble());
      }

      expect(csv.rows, SessionCsv.maxRows);
      expect(csv.full, isTrue);

      final rec = DevRecorder()..start(t0);

      rec.sample(snapshot(t0.add(const Duration(seconds: 1))));
      rec.stop();
      expect(rec.recording, isFalse);
      expect(rec.text.trim().split('\n').length, 2);
    });
  });
}
