import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/mocks/frame_image_source.dart';
import 'package:mobile_app/data/mocks/scenario.dart';
import 'package:mobile_app/data/mocks/scenario_engine.dart';
import 'package:mobile_app/data/mocks/scenarios.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';

Scenario _scenario({
  List<ScenarioEvent> events = const [],
  int leftMm = 3500,
  int seconds = 20,
}) {
  return Scenario(
    name: 'test',
    description: '',
    duration: Duration(seconds: seconds),
    image: ScenarioImage.scene,
    keyframes: [ScenarioKeyframe(Duration.zero, leftMm: leftMm, rightMm: 3500)],
    events: events,
  );
}

void main() {
  var now = DateTime(2026, 1, 1, 12);
  var mode = OperatingMode.saver;
  late ScenarioEngine engine;
  late List<ButtonEvent> buttons;
  late List<SosEvent> sos;
  late List<DeviceStatus> statuses;
  late List<bool> connection;
  late List<CameraFrame> frames;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    mode = OperatingMode.saver;
    engine = ScenarioEngine(
      images: MemoryFrameImageSource({
        ScenarioImage.scene: Uint8List.fromList([1]),
        ScenarioImage.blank: Uint8List.fromList([2]),
      }),
      clock: () => now,
      modeProvider: () => mode,
    );
    buttons = [];
    sos = [];
    statuses = [];
    connection = [];
    frames = [];

    engine.buttons.listen(buttons.add);
    engine.sosEvents.listen(sos.add);
    engine.statuses.listen(statuses.add);
    engine.connection.listen(connection.add);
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

  Future<void> seconds(double s) =>
      ticks((s * 1000 / engine.tickInterval.inMilliseconds).round());

  group('olaylar', () {
    test(
      'düğme, pil, SOS ve bağlantı olayları zamanı gelince yayınlanır',
      () async {
        await engine.play(
          _scenario(
            events: [
              ScenarioEvent.button(
                const Duration(seconds: 1),
                ButtonGesture.triple,
              ),
              ScenarioEvent.battery(const Duration(seconds: 2), 14),
              ScenarioEvent.sos(const Duration(seconds: 3)),
              ScenarioEvent.connection(const Duration(seconds: 4), false),
            ],
          ),
          autoTick: false,
        );

        await seconds(0.9);
        expect(buttons, isEmpty);

        await seconds(0.2);
        expect(buttons.single.gesture, ButtonGesture.triple);

        await seconds(1);
        expect(statuses.single.batteryPercent, 14);
        expect(sos, isEmpty);

        await seconds(1);
        expect(sos, hasLength(1));
        expect(connection, isEmpty);

        await seconds(1);
        expect(connection, [false]);
      },
    );

    test('her olay yalnızca bir kez yayınlanır', () async {
      await engine.play(
        _scenario(
          events: [ScenarioEvent.button(Duration.zero, ButtonGesture.single)],
        ),
        autoTick: false,
      );

      await seconds(3);

      expect(buttons, hasLength(1));
    });

    test('sırasız tanımlanan olaylar zamana göre sıralanır', () async {
      await engine.play(
        _scenario(
          events: [
            ScenarioEvent.battery(const Duration(seconds: 2), 20),
            ScenarioEvent.battery(const Duration(seconds: 1), 30),
          ],
        ),
        autoTick: false,
      );

      await seconds(3);

      expect(statuses.map((s) => s.batteryPercent), [30, 20]);
    });

    test('yeniden oynatınca olaylar baştan başlar', () async {
      final scenario = _scenario(
        events: [ScenarioEvent.sos(Duration.zero)],
        seconds: 1,
      );

      await engine.play(scenario, autoTick: false);
      await seconds(0.2);
      await engine.play(scenario, autoTick: false);
      await seconds(0.2);

      expect(sos, hasLength(2));
    });
  });

  group('moda duyarlı kare akışı', () {
    test('Home: ToF çok yakın olsa da otomatik kare gönderilmez', () async {
      mode = OperatingMode.home;

      await engine.play(_scenario(leftMm: 300), autoTick: false);
      await seconds(3);

      expect(frames, isEmpty);
    });

    test(
      'Saver: yakın engelde kare gelir; uzakta gelmez (mevcut davranış)',
      () async {
        await engine.play(_scenario(leftMm: 3500), autoTick: false);
        await seconds(3);
        expect(frames, isEmpty);

        await engine.play(_scenario(leftMm: 800), autoTick: false);
        await seconds(0.2);
        expect(frames, hasLength(1));
      },
    );

    test(
      'Saver: onay gelmeden ikinci kare gitmez (onaylı geri basınç)',
      () async {
        await engine.play(_scenario(leftMm: 800), autoTick: false);
        await seconds(0.9);

        expect(frames, hasLength(1));

        engine.acknowledge(frames.single.sequence);
        await seconds(0.7);

        expect(frames, hasLength(2));
      },
    );

    test('Full: ToF uzak olsa da sürekli akar ve onay gerektirmez', () async {
      mode = OperatingMode.full;

      await engine.play(_scenario(leftMm: 3500), autoTick: false);
      await seconds(2);

      // Onay verilmediği halde kareler kesilmez.
      expect(frames.length, greaterThan(5));
    });

    test('Full: mod Home\'a dönünce akış durur', () async {
      mode = OperatingMode.full;

      await engine.play(_scenario(), autoTick: false);
      await seconds(1);
      final before = frames.length;

      mode = OperatingMode.home;
      await seconds(1);

      expect(frames.length, before);
    });
  });

  test('hazır senaryolar: mod döngüsü, düşük pil ve SOS tanımlıdır', () {
    expect(Scenarios.all, contains(Scenarios.modeCycle));
    expect(Scenarios.all, contains(Scenarios.lowBattery));
    expect(Scenarios.all, contains(Scenarios.sosCall));
    expect(Scenarios.modeCycle.events, isNotEmpty);
  });
}
