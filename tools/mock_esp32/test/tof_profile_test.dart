import 'dart:io';

import 'package:mock_esp32/scenario.dart';
import 'package:mock_esp32/tof_profile.dart';
import 'package:test/test.dart';

void main() {
  const approach = TofProfile(
    name: 'approach',
    left: [TofKey(100, 3000), TofKey(300, 2000), TofKey(400, 2600)],
    right: [TofKey(0, 4000)],
  );

  test(
    'holds the first value before the first key and the last after the last',
    () {
      expect(approach.mmAt(true, 0), 3000);
      expect(approach.mmAt(true, 100), 3000);
      expect(approach.mmAt(true, 400), 2600);
      expect(approach.mmAt(true, 9999), 2600);
    },
  );

  test('interpolates linearly between keys (approach, then retreat)', () {
    expect(approach.mmAt(true, 200), 2500);
    expect(approach.mmAt(true, 300), 2000);
    expect(approach.mmAt(true, 350), 2300);
  });

  test('a side without keys has no value; duration is the longest side', () {
    expect(const TofProfile(name: 'x').mmAt(true, 5), isNull);
    expect(approach.mmAt(false, 50), 4000);
    expect(approach.durationMs, 400);
  });

  test('scenario JSON carries named profiles', () {
    final s = Scenario.fromJson({
      'name': 'p',
      'saverTrigger': true,
      'saverCooldownMs': 500,
      'tofProfiles': {
        'a': {
          'left': [
            [0, 3000],
            [100, 1500],
          ],
        },
      },
    });

    expect(s.saverTrigger, isTrue);
    expect(s.saverCooldownMs, 500);
    expect(s.saverTriggerMm, 2000);
    expect(s.saverRearmMm, 2500);
    expect(s.tofProfiles['a']!.mmAt(true, 50), 2250);
    expect(s.tofProfiles['a']!.mmAt(false, 50), isNull);
    expect(s.copyWith(helloDelayMs: 1).tofProfiles.keys, ['a']);
    expect(s.copyWith(helloDelayMs: 1).saverTrigger, isTrue);
  });

  test('bad profiles are rejected with a clear message', () {
    ScenarioException? error(Object? profiles) {
      try {
        Scenario.fromJson({'name': 'p', 'tofProfiles': profiles});
      } on ScenarioException catch (e) {
        return e;
      }
      return null;
    }

    expect(error([]), isNotNull);
    expect(error({'a': 5}), isNotNull);
    expect(
      error({
        'a': {
          'left': [
            [10, 1000],
            [10, 900],
          ],
        },
      })!.message,
      contains('strictly increasing'),
    );
    expect(
      error({
        'a': {
          'left': [
            [0, 70000],
          ],
        },
      }),
      isNotNull,
    );
    expect(
      error({
        'a': {
          'right': [
            [0, -1],
          ],
        },
      }),
      isNotNull,
    );
  });

  test('the shipped scenario files still load', () {
    // Guards the JSON shape of tof_approach.json.
    final s = loadScenario('tof_approach', Directory('scenarios'));
    expect(s.saverTrigger, isTrue);
    expect(s.tofProfiles.keys, contains('approach'));
    expect(s.tofProfiles['approach']!.durationMs, greaterThan(0));
  });
}
