import 'package:mock_esp32/saver_trigger.dart';
import 'package:test/test.dart';

/// Only the rules in docs/device_protocol_v2.md §4: trigger < 2.0 m, re-arm > 2.5 m,
/// 3 s cooldown per side starting when the burst ends.
void main() {
  late SaverTrigger t;

  int eval(
    int now, {
    int l = 4000,
    int r = 4000,
    int ls = 0,
    int rs = 0,
    bool burst = false,
  }) => t.evaluate(
    nowMs: now,
    leftMm: l,
    leftStatus: ls,
    rightMm: r,
    rightStatus: rs,
    burstActive: burst,
  );

  setUp(() => t = SaverTrigger());

  test('a side is not armed before it has read above the re-arm distance', () {
    expect(eval(0, l: 1500), 0, reason: 'unspecified initial state: not armed');
    expect(eval(10, l: 3000), 0);
    expect(eval(20, l: 1900), SaverTrigger.leftBit);
  });

  test('triggers strictly below 2.0 m', () {
    eval(0);
    expect(eval(10, l: 2000), 0, reason: '2.0 m exactly is not below');
    expect(eval(20, l: 1999), SaverTrigger.leftBit);
  });

  test('hysteresis: no new trigger until the side read above 2.5 m', () {
    eval(0);
    expect(eval(10, l: 1500), SaverTrigger.leftBit);
    t.burstEnded(100, SaverTrigger.leftBit);

    expect(
      eval(5000, l: 2400),
      0,
      reason: 'back in range but never above 2.5 m',
    );
    expect(eval(5010, l: 1800), 0);
    expect(eval(5020, l: 2500), 0, reason: '2.5 m exactly does not re-arm');
    expect(eval(5030, l: 1800), 0);
    expect(eval(5040, l: 2501), 0, reason: 're-arm itself triggers nothing');
    expect(eval(5050, l: 1800), SaverTrigger.leftBit);
  });

  test('cooldown of 3 s per side starts when the burst ends', () {
    eval(0);
    expect(eval(10, l: 1500), SaverTrigger.leftBit);
    t.burstEnded(1000, SaverTrigger.leftBit);

    eval(1100, l: 3000); // re-armed
    expect(eval(3999, l: 1500), 0, reason: 'cooldown until 4000');
    expect(eval(4000, l: 1500), SaverTrigger.leftBit);
  });

  test('the sides are independent (cooldown, arming)', () {
    eval(0);
    expect(eval(10, l: 1500), SaverTrigger.leftBit);
    t.burstEnded(500, SaverTrigger.leftBit);

    expect(eval(600, l: 3000, r: 1500), SaverTrigger.rightBit);
    expect(t.armed(true), isTrue, reason: 'left re-armed, still cooling down');
    expect(
      eval(700, l: 1500, r: 3000),
      0,
      reason: 'left cooldown runs until 3500',
    );
    expect(eval(3500, l: 1500, r: 3000), SaverTrigger.leftBit);
  });

  test('both sides in one reading give one mask with both bits', () {
    eval(0);
    expect(
      eval(10, l: 1500, r: 1200),
      SaverTrigger.leftBit | SaverTrigger.rightBit,
    );
  });

  test(
    'nothing triggers while a burst is running, re-arming still happens',
    () {
      eval(0, r: 1500); // right not armed yet (first reading was close)
      expect(eval(10, l: 1500, burst: true), 0);
      expect(eval(20, l: 1500, burst: false), SaverTrigger.leftBit);
      expect(eval(30, r: 3000, burst: true), 0);
      expect(t.armed(false), isTrue);
    },
  );

  test('status 1 / 2 readings neither trigger nor re-arm', () {
    expect(eval(0, l: 0xFFFF, ls: 1, r: 0xFFFF, rs: 2), 0);
    expect(t.armed(true), isFalse);
    expect(t.armed(false), isFalse);

    eval(10);
    expect(eval(20, l: 0xFFFF, ls: 2), 0);
    expect(t.armed(true), isTrue);
    expect(
      eval(30, l: 1000, ls: 2),
      0,
      reason: 'an error reading is not a distance',
    );
  });

  test('thresholds and cooldown are configurable', () {
    t = SaverTrigger(triggerMm: 1000, rearmMm: 1200, cooldownMs: 50);
    eval(0, l: 1300, r: 1300);
    expect(eval(10, l: 1100), 0);
    expect(eval(20, l: 999), SaverTrigger.leftBit);
    t.burstEnded(100, SaverTrigger.leftBit);
    eval(110, l: 1300);
    expect(eval(149, l: 900), 0);
    expect(eval(150, l: 900), SaverTrigger.leftBit);
  });
}
