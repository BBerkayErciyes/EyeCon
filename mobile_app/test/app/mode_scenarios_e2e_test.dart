import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mock_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/mocks/frame_image_source.dart';
import 'package:mobile_app/data/mocks/scenario.dart';
import 'package:mobile_app/data/mocks/scenario_engine.dart';
import 'package:mobile_app/data/mocks/scenarios.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/signal_source_port.dart';
import 'package:mobile_app/domain/services/mode_controller.dart';

import '../fakes/fakes.dart';

/// Konuşmayı beklemeden bitiren TTS: tüm bildirimler okunmuş sayılır.
class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

class _ManualSource implements SignalSourcePort {
  final ScenarioEngine engine;
  final Scenario scenario;

  _ManualSource(this.engine, this.scenario);

  @override
  String get label => 'manual';

  @override
  Future<void> get finished => engine.finished;

  @override
  Future<void> start() => engine.play(scenario, autoTick: false);

  @override
  Future<void> stop() async => engine.stop();
}

/// Mock ortamı + sahte saat: senaryo ve mod zamanlayıcıları elle ilerletilir.
class _Harness {
  final Scenario scenario;
  final tts = _InstantTts();
  final call = FakeEmergencyCall();
  final reader = FakeTextReader();
  final barcodes = FakeBarcodeReader();
  final settings = InMemorySettingsRepository(
    UserSettings(
      emergencyName: 'Ayşe',
      emergencyNumber: '+905551112233',
      emergencyVerifiedAt: DateTime(2026, 1, 1),
    ),
  );
  final log = InMemoryEventLogRepository();
  final recognitions = InMemoryRecognitionRepository();
  final frames = <CameraFrame>[];
  final modes = <ModeState>[];

  DateTime now = DateTime(2026, 5, 1, 12);

  late final ScenarioEngine engine;
  late final ProviderContainer container;

  _Harness(this.scenario) {
    engine = ScenarioEngine(
      images: MemoryFrameImageSource({
        ScenarioImage.scene: Uint8List.fromList([1]),
        ScenarioImage.blank: Uint8List.fromList([2]),
      }),
      clock: () => now,
      modeProvider: () => container.read(modePortProvider).state.effective,
    );

    container = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
        frameImageSourceProvider.overrideWithValue(
          MemoryFrameImageSource({
            ScenarioImage.scene: Uint8List.fromList([1]),
            ScenarioImage.blank: Uint8List.fromList([2]),
          }),
        ),
        scenarioEngineProvider.overrideWithValue(engine),
        modeControllerProvider.overrideWithValue(
          ModeController(clock: () => now),
        ),
        signalSourceProvider.overrideWithValue(_ManualSource(engine, scenario)),
        ttsProvider.overrideWithValue(tts),
        hapticProvider.overrideWithValue(FakeHaptic()),
        objectDetectorProvider.overrideWithValue(
          FakeDetector()..autoResult = [detectionAt('person', 0.1, 0.4)],
        ),
        textReaderProvider.overrideWithValue(reader),
        barcodeReaderProvider.overrideWithValue(barcodes),
        emergencyCallPortProvider.overrideWithValue(call),
        settingsRepositoryProvider.overrideWithValue(settings),
        eventLogRepositoryProvider.overrideWithValue(log),
        recognitionRepositoryProvider.overrideWithValue(recognitions),
        metricsLogProvider.overrideWithValue((_) {}),
      ],
    );

    engine.frames.listen(frames.add);
    container.read(modePortProvider).states.listen(modes.add);
  }

  AssistantController get assistant =>
      container.read(assistantControllerProvider.notifier);

  ModeState get mode => container.read(modePortProvider).state;

  Future<void> start() async {
    await assistant.start();
    await _flush();
  }

  /// Senaryo zamanını `seconds` ilerletir (50 ms adımlarla).
  Future<void> advance(double seconds) async {
    final steps = (seconds * 1000 / engine.tickInterval.inMilliseconds).round();

    for (var i = 0; i < steps; i++) {
      engine.tick();
      now = now.add(engine.tickInterval);

      // Mod zamanlayıcıları (saniyede bir) sahte saatle işletilir.
      if (i % 20 == 0) container.read(localModePortProvider).tick();

      await _flush();
    }
  }

  /// Sahte saati, senaryoyu ilerletmeden ileri alıp zamanlayıcıları işletir.
  Future<void> jump(Duration by) async {
    now = now.add(by);
    container.read(localModePortProvider).tick();
    await _flush();
  }

  Future<void> _flush() async {
    await pumpEventQueue();
  }

  Future<void> dispose() async {
    await assistant.stop();
    await engine.dispose();
    container.dispose();
  }

  List<OperatingMode> get effectiveSequence {
    final result = <OperatingMode>[];

    for (final state in modes) {
      if (result.isEmpty || result.last != state.effective) {
        result.add(state.effective);
      }
    }

    return result;
  }

  int framesBetween(DateTime from, DateTime to) => frames
      .where((f) => !f.receivedAt.isBefore(from) && f.receivedAt.isBefore(to))
      .length;
}

Scenario _withEvents(List<ScenarioEvent> events, {int seconds = 10}) {
  return Scenario(
    name: 'e2e',
    description: '',
    duration: Duration(seconds: seconds),
    image: ScenarioImage.scene,
    keyframes: const [
      ScenarioKeyframe(Duration.zero, leftMm: 3500, rightMm: 3500),
    ],
    events: events,
  );
}

void main() {
  late _Harness h;

  tearDown(() => h.dispose());

  group('Ev -> Tasarruf -> Tam', () {
    setUp(() => h = _Harness(Scenarios.modeCycle));

    test('mod üçlü basışla döner; kare akışı etkin moda uyar', () async {
      await h.start();

      final t0 = h.now;

      // 0-1 sn: Ev, kamera kapalı; ToF uzak.
      await h.advance(0.9);
      expect(h.mode.effective, OperatingMode.home);
      expect(h.frames, isEmpty);

      // 1 sn: üçlü basış -> Tasarruf.
      await h.advance(0.3);
      expect(h.mode.effective, OperatingMode.saver);
      expect(
        h.tts.spoken,
        contains('Tasarruf modu. Yakın engelde görüntü alınır.'),
      );

      // 3 sn'de engel 1,2 m'ye gelir: Tasarruf'ta tetiklenen kareler.
      await h.advance(3.5);
      final saverFrames = h.framesBetween(t0, h.now);
      expect(saverFrames, greaterThan(0));
      // Onaylı akış: tam akıştan çok daha seyrek.
      expect(saverFrames, lessThan(12));

      // 6 sn: üçlü basış -> Tam.
      await h.advance(2.0);
      expect(h.mode.effective, OperatingMode.full);
      expect(h.tts.spoken, contains('Tam mod. Kamera sürekli açık.'));

      final fullFrom = h.now;
      await h.advance(3.0);
      expect(h.framesBetween(fullFrom, h.now), greaterThan(20));

      // 11 sn: üçlü basış -> Ev, akış durur.
      await h.advance(2.2);
      expect(h.mode.effective, OperatingMode.home);
      expect(
        h.tts.spoken,
        contains('Ev modu. Kamera kapalı, engel uyarısı kapalı.'),
      );

      final homeFrom = h.now;
      await h.advance(1.0);
      expect(h.framesBetween(homeFrom, h.now), 0);

      expect(
        h.effectiveSequence,
        // İlk Home: gözlük bağlanınca (Grace -> Active) gelen ilk durum.
        [
          OperatingMode.home,
          OperatingMode.saver,
          OperatingMode.full,
          OperatingMode.home,
        ],
      );
    });

    test(
      'mod değişimleri günlüğe yazılır ve son mod kalıcılaştırılır',
      () async {
        await h.start();
        await h.advance(12.0);

        final types = h.log.entries.map((e) => e.type).toList();

        expect(types.where((t) => t == EventType.button), hasLength(3));
        expect(types.where((t) => t == EventType.modeChange), hasLength(3));
        expect((await h.settings.load()).lastUserMode, OperatingMode.home);
      },
    );
  });

  group('Pil azalıyor', () {
    setUp(() => h = _Harness(Scenarios.lowBattery));

    test(
      'düşük pilde Tam, Tasarruf\'a düşer; toparlanınca geri döner',
      () async {
        await h.start();

        await h.advance(1.5);
        expect(h.mode.effective, OperatingMode.full);

        // %14: Full -> Saver (kullanıcı modu korunur).
        await h.advance(2.0);
        expect(h.mode.overrideKind, ModeOverride.lowBattery);
        expect(h.mode.effective, OperatingMode.saver);
        expect(h.mode.userMode, OperatingMode.full);
        expect(
          h.tts.spoken,
          contains('Pil düşük. Tam mod yerine tasarruf modu kullanılıyor.'),
        );

        // %17: histerezis, hâlâ düşük. %18: Tam'a döner.
        await h.advance(1.0);
        expect(h.mode.effective, OperatingMode.saver);
        await h.advance(1.0);
        expect(h.mode.overrideKind, ModeOverride.none);
        expect(h.mode.effective, OperatingMode.full);
      },
    );

    test(
      'kritik pilde bağlantı kapanır; %8 üstünde yeniden bağlanır',
      () async {
        await h.start();
        await h.advance(6.5);

        expect(h.mode.power, PowerState.criticalStandby);
        expect(h.mode.overrideKind, ModeOverride.critical);
        expect(h.mode.effective, OperatingMode.home);
        expect(h.tts.spoken.any((t) => t.startsWith('Pil kritik')), isTrue);

        // Kritikken kare akışı yok.
        final from = h.now;
        await h.advance(1.0);
        expect(h.framesBetween(from, h.now), 0);

        // %9: Grace -> erişim noktası döner, telefon katılır.
        await h.advance(1.0);
        expect(h.mode.power, PowerState.active);
        expect(h.mode.userMode, OperatingMode.full);
        expect(
          h.tts.spoken.any((t) => t.contains('yeniden bağlanıyor')),
          isTrue,
        );
        // %9 hâlâ düşük bölgede: Full yerine Saver.
        expect(h.mode.effective, OperatingMode.saver);
      },
    );

    test('geçersiz kılmalar olay günlüğüne yazılır', () async {
      await h.start();
      await h.advance(9.0);

      final overrides = h.log.entries
          .where((e) => e.type == EventType.override)
          .toList();

      expect(overrides, isNotEmpty);
      expect(
        overrides.any((e) => e.severity == EventSeverity.critical),
        isTrue,
      );
    });
  });

  group('SOS', () {
    test('doğrulanmış kişi aranır ve SOS_ACK iletilir', () async {
      h = _Harness(Scenarios.sosCall);
      await h.start();
      await h.advance(2.0);

      expect(h.call.calls, ['+905551112233']);
      expect(h.container.read(mockDeviceEventsProvider).acks, [
        SosOutcome.callPlaced,
      ]);
      expect(h.tts.spoken, contains('Arama başlatıldı.'));

      final sos = h.log.entries.singleWhere((e) => e.type == EventType.sos);
      expect(sos.payload['outcome'], 'callPlaced');
    });

    test('kişi doğrulanmamışsa aranmaz ve kullanıcı bilgilendirilir', () async {
      h = _Harness(Scenarios.sosCall);
      await h.settings.save(const UserSettings());
      await h.start();
      await h.advance(2.0);

      expect(h.call.calls, isEmpty);
      expect(h.container.read(mockDeviceEventsProvider).acks, [
        SosOutcome.failed,
      ]);
      expect(
        h.tts.spoken.any((t) => t.contains('kayıtlı acil kişi yok')),
        isTrue,
      );
    });

    test(
      'kritik pil: düğme uyandırır, SOS penceresinde arama yapılır',
      () async {
        h = _Harness(Scenarios.sosCritical);
        await h.start();

        await h.advance(2.0);
        expect(h.mode.power, PowerState.criticalStandby);

        // 3 sn: tek basış uyandırır (tanıma çalışmaz); SosWindow açılır.
        await h.advance(1.5);
        expect(h.mode.power, PowerState.sosWindow);
        expect(h.recognitions.records, isEmpty);
        expect(
          h.tts.spoken.any((t) => t.contains('Acil durum penceresi')),
          isTrue,
        );

        // 4 sn: SOS -> arama.
        await h.advance(1.5);
        expect(h.call.calls, ['+905551112233']);
        expect(h.mode.power, PowerState.sosWindow);

        // Onaydan 30 sn sonra pencere kapanır.
        await h.jump(const Duration(seconds: 31));
        expect(h.mode.power, PowerState.criticalStandby);
      },
    );
  });

  group('düğme eylemleri', () {
    test('tek basış: tanır, özetler ve RecognitionResult yazar', () async {
      h = _Harness(
        _withEvents([
          ScenarioEvent.button(
            const Duration(seconds: 1),
            ButtonGesture.single,
          ),
        ]),
      );
      await h.start();
      await h.advance(2.0);

      expect(h.tts.spoken, contains('Solda insan, 3,5 metre.'));

      final record = h.recognitions.records.single;

      expect(record.kind, RecognitionKind.object);
      expect(record.trigger, RecognitionTrigger.buttonSingle);
    });

    test('çift basış: metin okur ve kaydeder', () async {
      h = _Harness(
        _withEvents([
          ScenarioEvent.button(
            const Duration(seconds: 1),
            ButtonGesture.double,
          ),
        ]),
      );
      h.reader.result = 'Çıkış';
      await h.start();
      await h.advance(2.0);

      expect(h.reader.calls, 1);
      expect(h.tts.spoken, contains('Metin: Çıkış'));

      final record = h.recognitions.records.single;

      expect(record.kind, RecognitionKind.text);
      expect(record.trigger, RecognitionTrigger.buttonDouble);
    });
  });

  group('Offline-Reflex', () {
    test(
      'istemci kopar, 2 dk sonra uykuya geçer; düğme uyandırır ve modu geri verir',
      () async {
        h = _Harness(
          _withEvents([
            ScenarioEvent.button(
              const Duration(milliseconds: 500),
              ButtonGesture.triple,
            ),
            ScenarioEvent.connection(const Duration(seconds: 2), false),
            ScenarioEvent.button(
              const Duration(seconds: 6),
              ButtonGesture.single,
            ),
            ScenarioEvent.connection(const Duration(seconds: 6), true),
          ]),
        );
        await h.start();

        await h.advance(1.5);
        expect(h.mode.effective, OperatingMode.saver);

        // 2 sn: bağlantı koptu -> Grace.
        await h.advance(1.0);
        expect(h.mode.power, PowerState.grace);
        expect(h.mode.userMode, OperatingMode.saver);

        // 2 dk sonra: erişim noktası kapanır.
        await h.jump(const Duration(minutes: 2));
        expect(h.mode.power, PowerState.offlineReflex);
        expect(h.mode.overrideKind, ModeOverride.offlineReflex);
        expect(
          h.tts.spoken,
          contains('Telefon bağlantısı yok. Yalnızca engel uyarısı açık.'),
        );

        // 6 sn: düğme (uyandırma) + telefon yeniden bağlanır -> önceki mod.
        await h.advance(4.5);
        expect(h.mode.power, PowerState.active);
        expect(h.mode.effective, OperatingMode.saver);
        expect(h.recognitions.records, isEmpty);
      },
    );
  });
}
