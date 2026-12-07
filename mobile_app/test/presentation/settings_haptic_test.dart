import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

/// Repository whose write waits until the test releases it.
class _SlowRepository extends InMemorySettingsRepository {
  Completer<void>? gate;

  @override
  Future<void> save(UserSettings settings) async {
    await gate?.future;
    await super.save(settings);
  }
}

Slider _hapticSlider(WidgetTester tester) => tester
    .widgetList<Slider>(find.byType(Slider))
    .singleWhere((s) => s.max == 100);

void main() {
  late _SlowRepository repository;
  late FakeHaptic haptic;
  late FakeTts tts;
  late ValueNotifier<bool> pageOpen;

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: withFakeTts([
          settingsRepositoryProvider.overrideWithValue(repository),
          hapticProvider.overrideWithValue(haptic),
          ttsProvider.overrideWithValue(tts),
        ]),
        child: MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: pageOpen,
            builder: (context, shown, _) =>
                shown ? const SettingsPage() : const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    repository = _SlowRepository();
    haptic = FakeHaptic();
    tts = FakeTts();
    pageOpen = ValueNotifier<bool>(true);
  });

  testWidgets('releasing the slider saves and plays a sample at that level', (
    tester,
  ) async {
    await open(tester);

    _hapticSlider(tester).onChangeEnd!(10);
    await tester.pumpAndSettle();

    expect((await repository.load()).hapticIntensity, 10);
    expect(haptic.sent.single.intensity, 128);
  });

  testWidgets('a sample that cannot be sent is said out loud', (tester) async {
    haptic.connected = false;
    await open(tester);

    _hapticSlider(tester).onChangeEnd!(50);
    await tester.pumpAndSettle();

    expect((await repository.load()).hapticIntensity, 50);
    expect(tts.spoken, contains(UserSettingsController.hapticFailedMessage));
  });

  testWidgets('leaving the page while the write is pending does not throw', (
    tester,
  ) async {
    await open(tester);
    repository.gate = Completer<void>();

    _hapticSlider(tester).onChangeEnd!(30);
    await tester.pump();
    pageOpen.value = false;
    await tester.pump();
    repository.gate!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('the hint is read with the slider', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);

    expect(
      tester
          .getSemantics(find.bySemanticsLabel(RegExp('^Titreşim şiddeti')))
          .hint,
      SettingsPage.hapticHint,
    );
    expect(find.text(SettingsPage.hapticHint), findsOneWidget);
    handle.dispose();
  });
}
