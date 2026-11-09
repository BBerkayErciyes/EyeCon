import 'package:mock_esp32/codec.dart';
import 'package:mock_esp32/scenario.dart';
import 'package:test/test.dart';

import 'phone_support.dart';

/// ToF profile -> documented Saver trigger -> burst, end to end inside the simulator
/// (raw phone, no app). Times are compressed; the cooldown is 300 ms instead of 3 s.
void main() {
  late SimRig rig;

  Future<RawPhone> begin(
    Map<String, Object?> profile, {
    Map<String, Object?> extra = const {},
  }) async {
    rig = await SimRig.start(
      Scenario.fromJson({
        'name': 't',
        'statusIntervalMs': 0,
        'pingIntervalMs': 0,
        'tofIntervalMs': 10,
        'saverTrigger': true,
        'saverCooldownMs': 300,
        'burstFrames': 2,
        'burstIntervalMs': 10,
        'burstDurationMs': 250,
        'burstAckTimeoutMs': 100,
        'tofProfiles': {'p': profile},
        ...extra,
      }),
    );
    return rig.handshake();
  }

  tearDown(() => rig.stop());

  test(
    'approach, 2.5 m re-arm and the per-side cooldown give exactly two left bursts',
    () async {
      final phone = await begin({
        'left': [
          [0, 3000],
          [200, 1500], // crosses 2.0 m at ~133 ms: burst 1
          [400, 1500],
          [500, 2800], // above 2.5 m: re-armed
          [
            700,
            1500,
          ], // below 2.0 m at ~623 ms, but cooling down until burst 1 end + 300
          [2000, 1500],
        ],
        'right': [
          [0, 4000],
        ],
      });

      expect(rig.server.runCommand('profile p'), 'profile p started');
      await phone.until(() => rig.server.bursts.length >= 2, 'two bursts');
      await pause(900);

      final bursts = rig.server.bursts;
      expect(
        bursts,
        hasLength(2),
        reason: 'left stays at 1.5 m: not re-armed again',
      );
      expect(bursts.every((b) => b.sides == 2), isTrue, reason: 'left only');
      expect(
        bursts[1].startMs - bursts[0].endMs!,
        greaterThanOrEqualTo(300),
        reason: 'cooldown counts from the end of the burst',
      );
      expect(bursts[0].frames, 2);

      final first = phone.burstFrames.where((f) => f.flags & 1 == 1).toList();
      expect(first, hasLength(2));
      expect(phone.burstFrames.every((f) => f.flags & 6 == 2), isTrue);
      expect(first[0].tofLeftMm, lessThan(2000));
      expect(first[0].tofRightMm, 4000);
    },
  );

  test(
    'without re-arming above 2.5 m a bounce between 2.0 and 2.5 m never triggers again',
    () async {
      final phone = await begin({
        'left': [
          [0, 3000],
          [150, 1500],
          [600, 2400], // out again, but not beyond 2.5 m
          [800, 1500],
          [1800, 1500],
        ],
      });

      rig.server.runCommand('profile p');
      await phone.until(() => rig.server.bursts.isNotEmpty, 'first burst');
      await pause(1500);

      expect(rig.server.bursts, hasLength(1));
    },
  );

  test('right side alone, then both sides together', () async {
    final phone = await begin({
      'left': [
        [0, 3000],
        [900, 3000],
        [1000, 1500], // same curve as the right side from 900 ms on: same tick
        [3000, 1500],
      ],
      'right': [
        [0, 3000],
        [100, 1500], // right crosses first: burst with the right flag only
        [800, 1500],
        [900, 3000],
        [1000, 1500], // together with left: one burst with both flags
        [3000, 1500],
      ],
    });

    rig.server.runCommand('profile p');
    await phone.until(() => rig.server.bursts.length >= 2, 'two bursts');
    await pause(300);

    expect(rig.server.bursts.map((b) => b.sides).take(2), [4, 6]);
    expect(rig.server.bursts, hasLength(2));
  });

  test(
    'no trigger outside Saver and none unless the scenario enables it',
    () async {
      final far = [
        [0, 3000],
        [100, 1500],
        [1500, 1500],
      ];

      var phone = await begin({'left': far}, extra: {'savedMode': 0});
      rig.server.runCommand('profile p');
      await pause(600);
      expect(rig.server.bursts, isEmpty, reason: 'Home: no Saver burst');
      expect(phone.burstFrames, isEmpty);
      await rig.stop();

      phone = await begin({'left': far}, extra: {'saverTrigger': false});
      rig.server.runCommand('profile p');
      await pause(600);
      expect(rig.server.bursts, isEmpty, reason: 'trigger off by default');
      expect(
        phone.received.whereType<Tof>().any((t) => t.side == 0 && t.mm == 1500),
        isTrue,
        reason: 'the profile still drives the ToF messages',
      );
    },
  );

  test('the profile drives TOF; stop and unknown names are handled', () async {
    final phone = await begin({
      'left': [
        [0, 3000],
        [200, 1000],
        [400, 1000],
      ],
    });

    expect(rig.server.runCommand('profile nope'), contains('unknown profile'));
    expect(rig.server.runCommand('profile'), 'usage: profile <name|stop>');
    rig.server.runCommand('profile p');
    await pause(500);

    final left = phone.received
        .whereType<Tof>()
        .where((t) => t.side == 0)
        .toList();
    expect(left.any((t) => t.mm > 2500), isTrue);
    expect(left.last.mm, 1000);
    expect(left.every((t) => t.status == 0 || t.mm == 0xFFFF), isTrue);

    rig.server.runCommand('tof 2222 left');
    expect(rig.server.runCommand('profile stop'), 'profile stopped');
    await pause(150);
    expect(
      phone.received.whereType<Tof>().where((t) => t.side == 0).last.mm,
      2222,
      reason: 'after stop the console value is reported again',
    );
  });

  test('HAPTIC messages from the phone are recorded', () async {
    final phone = await begin({
      'left': [
        [0, 4000],
      ],
    });

    phone.send(
      const Haptic(side: 0, pattern: 2, intensity: 255, durationMs: 600),
    );
    phone.send(
      const Haptic(side: 2, pattern: 1, intensity: 140, durationMs: 400),
    );
    await phone.until(() => rig.server.haptics.length == 2, 'two HAPTICs');

    expect(
      rig.server.haptics.map(
        (h) => (h.side, h.pattern, h.intensity, h.durationMs),
      ),
      [(0, 2, 255, 600), (2, 1, 140, 400)],
    );
    expect(rig.events, containsAll(['haptic:0:2:255', 'haptic:2:1:140']));
  });
}
