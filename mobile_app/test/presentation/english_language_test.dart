import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/speech/flutter_tts_engine.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/search_target.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/domain/services/activity_text.dart';
import 'package:mobile_app/domain/services/allergen_text_scan.dart';
import 'package:mobile_app/domain/services/item_finder.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_formatter.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';

import '../fakes/fakes.dart';

const _channel = MethodChannel('flutter_tts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // `L10n.current` is global: every test leaves it Turkish again.
  tearDown(() => L10n.current = AppLanguage.tr);

  test('unknown or missing stored language falls back to Turkish', () {
    expect(AppLanguage.parse('en-US'), AppLanguage.en);
    expect(AppLanguage.parse('de-DE'), AppLanguage.tr);
    expect(AppLanguage.parse(null), AppLanguage.tr);
  });

  group('English announcements', () {
    setUp(() => L10n.current = AppLanguage.en);

    const formatter = ObstacleAnnouncementFormatter();

    FusedObstacle obstacle(
      Direction direction,
      ThreatLevel level, {
      String? className,
      int? mm,
    }) => FusedObstacle(
      direction: direction,
      level: level,
      source: ObstacleSource.fused,
      className: className,
      distanceMm: mm,
    );

    test('English word order, with the danger prefix', () {
      expect(
        formatter
            .format(
              obstacle(
                Direction.left,
                ThreatLevel.danger,
                className: 'chair',
                mm: 400,
              ),
            )!
            .text,
        'Watch out! Chair on the left, 40 centimeters',
      );
      expect(
        formatter
            .format(obstacle(Direction.center, ThreatLevel.info, mm: 1500))!
            .text,
        'Obstacle ahead, 1.5 meters',
      );
    });

    test('distance uses singular and plural', () {
      expect(formatter.distanceText(980), '1 meter');
      expect(formatter.distanceText(1000), '1 meter');
      expect(formatter.distanceText(2000), '2 meters');
    });

    test('found item and search targets', () {
      expect(
        formatter
            .formatFound(
              const FoundItem(
                className: 'bottle',
                direction: Direction.right,
                confidence: 0.9,
                distanceMm: 1000,
              ),
            )
            .text,
        'Bottle found on the right, 1 meter',
      );
      expect(
        commonSearchTargets.map((t) => t.label),
        containsAll(['bottle', 'phone', 'television']),
      );
    });

    test('activity line puts the object before the direction', () {
      EventLogEntry entry(Map<String, Object?> payload) => EventLogEntry(
        at: DateTime(2026),
        type: EventType.obstacle,
        severity: EventSeverity.info,
        payload: payload,
      );

      expect(
        describeEvent(entry({'direction': 'left', 'class': 'chair'})),
        'Obstacle: chair on the left',
      );
      expect(
        describeEvent(entry({'direction': 'center', 'distanceMm': 2000})),
        'Obstacle: ahead, 2 meters',
      );
    });

    test('allergen notes from read text', () {
      expect(
        allergenTextNote('Ingredients: egg, milk', ['en:eggs']),
        'The text contains words related to these allergens: eggs. '
        'It may be a reading error; check the label.',
      );
      expect(
        allergenTextNote('Ingredients: water', ['en:eggs']),
        startsWith('No match for your selected allergens'),
      );
    });

    test('relative time', () {
      final now = DateTime(2026, 1, 1, 12);

      expect(
        relativeTimeText(now, now.subtract(const Duration(minutes: 2))),
        '2 minutes ago',
      );
    });
  });

  test(
    'the speech engine follows a language switch between sentences',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final languages = <Object?>[];

      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'setLanguage') languages.add(call.arguments);

        // `speak` returning 0 completes the utterance at once.
        if (call.method == 'speak') return 0;

        return call.method == 'isLanguageAvailable' ? true : 1;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

      final engine = FlutterTtsEngine();

      await engine.speak('merhaba');
      L10n.current = AppLanguage.en;
      await engine.speak('hello');
      await engine.speak('again');

      expect(languages, ['tr-TR', 'en-US']);
    },
  );

  Future<InMemorySettingsRepository> pumpShell(
    WidgetTester tester, {
    required Size size,
    double scale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final settings = InMemorySettingsRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          ttsProvider.overrideWithValue(FakeTts()),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(FakeFrameSource()),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          metricsLogProvider.overrideWithValue((_) {}),
          settingsRepositoryProvider.overrideWithValue(settings),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();

    return settings;
  }

  Future<void> switchToEnglish(WidgetTester tester) async {
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );

    await container
        .read(userSettingsControllerProvider.notifier)
        .setLanguage(AppLanguage.en);
  }

  testWidgets(
    'the choice is stored and switches the text and speech language',
    (tester) async {
      final settings = await pumpShell(tester, size: const Size(411, 891));

      await switchToEnglish(tester);

      expect((await settings.load()).language, AppLanguage.en);
      expect(L10n.current, AppLanguage.en);
    },
  );

  testWidgets('Settings: Dil ve görünüm switches the language', (tester) async {
    final settings = await pumpShell(tester, size: const Size(411, 891));

    await tester.tap(
      find.descendant(
        of: find.byType(ShellBar),
        matching: find.text('Ayarlar'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dil ve görünüm'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('English'));
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();

    expect((await settings.load()).language, AppLanguage.en);
    expect(find.text('Language'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0, 3.0]) {
    testWidgets('English home screen and bar do not overflow at x$scale', (
      tester,
    ) async {
      L10n.current = AppLanguage.en;

      await pumpShell(tester, size: const Size(320, 568), scale: scale);

      expect(find.text('Not ready'), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
