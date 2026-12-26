import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/app/providers/voice_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/voice_input_port.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/pages/settings/contact_page.dart';
import 'package:mobile_app/presentation/pages/settings/help_page.dart';
import 'package:mobile_app/presentation/widgets/activity_cards.dart';

import '../fakes/fakes.dart';

class _FixedAssistant extends AssistantController {
  final AssistantState initial;

  _FixedAssistant(this.initial);

  @override
  AssistantState build() => initial;
}

class _FakeVoice implements VoiceInputPort {
  List<String>? heard;
  String? languageTag;

  _FakeVoice(this.heard);

  @override
  Future<List<String>?> listen({
    required String languageTag,
    required String prompt,
  }) async {
    this.languageTag = languageTag;

    return heard;
  }
}

class _SessionAssistant extends _FixedAssistant {
  int starts = 0;
  int stops = 0;

  _SessionAssistant(super.initial);

  @override
  Future<void> start() async => starts++;

  @override
  Future<void> stop() async => stops++;
}

class _FixedStatus extends DeviceStatusController {
  final DeviceStatusState initial;

  _FixedStatus(this.initial);

  @override
  DeviceStatusState build() => initial;
}

const _running = AssistantState(
  phase: AssistantPhase.running,
  connection: DeviceConnectionState.connected,
);

/// E1 Ana ekran: approved reading order, states, single-channel feedback and
/// the four accessibility guidelines.
void main() {
  late FakeTts tts;
  late FakeFrameSource frames;
  late List<String> announced;

  setUp(() {
    tts = FakeTts();
    frames = FakeFrameSource();
    announced = [];
  });

  Future<void> pumpHome(
    WidgetTester tester, {
    AppEnvironment env = AppEnvironment.device,
    AssistantState? state,
    AssistantController? assistant,
    SosStatus? sos,
    DeviceStatusState device = const DeviceStatusState(
      batteryPercent: 72,
      link: DeviceConnectionState.connected,
    ),
    bool contact = false,
    bool withResult = false,
    bool screenReader = false,
    bool actions = true,
    bool manualWifiJoin = false,
    OperatingMode mode = OperatingMode.saver,
    VoiceInputPort? voice,
    ThemeData? theme,
    Size size = const Size(411, 2600),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        final map = message as Map<Object?, Object?>;
        if (map['type'] == 'announce') {
          announced.add(
            (map['data'] as Map<Object?, Object?>)['message']! as String,
          );
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );

    final recognitions = InMemoryRecognitionRepository();

    if (withResult) {
      await recognitions.add(
        RecognitionRecord(
          at: DateTime.now().subtract(const Duration(minutes: 2, seconds: 5)),
          kind: RecognitionKind.object,
          trigger: RecognitionTrigger.buttonSingle,
          summary: 'Önde masa, iki metre.',
        ),
      );
    }

    final settings = InMemorySettingsRepository();

    if (contact) {
      await settings.save(
        UserSettings(
          emergencyName: 'Ayşe',
          emergencyNumber: '+905551112233',
          emergencyVerifiedAt: DateTime(2026),
        ),
      );
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          manualGlassesWifiJoinProvider.overrideWithValue(manualWifiJoin),
          voiceInputProvider.overrideWithValue(voice),
          phoneActionButtonsProvider.overrideWithValue(actions),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(frames),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
          emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
          metricsLogProvider.overrideWithValue((_) {}),
          recognitionRepositoryProvider.overrideWithValue(recognitions),
          settingsRepositoryProvider.overrideWithValue(settings),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          deviceStatusControllerProvider.overrideWith(
            () => _FixedStatus(device),
          ),
          deviceModeStateProvider.overrideWith(
            (ref) => Stream.value(
              ModeState(
                userMode: mode,
                effective: mode,
                power: PowerState.active,
              ),
            ),
          ),
          if (sos != null)
            sosStatusProvider.overrideWith((ref) => Stream.value(sos)),
          if (assistant != null)
            assistantControllerProvider.overrideWith(() => assistant)
          else if (state != null)
            assistantControllerProvider.overrideWith(
              () => _FixedAssistant(state),
            ),
        ],
        child: MaterialApp(
          theme: theme ?? AppThemes.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(accessibleNavigation: screenReader),
            child: child!,
          ),
          home: const HomePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<String> order(WidgetTester tester) => [
    for (final n in tester.semantics.simulatedAccessibilityTraversal())
      n.getSemanticsData().label.replaceAll('\n', ' '),
  ];

  testWidgets('Home mode: the card says the obstacle warning is off', (
    tester,
  ) async {
    await pumpHome(tester, state: _running, mode: OperatingMode.home);

    expect(find.textContaining('Engel uyarısı kapalı'), findsOneWidget);
    expect(find.textContaining('Engel uyarısı açık'), findsNothing);
  });

  testWidgets('reading order, running, no contact', (tester) async {
    final handle = tester.ensureSemantics();

    await pumpHome(tester, state: _running, withResult: true);

    expect(order(tester), [
      'EyeCon',
      'Gözlük bağlı. Pil yüzde 72. Tasarruf modu. Engel uyarısı açık',
      'Uyarı. Acil kişi kayıtlı değil. SOS arama yapamaz. Ekle',
      'Durdur',
      'Nesne tanı',
      'Metin oku',
      'Son sonucu tekrar oku',
      'Son sonuç',
      'Nesne, gözlükten, 2 dakika önce. Önde masa, iki metre.',
      'Son etkinlikler',
      'Henüz etkinlik yok.',
      'Yardım',
      'Ayarlar',
    ]);
    handle.dispose();
  });

  testWidgets('contact saved: no warning; phone: never a warning', (
    tester,
  ) async {
    await pumpHome(tester, contact: true);
    expect(find.textContaining('Acil kişi kayıtlı değil'), findsNothing);
  });

  testWidgets('phone: no contact warning, no Settings button', (tester) async {
    await pumpHome(tester, env: AppEnvironment.phone);
    expect(find.textContaining('Acil kişi kayıtlı değil'), findsNothing);
    expect(find.text('Ayarlar'), findsNothing);
  });

  testWidgets('"Ekle": opens the contact page', (tester) async {
    await pumpHome(tester);
    await tester.tap(find.text('Ekle'));
    await tester.pumpAndSettle();
    expect(find.byType(ContactPage), findsOneWidget);
  });

  testWidgets('"Ekle": mock opens the contact page too', (tester) async {
    await pumpHome(tester, env: AppEnvironment.mock);
    await tester.tap(find.text('Ekle'));
    await tester.pumpAndSettle();
    expect(find.byType(ContactPage), findsOneWidget);
  });

  testWidgets('header: "Yardım" opens Help', (tester) async {
    await pumpHome(tester);
    await tester.tap(find.text('Yardım'));
    await tester.pumpAndSettle();
    expect(find.byType(HelpPage), findsOneWidget);
  });

  testWidgets('connection error: Yeniden dene right after the card', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pumpHome(
      tester,
      state: const AssistantState(
        phase: AssistantPhase.running,
        connection: DeviceConnectionState.networkFailed,
      ),
    );

    final labels = order(tester);

    expect(labels[1], startsWith('Bağlantı hatası.'));
    expect(labels[2], startsWith('Yeniden dene'));
    handle.dispose();
  });

  group('manual Wi-Fi join guidance (iOS)', () {
    const hintTr =
        'Gözlükte bir düğmeye basın, sonra Ayarlar, Wi-Fi bölümünden gözlük '
        'ağına bağlanın. Bağlıysanız EyeCon için Yerel Ağ iznini kontrol edin.';
    const hintEn =
        'Press a button on the glasses, then join the glasses network in '
        'Settings, under Wi-Fi. If you are already joined, check the Local '
        'Network permission for EyeCon.';

    AssistantState listening({required bool unreachable}) => AssistantState(
      phase: AssistantPhase.running,
      connection: DeviceConnectionState.listening,
      glassesUnreachable: unreachable,
    );

    for (final unreachable in [false, true]) {
      testWidgets('card shows it, no live region (unreachable=$unreachable)', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();

        await pumpHome(
          tester,
          state: listening(unreachable: unreachable),
          manualWifiJoin: true,
        );

        expect(find.textContaining(hintTr), findsOneWidget);
        expect(
          find.semantics.byPredicate(
            (n) => n.getSemanticsData().flagsCollection.isLiveRegion,
          ),
          findsNothing,
        );
        expect(announced, isEmpty);
        handle.dispose();
      });

      testWidgets('not shown elsewhere (unreachable=$unreachable)', (
        tester,
      ) async {
        await pumpHome(tester, state: listening(unreachable: unreachable));

        expect(find.textContaining('Yerel Ağ'), findsNothing);
        expect(
          find.textContaining(
            unreachable ? 'açık ve yakında' : 'Gözlük bağlı değil.',
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets('English', (tester) async {
      L10n.current = AppLanguage.en;
      addTearDown(() => L10n.current = AppLanguage.tr);

      await pumpHome(
        tester,
        state: listening(unreachable: true),
        manualWifiJoin: true,
      );

      expect(find.textContaining(hintEn), findsOneWidget);
    });
  });

  testWidgets('low battery is a word, not only a colour', (tester) async {
    await pumpHome(
      tester,
      state: _running,
      device: const DeviceStatusState(batteryPercent: 12),
    );
    expect(find.text('Pil %12, düşük'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsWidgets);
  });

  for (final label in ['Nesne tanı', 'Metin oku']) {
    testWidgets('$label before Start: spoken once, by the app', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text(label));
      await tester.pump();
      expect(tts.spoken, ["Önce Başlat'a basın."]);
      expect(announced, isEmpty);
    });

    testWidgets('$label before Start, screen reader on: only it speaks', (
      tester,
    ) async {
      await pumpHome(tester, screenReader: true);
      await tester.tap(find.text(label));
      await tester.pump();
      expect(tts.spoken, isEmpty);
      expect(announced, ["Önce Başlat'a basın."]);
    });

    testWidgets('$label with the link down', (tester) async {
      await pumpHome(
        tester,
        state: const AssistantState(
          phase: AssistantPhase.running,
          connection: DeviceConnectionState.listening,
        ),
      );
      await tester.tap(find.text(label));
      await tester.pump();
      expect(tts.spoken, ['Gözlük bağlı değil.']);
    });

    testWidgets('$label while running asks the glasses for a frame', (
      tester,
    ) async {
      var captures = 0;

      frames.onRequestCapture = () {
        captures++;
        frames.controller.add(frameAt(1, DateTime.now()));
      };
      await pumpHome(tester, state: _running);
      await tester.tap(find.text(label));
      await tester.pump(const Duration(seconds: 30));
      expect(captures, greaterThan(0));
      await tester.pump(const Duration(minutes: 3));
    });
  }

  testWidgets('one flag removes both phone buttons', (tester) async {
    await pumpHome(tester, actions: false);
    expect(find.text('Nesne tanı'), findsNothing);
    expect(find.text('Metin oku'), findsNothing);
    expect(find.text('Son sonucu tekrar oku'), findsOneWidget);
  });

  testWidgets('repeat: disabled without a result, else "Tekrar: …"', (
    tester,
  ) async {
    await pumpHome(tester);
    await tester.tap(find.text('Son sonucu tekrar oku'));
    await tester.pump();
    expect(tts.spoken, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await pumpHome(tester, withResult: true);
    await tester.tap(find.text('Son sonucu tekrar oku'));
    await tester.pump();
    expect(tts.spoken, ['Tekrar: Önde masa, iki metre.']);
  });

  testWidgets('Başlat becomes Durdur on the same element (focus kept)', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pumpHome(tester, env: AppEnvironment.mock);

    final before = tester.getSemantics(find.text('Başlat')).id;

    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.text('Durdur')).id, before);
    expect(announced, contains('Başlatılıyor.'));

    await tester.tap(find.text('Durdur'));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.text('Başlat')).id, before);
    expect(announced, contains('Durduruldu.'));
    handle.dispose();
  });

  testWidgets('no live region on the page', (tester) async {
    final handle = tester.ensureSemantics();

    await pumpHome(tester, state: _running, withResult: true);
    expect(
      find.semantics.byPredicate(
        (n) => n.getSemanticsData().flagsCollection.isLiveRegion,
      ),
      findsNothing,
    );
    handle.dispose();
  });

  testWidgets('target heights', (tester) async {
    await pumpHome(tester, state: _running, withResult: true);

    double height(String text) => tester
        .getSize(
          find.ancestor(
            of: find.text(text),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        )
        .height;

    for (final text in ['Durdur', 'Son sonucu tekrar oku']) {
      expect(height(text), greaterThanOrEqualTo(96), reason: text);
    }
    for (final text in ['Nesne tanı', 'Metin oku']) {
      expect(height(text), greaterThanOrEqualTo(72), reason: text);
    }
    for (final text in ['Ekle', 'Ayarlar']) {
      expect(height(text), greaterThanOrEqualTo(56), reason: text);
    }
    expect(find.byType(LastResultCard), findsOneWidget);
  });

  final states = <String, AssistantState?>{
    'idle': null,
    'running': _running,
    'link error': const AssistantState(
      phase: AssistantPhase.running,
      connection: DeviceConnectionState.networkFailed,
    ),
    'failed': const AssistantState(phase: AssistantPhase.failed),
  };

  for (final (name, theme) in [
    ('dark', AppThemes.dark),
    ('light', AppThemes.light),
  ]) {
    for (final MapEntry(key: label, value: state) in states.entries) {
      testWidgets('guidelines: $label, $name', (tester) async {
        final handle = tester.ensureSemantics();

        await pumpHome(tester, state: state, theme: theme, withResult: true);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });

      for (final scale in [2.0, 3.0]) {
        testWidgets('no overflow: $label, $name, x$scale, 320x568', (
          tester,
        ) async {
          await pumpHome(
            tester,
            state: state,
            theme: theme,
            withResult: true,
            size: const Size(320, 568),
            scale: scale,
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  group('Sesli komut', () {
    Future<void> say(
      WidgetTester tester,
      List<String>? heard, {
      AssistantState state = _running,
      AssistantController? assistant,
      SosStatus? sos,
      bool withResult = false,
      bool screenReader = false,
    }) async {
      await pumpHome(
        tester,
        voice: _FakeVoice(heard),
        state: state,
        assistant: assistant,
        sos: sos,
        withResult: withResult,
        screenReader: screenReader,
      );
      await tester.ensureVisible(find.text('Sesli komut'));
      await tester.tap(find.text('Sesli komut'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('no voice input: no button', (tester) async {
      await pumpHome(tester, state: _running);

      expect(find.text('Sesli komut'), findsNothing);
    });

    testWidgets('read between Metin oku and Son sonucu tekrar oku', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pumpHome(tester, state: _running, voice: _FakeVoice([]));

      final stops = order(tester);
      final at = stops.indexOf('Sesli komut');

      expect(stops[at - 1], 'Metin oku');
      expect(stops[at + 1], 'Son sonucu tekrar oku');
      handle.dispose();
    });

    testWidgets('listens in the language of the app', (tester) async {
      final voice = _FakeVoice([]);

      await pumpHome(tester, state: _running, voice: voice);
      await tester.ensureVisible(find.text('Sesli komut'));
      await tester.tap(find.text('Sesli komut'));
      await tester.pump();

      expect(voice.languageTag, 'tr-TR');
    });

    for (final text in ['nesne tanı', 'metin oku']) {
      testWidgets('"$text" needs Start, like the button', (tester) async {
        await say(tester, [text], state: const AssistantState());

        expect(tts.spoken, ["Önce Başlat'a basın."]);
      });
    }

    testWidgets('"nesne tanı" takes a picture', (tester) async {
      var captures = 0;
      frames.onRequestCapture = () => captures++;
      await say(tester, ['nesne tanı']);

      expect(captures, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('"durum" says what the status card shows', (tester) async {
      await say(tester, ['durum']);

      expect(tts.spoken, [
        'Gözlük bağlı. Pil yüzde 72. Tasarruf modu. Engel uyarısı açık',
      ]);
    });

    testWidgets('"durum" with a screen reader: only the screen reader', (
      tester,
    ) async {
      await say(tester, ['durum'], screenReader: true);

      expect(announced.single, startsWith('Gözlük bağlı.'));
      expect(tts.spoken, isEmpty);
    });

    testWidgets('"tekrarla" with and without a result', (tester) async {
      await say(tester, ['tekrarla'], withResult: true);
      expect(tts.spoken, ['Tekrar: Önde masa, iki metre.']);
    });

    testWidgets('"tekrarla" without a result', (tester) async {
      await say(tester, ['tekrarla']);
      expect(tts.spoken, ['Henüz sonuç yok.']);
    });

    testWidgets('"başlat" starts once, says so when running', (tester) async {
      final idle = _SessionAssistant(const AssistantState());
      await say(tester, ['başlat'], assistant: idle);
      expect(idle.starts, 1);
    });

    testWidgets('"başlat" while running', (tester) async {
      final running = _SessionAssistant(_running);
      await say(tester, ['başlat'], assistant: running);
      expect(running.starts, 0);
      expect(tts.spoken, ['EyeCon zaten çalışıyor.']);
    });

    testWidgets('"durdur" stops and says so', (tester) async {
      final running = _SessionAssistant(_running);
      await say(tester, ['durdur'], assistant: running);
      expect(running.stops, 1);
      expect(tts.spoken, ['Durduruldu.']);
    });

    testWidgets('"durdur" while not running', (tester) async {
      final idle = _SessionAssistant(const AssistantState());
      await say(tester, ['durdur'], assistant: idle);
      expect(idle.stops, 0);
      expect(tts.spoken, ['EyeCon çalışmıyor.']);
    });

    testWidgets('"imdat" only tells how, nobody is called', (tester) async {
      await say(tester, ['imdat']);

      expect(tts.spoken, [
        'SOS için gözlüğün düğmesini 3 saniye basılı tutun.',
      ]);
    });

    testWidgets('not understood: spoken and stays on the screen', (
      tester,
    ) async {
      await say(tester, ['bugün hava nasıl']);

      expect(tts.spoken.single, startsWith('Anlaşılmadı.'));
      await tester.pump(const Duration(minutes: 1));
      expect(find.textContaining('Anlaşılmadı.'), findsOneWidget);
    });

    testWidgets('no speech service', (tester) async {
      await say(tester, null);

      expect(
        tts.spoken.single,
        startsWith('Sesli komut şu an kullanılamıyor.'),
      );
    });

    testWidgets('closed window: silent', (tester) async {
      await say(tester, []);

      expect(tts.spoken, isEmpty);
      expect(find.byIcon(Icons.mic), findsOneWidget);
    });

    testWidgets('an SOS call in progress goes first', (tester) async {
      final running = _SessionAssistant(_running);
      await say(
        tester,
        ['durdur'],
        assistant: running,
        sos: const SosStatus(phase: SosPhase.calling, episode: 1),
      );

      expect(running.stops, 0);
    });

    for (final (name, theme) in [
      ('dark', AppThemes.dark),
      ('light', AppThemes.light),
    ]) {
      testWidgets('$name: guidelines with the problem shown', (tester) async {
        final handle = tester.ensureSemantics();

        await pumpHome(
          tester,
          state: _running,
          theme: theme,
          voice: _FakeVoice(['bugün hava nasıl']),
        );
        await tester.tap(find.text('Sesli komut'));
        await tester.pumpAndSettle();

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }

    testWidgets('320 dp at 3x fits', (tester) async {
      await pumpHome(
        tester,
        state: _running,
        voice: _FakeVoice([]),
        size: const Size(320, 568),
        scale: 3,
      );

      expect(tester.takeException(), isNull);
    });
  });
}
