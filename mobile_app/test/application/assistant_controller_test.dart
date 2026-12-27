import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/background_providers.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mock_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/data/mocks/frame_image_source.dart';
import 'package:mobile_app/data/mocks/scenario.dart';
import 'package:mobile_app/data/mocks/scenario_engine.dart';
import 'package:mobile_app/data/mocks/scenarios.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/signal_source_port.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';

import '../fakes/fakes.dart';

/// Konuşmayı beklemeden bitiren TTS (izin açıklaması konuşma bitmesini bekler).
class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

/// Senaryo motorunu elle tick'lemek için kaynak.
class _ManualScenarioSource implements SignalSourcePort {
  final ScenarioEngine engine;
  final Scenario scenario;

  _ManualScenarioSource(this.engine, this.scenario);

  @override
  String get label => 'manual';

  @override
  Future<void> get finished => engine.finished;

  @override
  Future<void> start() => engine.play(scenario, autoTick: false);

  @override
  Future<void> stop() async => engine.stop();
}

void main() {
  late FakeTts tts;
  late FakeHaptic haptic;
  late FakeFrameSource frames;
  late FakeDistanceSensor sensors;
  late FakeDetector detector;
  late FakeConnection connection;
  late FakeSignalSource source;
  late ProviderContainer container;
  late List<String> logLines;

  ProviderContainer makeContainer({
    List<Override> extra = const [],
    AppEnvironment environment = AppEnvironment.mock,
  }) {
    return ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(environment),
        ttsProvider.overrideWithValue(tts),
        hapticProvider.overrideWithValue(haptic),
        frameSourceProvider.overrideWithValue(frames),
        distanceSensorProvider.overrideWithValue(sensors),
        objectDetectorProvider.overrideWithValue(detector),
        deviceConnectionProvider.overrideWithValue(connection),
        signalSourceProvider.overrideWithValue(source),
        metricsLogProvider.overrideWithValue(logLines.add),
        ...extra,
      ],
    );
  }

  AssistantController controller() =>
      container.read(assistantControllerProvider.notifier);

  AssistantState current() => container.read(assistantControllerProvider);

  setUp(() {
    tts = FakeTts();
    haptic = FakeHaptic();
    frames = FakeFrameSource();
    sensors = FakeDistanceSensor();
    detector = FakeDetector()..autoResult = [];
    connection = FakeConnection();
    source = FakeSignalSource();
    logLines = [];
    container = makeContainer();
  });

  tearDown(() => container.dispose());

  test('başlangıç durumu idle', () {
    expect(current().phase, AssistantPhase.idle);
    expect(current().hasIssues, isFalse);
  });

  test('TTS hazırsa: çalışır, sorun yok, "EyeCon hazır." okunur', () async {
    await controller().start();
    await pumpEventQueue();

    expect(current().phase, AssistantPhase.running);
    expect(current().issues, isEmpty);
    expect(current().connection, DeviceConnectionState.connected);
    expect(source.startCount, 1);
    expect(tts.spoken, ['EyeCon hazır.']);
  });

  test(
    'Türkçe ses paketi yoksa: çalışır ama durumda net hata vardır, ses yoktur',
    () async {
      tts.status = TtsStatus.languageMissing;

      await controller().start();
      await pumpEventQueue();

      expect(current().phase, AssistantPhase.running);
      expect(current().issues, [AssistantIssue.ttsLanguageMissing]);
      expect(current().issues.single.message, contains('Türkçe ses paketi'));
      expect(source.startCount, 1);
      expect(tts.spoken, isEmpty);
    },
  );

  test(
    'model, sinyal kaynağı başlamadan önce yüklenir ve süre loglanır',
    () async {
      var initializedBeforeSource = false;

      source.onStart = () =>
          initializedBeforeSource = detector.initializeCount == 1;

      await controller().start();

      expect(initializedBeforeSource, isTrue);
      expect(logLines.any((l) => l.contains('model yükleme+ısınma')), isTrue);
    },
  );

  test('model yüklenemezse: çalışır ama durumda net sorun vardır', () async {
    detector.failInitialize = StateError('dosya yok');

    await controller().start();

    expect(current().phase, AssistantPhase.running);
    expect(current().issues, [AssistantIssue.visionModelUnavailable]);
    expect(logLines.any((l) => l.contains('model hazırlanamadı')), isTrue);
    expect(source.startCount, 1);
  });

  test(
    'motor yok ve motor erişilemiyor durumları ayrı sorun olarak raporlanır',
    () async {
      tts.status = TtsStatus.engineMissing;
      await controller().start();
      expect(current().issues, [AssistantIssue.ttsEngineMissing]);

      await controller().stop();

      tts.status = TtsStatus.unavailable;
      await controller().start();
      expect(current().issues, [AssistantIssue.ttsUnavailable]);
    },
  );

  test(
    'kaynak başlatılamazsa: failed, hata mesajı, temizlik yapılır',
    () async {
      source.failOnStart = StateError('port kullanımda');

      await controller().start();

      expect(current().phase, AssistantPhase.failed);
      expect(current().errorMessage, contains('port kullanımda'));
      expect(source.stopCount, 1);

      // Başarısızlıktan sonra yeniden denenebilir.
      source.failOnStart = null;
      await controller().start();

      expect(current().phase, AssistantPhase.running);
    },
  );

  test(
    'stop: stopped\'a döner, yeniden başlatınca hat taze pipeline ile çalışır',
    () async {
      await controller().start();
      await controller().stop();

      expect(current().phase, AssistantPhase.stopped);
      expect(current().stopReason, AssistantStopReason.user);
      expect(source.stopCount, 1);

      await controller().start();
      expect(current().phase, AssistantPhase.running);

      frames.controller.add(frameAt(7, DateTime.now(), tofLeftMm: 800));
      await pumpEventQueue();

      expect(current().lastReport?.frameSequence, 7);
    },
  );

  test(
    'kaynak kendiliğinden bitince son anons bitince otomatik stopped olur',
    () async {
      await controller().start();
      await pumpEventQueue();

      frames.controller.add(frameAt(1, DateTime.now(), tofLeftMm: 800));
      await pumpEventQueue();

      source.finish();
      await pumpEventQueue();

      // "EyeCon hazır." hâlâ okunuyor: son anonsun bitmesi beklenir.
      expect(current().phase, AssistantPhase.running);

      tts.finishCurrent();
      await pumpEventQueue();

      expect(current().phase, AssistantPhase.stopped);
      expect(current().stopReason, AssistantStopReason.sourceFinished);
      expect(current().lastReport?.frameSequence, 1);
    },
  );

  test('otomatik duruştan sonra yeniden başlatılabilir; eski bitiş sinyali '
      'yeni çalışmayı durdurmaz', () async {
    await controller().start();
    tts.finishCurrent();
    source.finish();
    await pumpEventQueue();

    expect(current().phase, AssistantPhase.stopped);

    await controller().start();
    await pumpEventQueue();

    expect(current().phase, AssistantPhase.running);
    expect(source.startCount, 2);
  });

  test(
    'kullanıcı durdurduktan sonra gelen bitiş sinyali durumu değiştirmez',
    () async {
      await controller().start();
      await controller().stop();

      source.finish();
      await pumpEventQueue();

      expect(current().phase, AssistantPhase.stopped);
      expect(current().stopReason, AssistantStopReason.user);
      expect(source.stopCount, 1);
    },
  );

  test('[METRICS]: TTS durumu başta, çalışma özeti durdurulunca yazılır', () async {
    detector.autoResult = [detectionAt('chair', 0.05, 0.4)];

    await controller().start();
    await pumpEventQueue();

    expect(logLines.first, '[METRICS] TTS durumu: ready');

    frames.controller.add(frameAt(1, DateTime.now(), tofLeftMm: 400));
    await pumpEventQueue();

    await controller().stop();

    // `[ASSISTANT]` lifecycle lines were added (prompt 47b); same developer log.
    expect(
      logLines.every(
        (line) =>
            line.startsWith('[METRICS]') ||
            line.startsWith('[DETECT]') ||
            line.startsWith('[ASSISTANT]'),
      ),
      isTrue,
    );

    final summary = logLines.join('\n');

    // Etkin eşikler hem [DETECT] başlığında hem [METRICS] özetinde yazılır.
    const thresholds = 'model=0.20 overlay=0.40 medium=0.40 high=0.60';

    expect(summary, contains('[DETECT] eşikler: $thresholds'));
    expect(summary, contains('[METRICS] eşikler: $thresholds'));
    const model =
        'variants/yolo26n_w8a32 (profil balanced [otomatik: mod=home], '
        'dosya: assets/models/variants/yolo26n_w8a32.tflite, güven ölçeği 1.00, kapalı)';

    expect(summary, contains('[DETECT] model: $model'));
    expect(summary, contains('[METRICS] model: $model'));

    // Kare başına [DETECT]: ham / overlay / anons katman sayıları + kısa eşikler.
    final detect = logLines.where((l) => l.startsWith('[DETECT] #'));

    expect(detect, hasLength(1));
    expect(
      detect.single,
      allOf(
        contains('[DETECT] #1 ham=1 overlay=1 >=medium=1 >=high=1'),
        contains('en-yüksek=chair@0.80'),
        contains('v=variants/yolo26n_w8a32 ov=0.40 med=0.40 hi=0.60'),
        endsWith('ölçek=1.00'),
      ),
    );

    expect(summary, contains('kaynak: fake'));
    expect(summary, contains('kare: alınan=1 işlenen=1'));
    expect(summary, contains('uçtan uca (tetik→anons komutu): n=1'));
    expect(summary, contains('titreşim: gönderilen=1 hatalı=0'));
    expect(summary, contains('anons: başlatılan=2'));
  });

  test(
    'ilk engel uyarısı "EyeCon hazır." cümlesini bekletmez, onu keser',
    () async {
      detector.autoResult = [detectionAt('chair', 0.05, 0.4)];

      await controller().start();
      await pumpEventQueue();

      expect(tts.spoken, ['EyeCon hazır.']);

      // info seviyesi 2/3 onay kuralından geçmek için iki kare gerekir.
      for (final sequence in [1, 2]) {
        frames.controller.add(
          frameAt(sequence, DateTime.now(), tofLeftMm: 1500),
        );
        await pumpEventQueue();
      }

      expect(tts.stopCount, 1);
      expect(tts.spoken, ['EyeCon hazır.', 'Solda sandalye, 1,5 metre']);
    },
  );

  test('çift start çağrısı kaynağı bir kez başlatır', () async {
    await Future.wait([controller().start(), controller().start()]);

    expect(source.startCount, 1);
  });

  test(
    'gözlük bağlantısı kopunca durum güncellenir ve kritik uyarı okunur',
    () async {
      await controller().start();
      await pumpEventQueue();

      connection.emit(DeviceConnectionState.listening);
      await pumpEventQueue();

      expect(current().connection, DeviceConnectionState.listening);
      expect(tts.spoken, [
        'EyeCon hazır.',
        'Gözlük bağlantısı koptu. Engel titreşimi gözlükte çalışmaya devam ediyor.',
      ]);
    },
  );

  group('gözlük ağına katılınamadı (networkFailed)', () {
    const failed =
        'Gözlük ağına katılınamadı. Gözlükte bir düğmeye basın; gözlüğün '
        'açık olduğunu ve Wi-Fi parolasını kontrol edin.';

    test(
      'bir kez söylenir ve günlüğe yazılır; aynı dönemde tekrar yok',
      () async {
        final log = InMemoryEventLogRepository();

        container.dispose();
        container = makeContainer(
          extra: [eventLogRepositoryProvider.overrideWithValue(log)],
        );

        await controller().start();
        await pumpEventQueue();

        connection.emit(DeviceConnectionState.networkFailed);
        connection.emit(DeviceConnectionState.networkFailed);
        await pumpEventQueue();

        expect(current().connection, DeviceConnectionState.networkFailed);
        expect(tts.spoken.where((t) => t == failed), hasLength(1));
        expect(
          log.entries.where(
            (e) =>
                e.type == EventType.disconnect &&
                e.severity == EventSeverity.critical,
          ),
          hasLength(1),
        );
      },
    );

    test(
      '"Yeniden dene" ile listening olunca "koptu" denmez; yeni dönem yeniden',
      () async {
        final log = InMemoryEventLogRepository();

        container.dispose();
        container = makeContainer(
          extra: [eventLogRepositoryProvider.overrideWithValue(log)],
        );

        await controller().start();
        await pumpEventQueue();

        connection.emit(DeviceConnectionState.networkFailed);
        await pumpEventQueue();
        connection.emit(DeviceConnectionState.listening);
        await pumpEventQueue();

        expect(
          tts.spoken,
          isNot(
            contains(
              'Gözlük bağlantısı koptu. Engel titreşimi gözlükte çalışmaya devam ediyor.',
            ),
          ),
        );
        expect(
          log.entries.where((e) => e.severity == EventSeverity.warning),
          isEmpty,
          reason: 'kopma kaydı yazılmaz',
        );

        // Yeni hata dönemi yeniden ele alınır. (Anons kuyruğu aynı anahtarı 4 sn
        // içinde tekrarlamaz; gerçekte dönemler en az 9 sn arayla gelir.)
        connection.emit(DeviceConnectionState.networkFailed);
        await pumpEventQueue();

        expect(
          log.entries.where((e) => e.severity == EventSeverity.critical),
          hasLength(2),
        );
      },
    );
  });

  test(
    'uçtan uca: soldan yaklaşan engel sol motoru çalıştırır ve konuşur',
    () async {
      final engine = ScenarioEngine(
        images: MemoryFrameImageSource({
          ScenarioImage.scene: Uint8List.fromList([1]),
          ScenarioImage.blank: Uint8List.fromList([2]),
        }),
        frameInterval: Duration.zero,
      );
      final mockHaptic = container.read(mockHapticDriverProvider);

      container.dispose();
      container = ProviderContainer(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          ttsProvider.overrideWithValue(tts),
          objectDetectorProvider.overrideWithValue(
            detector..autoResult = [detectionAt('chair', 0.05, 0.4)],
          ),
          scenarioEngineProvider.overrideWithValue(engine),
          mockHapticDriverProvider.overrideWithValue(mockHaptic),
          signalSourceProvider.overrideWithValue(
            _ManualScenarioSource(engine, Scenarios.approachingLeft),
          ),
        ],
      );

      await controller().start();

      for (var i = 0; i < 140; i++) {
        engine.tick();
        await pumpEventQueue();
      }

      final sides = mockHaptic.commands.map((c) => c.side).toSet();

      expect(sides, {HapticSide.left});
      expect(
        mockHaptic.commands.map((c) => c.pattern),
        contains(HapticPattern.rapid),
      );
      expect(tts.spoken.any((text) => text.contains('Solda sandalye')), isTrue);
      expect(current().lastReport, isNotNull);
    },
  );

  group('model profili: güç moduna göre, başlarken sabitlenir', () {
    ProviderContainer withSettings(UserSettings settings) {
      container.dispose();

      return container = makeContainer(
        extra: [
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(settings),
          ),
        ],
      );
    }

    String detectModelLine() =>
        logLines.firstWhere((l) => l.startsWith('[DETECT] model: '));

    test(
      'Saver -> fast; çalışırken profil sabit, durdurunca kilit kalkar',
      () async {
        withSettings(const UserSettings(lastUserMode: OperatingMode.saver));

        await controller().start();
        await pumpEventQueue();

        expect(
          detectModelLine(),
          contains('variants/yolo26n_int8 (profil fast [otomatik: mod=saver]'),
        );
        expect(container.read(modelProfileLatchProvider), ModelProfile.fast);

        // Çalışırken mod Full'a dönse de çalışan model değişmez.
        await container
            .read(userSettingsControllerProvider.notifier)
            .setModelProfileAuto(true);
        container
            .read(userSettingsControllerProvider.notifier)
            .state = container
            .read(userSettingsControllerProvider)
            .copyWith(lastUserMode: OperatingMode.full);

        expect(
          container.read(resolvedModelProfileProvider),
          ModelProfile.balanced,
        );
        expect(
          container.read(modelProfileProvider),
          ModelProfile.fast,
          reason: 'sabitlenmiş',
        );

        await controller().stop();

        expect(container.read(modelProfileLatchProvider), isNull);
        expect(
          container.read(modelProfileProvider),
          ModelProfile.balanced,
          reason: 'boşta yeniden çözülür',
        );
      },
    );

    test('çalışırken profil seçmek çalışan varyantı değiştirmez; durdurunca '
        'yeni profil geçerli olur', () async {
      withSettings(
        const UserSettings(
          modelProfile: ModelProfile.balanced,
          modelProfileAuto: false,
          modelVariant: 'yolo26s_int8.tflite',
        ),
      );
      await container.read(userSettingsControllerProvider.notifier).load();
      await controller().start();
      await pumpEventQueue();

      final running = container.read(visionConfigProvider);

      expect(running.modelPath, 'assets/models/variants/yolo26s_int8.tflite');

      await container
          .read(userSettingsControllerProvider.notifier)
          .setModelProfile(ModelProfile.fast);

      expect(
        container.read(userSettingsControllerProvider).modelVariant,
        isNull,
      );
      expect(
        container.read(visionConfigProvider),
        same(running),
        reason: 'a rebuild would dispose the running detector and pipeline',
      );

      await controller().stop();

      expect(
        container.read(visionConfigProvider).modelPath,
        'assets/models/variants/yolo26n_int8.tflite',
      );
    });

    test('Full -> balanced', () async {
      withSettings(const UserSettings(lastUserMode: OperatingMode.full));

      await controller().start();
      await pumpEventQueue();

      expect(
        detectModelLine(),
        contains(
          'variants/yolo26n_w8a32 (profil balanced [otomatik: mod=full]',
        ),
      );
    });

    test(
      'elle seçilen accurate otomatik değil, "elle" yazılır ve yolo26s w8a32 yüklenir',
      () async {
        withSettings(
          const UserSettings(
            modelProfile: ModelProfile.accurate,
            modelProfileAuto: false,
          ),
        );

        await controller().start();
        await pumpEventQueue();

        expect(
          detectModelLine(),
          contains('variants/yolo26s_w8a32 (profil accurate [elle]'),
        );
        expect(
          detectModelLine(),
          contains('dosya: assets/models/variants/yolo26s_w8a32.tflite'),
        );
      },
    );

    test('başlatma başarısız olsa da kilit kalkar', () async {
      withSettings(const UserSettings(lastUserMode: OperatingMode.saver));
      source.onStart = () => throw StateError('kaynak açılamadı');

      await controller().start();
      await pumpEventQueue();

      expect(current().phase, AssistantPhase.failed);
      expect(container.read(modelProfileLatchProvider), isNull);
    });
  });

  group('ekran kapalıyken çalışma (ön plan servisi)', () {
    late List<String> order;
    late FakeBackground background;

    setUp(() {
      container.dispose();
      order = [];
      tts = _InstantTts();
      background = FakeBackground(order);
      source.onStart = () => order.add('source:start');
      container = makeContainer(
        extra: [
          backgroundServiceProvider.overrideWithValue(background),
          notificationPermissionProvider.overrideWithValue(background),
        ],
      );
    });

    test(
      'Başlat izinleri açıklar, servisi başlatır, sonra kaynağı açar',
      () async {
        await controller().start();
        await pumpEventQueue();

        // Bildirim izni sesli açıklamadan sonra istenir; servis izinden sonra,
        // sinyal kaynağından önce başlar.
        expect(order, [
          'notification:request',
          'service:start',
          'source:start',
        ]);
        expect(
          tts.spoken.any((t) => t.contains('bildirim izni gerekiyor')),
          isTrue,
        );
      },
    );

    test('Durdur servisi kapatır', () async {
      await controller().start();
      await controller().stop();

      expect(order.last, 'service:stop');
      expect(order.where((e) => e == 'service:stop'), hasLength(1));
    });

    test('servis başlatılamasa da asistan çalışır', () async {
      background.startResult = false;

      await controller().start();

      expect(current().phase, AssistantPhase.running);
    });

    group('servis başlatılamazsa uyarı', () {
      const warning =
          'Arka plan servisi başlatılamadı. Ekran kapanınca bağlantı kopabilir.';

      ProviderContainer containerFor(
        AppEnvironment environment, {
        bool supported = true,
      }) {
        container.dispose();

        return makeContainer(
          environment: environment,
          extra: [
            backgroundServiceProvider.overrideWithValue(background),
            notificationPermissionProvider.overrideWithValue(background),
            backgroundServiceSupportedProvider.overrideWithValue(supported),
          ],
        );
      }

      test('gözlük modunda bir kez söylenir ve günlüğe yazılır', () async {
        background.startResult = false;
        container = containerFor(AppEnvironment.device);

        await controller().start();
        await pumpEventQueue();

        expect(tts.spoken.where((t) => t == warning), hasLength(1));
        expect(logLines.where((l) => l.contains('[BACKGROUND]')), hasLength(1));
        expect(current().phase, AssistantPhase.running);
      });

      test('servis başladıysa söylenmez', () async {
        container = containerFor(AppEnvironment.device);

        await controller().start();
        await pumpEventQueue();

        expect(tts.spoken, isNot(contains(warning)));
      });

      test('servisi olmayan platformda söylenmez', () async {
        background.startResult = false;
        container = containerFor(AppEnvironment.device, supported: false);

        await controller().start();
        await pumpEventQueue();

        expect(tts.spoken, isNot(contains(warning)));
        expect(logLines.where((l) => l.contains('[BACKGROUND]')), isEmpty);
      });

      for (final environment in [AppEnvironment.phone, AppEnvironment.mock]) {
        test('${environment.name} ortamı değişmez: söylenmez', () async {
          background.startResult = false;
          container = containerFor(environment);

          await controller().start();
          await pumpEventQueue();

          expect(tts.spoken, isNot(contains(warning)));
          expect(logLines.where((l) => l.contains('[BACKGROUND]')), isEmpty);
        });
      }
    });

    test('başlatma başarısız olursa servis kapatılır', () async {
      source.failOnStart = StateError('kaynak yok');

      await controller().start();

      expect(current().phase, AssistantPhase.failed);
      expect(order.contains('service:start'), isTrue);
      expect(order.last, 'service:stop');
    });
  });
}
