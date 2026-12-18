import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';

import '../support/test_container.dart';

void main() {
  test('Android lists all 6 profiles, balanced is the default', () {
    final android = ModelProfile.availableProfiles(isIOS: false);

    expect(android.map((p) => p.id), [
      'fast',
      'balanced',
      'accurate',
      'eyecon89',
      'eyecon89_try6',
      'eyecon89_try7',
    ]);
    expect(DetectionPolicy.defaults.defaultModelProfile, ModelProfile.balanced);
    expect(ModelProfile.fallback, ModelProfile.balanced);
    expect(const UserSettings().modelProfile, ModelProfile.balanced);
  });

  test('iOS lists only the 4 profiles with a bundled Core ML model', () {
    expect(ModelProfile.availableProfiles(isIOS: true).map((p) => p.id), [
      'fast',
      'balanced',
      'accurate',
      'eyecon89',
    ]);
  });

  test('every profile has a policy entry; try6/try7 are manual only', () {
    for (final p in ModelProfile.values) {
      expect(
        DetectionPolicy.defaults.modelProfiles[p],
        isNotNull,
        reason: p.id,
      );
    }
    expect(ModelProfile.eyecon89Try6.isManualOnly, isTrue);
    expect(ModelProfile.eyecon89Try7.isManualOnly, isTrue);
    expect(ModelProfile.fast.isManualOnly, isFalse);
    expect(ModelProfile.balanced.isManualOnly, isFalse);
    expect(
      DetectionPolicy
          .defaults
          .modelProfiles[ModelProfile.eyecon89Try6]!
          .modelPath,
      'assets/models/variants/yolo26n_eyecon89_w8a32_try6.tflite',
    );
    expect(
      DetectionPolicy
          .defaults
          .modelProfiles[ModelProfile.eyecon89Try7]!
          .modelPath,
      'assets/models/variants/yolo26n_eyecon89_w8a32_try7.tflite',
    );
  });

  test('saved id round-trips; unknown id falls back to balanced', () {
    for (final p in ModelProfile.values) {
      expect(ModelProfile.parse(p.id), p);
    }
    expect(ModelProfile.parse('eyecon89_try9'), ModelProfile.balanced);
    expect(ModelProfile.parse(null), ModelProfile.balanced);
  });

  test('unavailable saved profile resolves to balanced on iOS only', () {
    expect(
      ModelProfile.eyecon89Try7.resolvedFor(isIOS: true),
      ModelProfile.balanced,
    );
    expect(
      ModelProfile.eyecon89Try7.resolvedFor(isIOS: false),
      ModelProfile.eyecon89Try7,
    );
    expect(
      ModelProfile.eyecon89.resolvedFor(isIOS: true),
      ModelProfile.eyecon89,
    );
  });

  test('JSON policy: try6/try7 entries parse and power modes ignore them', () {
    final policy = DetectionPolicy.fromJson({
      'powerModeProfiles': {'home': 'eyecon89_try6', 'saver': 'eyecon89_try7'},
      'modelProfiles': {
        'eyecon89_try6': {
          'label': 'x',
          'modelPath': 'assets/models/variants/a.tflite',
        },
      },
    });

    expect(policy.modelProfiles[ModelProfile.eyecon89Try6]!.label, 'x');
    expect(policy.profileForMode(OperatingMode.home), ModelProfile.balanced);
  });

  test('resolved profile provider: iOS falls back, Android keeps it', () async {
    for (final ios in [true, false]) {
      final c = makeContainer(
        overrides: [
          isIosPlatformProvider.overrideWithValue(ios),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(
              const UserSettings(
                modelProfile: ModelProfile.eyecon89Try6,
                modelProfileAuto: false,
              ),
            ),
          ),
        ],
      );
      await c.read(userSettingsControllerProvider.notifier).load();

      expect(
        c.read(resolvedModelProfileProvider),
        ios ? ModelProfile.balanced : ModelProfile.eyecon89Try6,
        reason: 'ios=$ios',
      );
      expect(c.read(availableModelProfilesProvider).length, ios ? 4 : 6);
    }
  });
}
