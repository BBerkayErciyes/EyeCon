import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/presentation/widgets/glasses_form.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:flutter/material.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

class _FailingSettings extends InMemorySettingsRepository {
  bool failSave = true;

  @override
  Future<void> save(UserSettings settings) async {
    if (failSave) throw StateError('disk');

    await super.save(settings);
  }
}

class _FailingSecrets extends InMemorySecretStore {
  @override
  Future<void> write(String key, String value) async => throw StateError('x');
}

/// C: a failed write is not swallowed silently: the user hears/sees
/// "Kaydedilemedi. Tekrar deneyin." (rate limited) and `busy` is reset.
void main() {
  const message = 'Kaydedilemedi. Tekrar deneyin.';

  group('UserSettingsController', () {
    late _FailingSettings repository;
    late FakeTts tts;
    late ProviderContainer container;
    late DateTime now;

    setUp(() {
      repository = _FailingSettings();
      tts = FakeTts();
      now = DateTime(2026, 1, 1, 12);
      container = makeContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
          ttsProvider.overrideWithValue(tts),
        ],
      );
    });

    UserSettingsController controller() {
      final c = container.read(userSettingsControllerProvider.notifier);

      c.clock = () => now;

      return c;
    }

    test(
      'failed write: state unchanged, announced once per window, no throw',
      () async {
        final c = controller();
        final before = container.read(userSettingsControllerProvider).ttsRate;

        await c.setSpeechRate(0.5);
        await c.setSpeechRate(0.6);

        expect(container.read(userSettingsControllerProvider).ttsRate, before);
        expect(c.failedWrites, 2);

        await pumpEventQueue();

        expect(tts.spoken.where((t) => t == message), hasLength(1));

        now = now.add(const Duration(seconds: 11));
        await c.setSpeechRate(0.7);
        await pumpEventQueue();
        tts.finishCurrent();
        await pumpEventQueue();

        expect(c.failedWrites, 3);
        expect(tts.spoken.where((t) => t == message), hasLength(2));
      },
    );

    test('failed contact write returns failed, not saved', () async {
      final result = await controller().saveEmergencyContact(
        name: 'Ayşe',
        number: '+905551112233',
      );

      expect(result, ContactSaveResult.failed);
      expect(
        container.read(userSettingsControllerProvider).hasVerifiedContact,
        isFalse,
      );
    });

    test('a working write still succeeds', () async {
      repository.failSave = false;

      await controller().setSpeechRate(0.5);

      expect(container.read(userSettingsControllerProvider).ttsRate, 0.5);
    });
  });

  testWidgets('GlassesForm: storage failure is shown, not saved', (
    tester,
  ) async {
    var saved = false;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          ttsProvider.overrideWithValue(FakeTts()),
          secretStoreProvider.overrideWithValue(_FailingSecrets()),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GlassesForm(onSaved: () => saved = true),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'EyeCon-Glasses');
    await tester.enterText(find.byType(TextField).last, 'correct-horse');
    await tester.ensureVisible(find.text('Gözlüğü kaydet'));
    await tester.tap(find.text('Gözlüğü kaydet'));
    await tester.pumpAndSettle();

    expect(saved, isFalse);
    expect(find.text(message), findsOneWidget);
  });
}
