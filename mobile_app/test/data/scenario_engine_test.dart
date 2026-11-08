import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/mocks/frame_image_source.dart';
import 'package:mobile_app/data/mocks/scenario.dart';
import 'package:mobile_app/data/mocks/scenario_engine.dart';
import 'package:mobile_app/data/mocks/scenarios.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/distance_reading.dart';

Scenario _scenario(List<ScenarioKeyframe> keyframes, {int seconds = 10}) {
  return Scenario(
    name: 'test',
    description: '',
    duration: Duration(seconds: seconds),
    image: ScenarioImage.scene,
    keyframes: keyframes,
  );
}

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late ScenarioEngine engine;
  late List<DistanceReading> readings;
  late List<CameraFrame> frames;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    engine = ScenarioEngine(
      images: MemoryFrameImageSource({
        ScenarioImage.scene: Uint8List.fromList([1]),
        ScenarioImage.blank: Uint8List.fromList([2]),
      }),
      clock: () => now,
    );
    readings = [];
    frames = [];

    engine.readings.listen(readings.add);
    engine.frames.listen(frames.add);
  });

  tearDown(() => engine.dispose());

  Future<void> ticks(int count) async {
    for (var i = 0; i < count; i++) {
      engine.tick();
      now = now.add(engine.tickInterval);
    }

    await pumpEventQueue();
  }

  List<DistanceReading> side(TofSide side) =>
      readings.where((r) => r.side == side).toList();

  test('anahtar kareler arası doğrusal enterpolasyon yapılır', () async {
    await engine.play(
      _scenario([
        const ScenarioKeyframe(Duration.zero, leftMm: 3000, rightMm: 3500),
        const ScenarioKeyframe(
          Duration(seconds: 1),
          leftMm: 2000,
          rightMm: 3500,
        ),
      ]),
      autoTick: false,
    );

    await ticks(11);

    final left = side(TofSide.left);

    expect(left.first.distanceMm, 3000);
    expect(left[10].distanceMm, 2500); // 500 ms
    expect(side(TofSide.right).every((r) => r.distanceMm == 3500), isTrue);
    expect(left.first.timestamp, DateTime(2026, 1, 1, 12));
  });

  test(
    'null değer geçersiz okuma üretir; ucu null aralıkta önceki değer korunur',
    () async {
      await engine.play(Scenarios.sensorDropout, autoTick: false);

      await ticks(1);
      expect(side(TofSide.left).last.distanceMm, 1500);

      await ticks(59); // 3 sn'ye kadar: 1500 korunur
      expect(side(TofSide.left).last.distanceMm, 1500);
      expect(side(TofSide.left).last.status, RangeStatus.valid);

      await ticks(1); // tam 3 sn: sensör düştü
      expect(side(TofSide.left).last.status, RangeStatus.invalid);
      expect(side(TofSide.left).last.distanceMm, isNull);
    },
  );

  test('boş koridor: kare tetiklenmez, süre sonunda senaryo biter', () async {
    await engine.play(Scenarios.emptyCorridor, autoTick: false);

    await ticks(250);

    expect(frames, isEmpty);
    expect(engine.isRunning, isFalse);

    await engine.finished;
  });

  test(
    '2 m altında kare gönderilir; kare çekim anındaki ToF değerlerini taşır',
    () async {
      await engine.play(
        _scenario([
          const ScenarioKeyframe(Duration.zero, leftMm: 3000, rightMm: 3500),
          const ScenarioKeyframe(
            Duration(seconds: 1),
            leftMm: 1000,
            rightMm: 3500,
          ),
        ]),
        autoTick: false,
      );

      await ticks(12);

      expect(frames, isNotEmpty);
      expect(frames.first.sequence, 1);
      expect(frames.first.tofLeftMm, lessThan(2000));
      expect(frames.first.tofRightMm, 3500);
      expect(frames.first.jpegBytes, [1]);
      expect(frames.first.width, 640);
    },
  );

  test(
    'geri basınç: onay gelmeden yeni kare gitmez, onayla aralık sonunda gider',
    () async {
      await engine.play(
        _scenario([
          const ScenarioKeyframe(Duration.zero, leftMm: 1000, rightMm: 3500),
        ]),
        autoTick: false,
      );

      await ticks(1);
      expect(frames, hasLength(1));

      engine.acknowledge(1);

      await ticks(11); // 50..550 ms: frameInterval (600 ms) dolmadı
      expect(frames, hasLength(1));

      await ticks(1); // 600 ms
      expect(frames, hasLength(2));
    },
  );

  test('onay hiç gelmezse zaman aşımından sonra kare gönderilir', () async {
    await engine.play(
      _scenario([
        const ScenarioKeyframe(Duration.zero, leftMm: 1000, rightMm: 3500),
      ]),
      autoTick: false,
    );

    await ticks(20); // 0..950 ms
    expect(frames, hasLength(1));

    await ticks(1); // 1000 ms = frameAckTimeout
    expect(frames, hasLength(2));
  });

  test('captureNow anlık kare üretir; stop sonrası akış durur', () async {
    await engine.play(
      _scenario([
        const ScenarioKeyframe(Duration.zero, leftMm: 3000, rightMm: 3500),
      ]),
      autoTick: false,
    );

    await ticks(2);
    engine.captureNow();
    await pumpEventQueue();

    expect(frames, hasLength(1));
    expect(frames.single.tofLeftMm, 3000);

    engine.stop();

    final before = readings.length;

    await ticks(5);

    expect(readings.length, before);
    expect(engine.isRunning, isFalse);
  });
}
