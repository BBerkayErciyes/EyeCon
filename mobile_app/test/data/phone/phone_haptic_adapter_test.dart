import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/phone_haptic_adapter.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';

class _FakeVibrator implements PhoneVibrator {
  bool vibrator = true;
  bool amplitude = true;
  int hasVibratorCalls = 0;

  final List<({List<int> pattern, List<int> intensities})> calls = [];

  @override
  Future<bool> hasVibrator() async {
    hasVibratorCalls++;
    return vibrator;
  }

  @override
  Future<bool> hasAmplitudeControl() async => amplitude;

  @override
  Future<void> vibrate({
    required List<int> pattern,
    required List<int> intensities,
  }) async {
    calls.add((pattern: pattern, intensities: intensities));
  }
}

HapticCommand _command(
  HapticPattern pattern, {
  int intensity = 140,
  HapticSide side = HapticSide.left,
}) {
  return HapticCommand(
    side: side,
    pattern: pattern,
    intensity: intensity,
    duration: const Duration(milliseconds: 400),
  );
}

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late _FakeVibrator vibrator;
  late PhoneHapticAdapter adapter;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    vibrator = _FakeVibrator();
    adapter = PhoneHapticAdapter(vibrator: vibrator, clock: () => now);
  });

  test('uyarı (doublePulse): çift darbe deseni, komutun şiddetiyle', () async {
    await adapter.send(_command(HapticPattern.doublePulse, intensity: 140));

    expect(vibrator.calls.single.pattern, [0, 150, 120, 150]);
    expect(vibrator.calls.single.intensities, [0, 140, 0, 140]);
  });

  test('tehlike (rapid): üç kısa darbe ve uzun bitiş, tam şiddet', () async {
    await adapter.send(_command(HapticPattern.rapid, intensity: 255));

    expect(vibrator.calls.single.pattern, [0, 90, 60, 90, 60, 90, 60, 250]);
    expect(vibrator.calls.single.intensities, [0, 255, 0, 255, 0, 255, 0, 255]);
  });

  test(
    'continuous tehlike desenine, pulse "aranan eşya" desenine eşlenir',
    () async {
      await adapter.send(_command(HapticPattern.continuous));
      now = now.add(const Duration(seconds: 5));
      await adapter.send(_command(HapticPattern.pulse, intensity: 255));

      expect(vibrator.calls.first.pattern.length, 8);
      expect(vibrator.calls.last.pattern, [0, 500]);
      expect(vibrator.calls.last.intensities, [0, 255]);
    },
  );

  test(
    'aranan eşya titreşimi uyarıyı keser, uyarı onu kesmez; tehlike ikisini keser',
    () async {
      await adapter.send(_command(HapticPattern.doublePulse));

      now = now.add(const Duration(milliseconds: 50));
      await adapter.send(_command(HapticPattern.pulse));
      expect(vibrator.calls, hasLength(2));

      now = now.add(const Duration(milliseconds: 50));
      await adapter.send(_command(HapticPattern.doublePulse));
      expect(vibrator.calls, hasLength(2));

      now = now.add(const Duration(milliseconds: 50));
      await adapter.send(_command(HapticPattern.rapid, intensity: 255));
      expect(vibrator.calls, hasLength(3));
    },
  );

  test(
    'sol ve sağ aynı titreşimi üretir (telefonda taraf ayrımı yok)',
    () async {
      await adapter.send(
        _command(HapticPattern.doublePulse, side: HapticSide.left),
      );
      now = now.add(const Duration(seconds: 5));
      await adapter.send(
        _command(HapticPattern.doublePulse, side: HapticSide.right),
      );

      expect(vibrator.calls.first.pattern, vibrator.calls.last.pattern);
    },
  );

  test('genlik kontrolü yoksa şiddet listesi boş gönderilir', () async {
    vibrator.amplitude = false;

    await adapter.send(_command(HapticPattern.rapid, intensity: 255));

    expect(vibrator.calls.single.intensities, isEmpty);
  });

  test('süren tehlike titreşimi daha zayıf uyarıyla kesilmez', () async {
    await adapter.send(_command(HapticPattern.rapid, intensity: 255));

    now = now.add(const Duration(milliseconds: 300));
    await adapter.send(_command(HapticPattern.doublePulse));

    expect(vibrator.calls, hasLength(1));

    // Tehlike deseni 700 ms sürer; süre dolunca uyarı kabul edilir.
    now = now.add(const Duration(milliseconds: 500));
    await adapter.send(_command(HapticPattern.doublePulse));

    expect(vibrator.calls, hasLength(2));
  });

  test('tehlike, süren uyarıyı keser', () async {
    await adapter.send(_command(HapticPattern.doublePulse));

    now = now.add(const Duration(milliseconds: 100));
    await adapter.send(_command(HapticPattern.rapid, intensity: 255));

    expect(vibrator.calls, hasLength(2));
    expect(vibrator.calls.last.pattern.length, 8);
  });

  test('titreşim motoru yoksa StateError; sorgu bir kez yapılır', () async {
    vibrator.vibrator = false;

    await expectLater(
      adapter.send(_command(HapticPattern.rapid)),
      throwsStateError,
    );
    await expectLater(
      adapter.send(_command(HapticPattern.rapid)),
      throwsStateError,
    );

    expect(vibrator.hasVibratorCalls, 1);
    expect(vibrator.calls, isEmpty);
  });
}
