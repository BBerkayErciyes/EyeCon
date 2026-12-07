import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/presentation/widgets/mode_selector.dart';

import '../support/test_container.dart';

void main() {
  testWidgets('a mode chosen before Start is saved and survives Start', (
    tester,
  ) async {
    final repository = InMemorySettingsRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: withFakeTts([
          settingsRepositoryProvider.overrideWithValue(repository),
        ]),
        child: const MaterialApp(home: Scaffold(body: ModeSelector())),
      ),
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ModeSelector)),
    );

    await tester.tap(find.text('Tam'));
    await tester.pumpAndSettle();

    expect((await repository.load()).lastUserMode, OperatingMode.full);
    expect(
      container.read(userSettingsControllerProvider).lastUserMode,
      OperatingMode.full,
    );

    // What "Başlat" does: the observer restores the saved mode.
    await container.read(modeObserverProvider).start();
    await tester.pumpAndSettle();

    expect(container.read(modePortProvider).state.userMode, OperatingMode.full);
    await container.read(modeObserverProvider).stop();
  });
}
