import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/onboarding/onboarding_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/presentation/pages/onboarding_page.dart';

import '../fakes/fakes.dart';

class _FixedOnboarding extends OnboardingController {
  final OnboardingState initial;

  _FixedOnboarding(this.initial);

  @override
  OnboardingState build() => initial;
}

/// Every setup step, in both themes, with and without a warning on top.
void main() {
  Future<void> pump(
    WidgetTester tester,
    OnboardingStep step,
    ThemeData theme, {
    Size size = const Size(411, 2400),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          ttsProvider.overrideWithValue(FakeTts()),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
          onboardingControllerProvider.overrideWith(
            () => _FixedOnboarding(
              OnboardingState(
                step: step,
                message: 'Telefon izni verilmedi; SOS arama yapamaz.',
                problem: true,
                offerSettings: true,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: theme,
          home: OnboardingPage(onFinished: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final (name, theme) in [
    ('dark', AppThemes.dark),
    ('light', AppThemes.light),
  ]) {
    for (final step in OnboardingStep.values) {
      testWidgets('$name, ${step.name}: accessibility guidelines', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();

        await pump(tester, step, theme);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });

      testWidgets('$name, ${step.name}: 320 dp at 3x fits', (tester) async {
        await pump(tester, step, theme, size: const Size(320, 568), scale: 3);

        expect(tester.takeException(), isNull);
      });
    }
  }
}
