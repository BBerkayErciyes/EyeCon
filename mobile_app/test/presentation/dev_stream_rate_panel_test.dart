import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/application/device/stream_rate_controller.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/thermal_level.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/presentation/widgets/dev/dev_stream_rate_panel.dart';

import '../support/test_container.dart';

class _Settings extends UserSettingsController {
  final bool developerMode;

  _Settings({required this.developerMode});

  @override
  UserSettings build() => UserSettings(developerMode: developerMode);
}

class _Status extends DeviceStatusController {
  @override
  DeviceStatusState build() => const DeviceStatusState(
    link: DeviceConnectionState.connected,
    chipTempC: 72,
    thermalLevel: ThermalLevel.warming,
    stream: DeviceStreamState(active: true, fpsMax: 5, jpegQuality: 12),
  );
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required AppEnvironment env,
  required bool developerMode,
}) async {
  final container = makeContainer(
    overrides: [
      appEnvironmentProvider.overrideWithValue(env),
      userSettingsControllerProvider.overrideWith(
        () => _Settings(developerMode: developerMode),
      ),
      deviceStatusControllerProvider.overrideWith(_Status.new),
    ],
  );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: DevStreamRatePanel()),
        ),
      ),
    ),
  );

  return container;
}

void main() {
  testWidgets('hidden without developer mode or outside device', (
    tester,
  ) async {
    await _pump(tester, env: AppEnvironment.device, developerMode: false);
    expect(find.text('Akış hızı'), findsNothing);

    await _pump(tester, env: AppEnvironment.mock, developerMode: true);
    expect(find.text('Akış hızı'), findsNothing);

    await _pump(tester, env: AppEnvironment.phone, developerMode: true);
    expect(find.text('Akış hızı'), findsNothing);
  });

  testWidgets('device + developer mode: requested vs used, level, selector', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      env: AppEnvironment.device,
      developerMode: true,
    );

    expect(find.text('Akış hızı'), findsOneWidget);
    expect(
      find.text('İstenen: 15 fps / Gözlüğün kullandığı: 5 fps'),
      findsOneWidget,
    );
    expect(
      find.text('Isı seviyesi: WARMING (en çok 5 fps), çip 72 °C'),
      findsOneWidget,
    );

    await tester.tap(find.text('10 fps'));
    await tester.pump();

    expect(container.read(requestedStreamFpsProvider), 10);
    expect(find.textContaining('İstenen: 10 fps'), findsOneWidget);
    expect(find.bySemanticsLabel('Akış hızı. Seçili: 10 fps.'), findsOneWidget);
  });

  test('pure texts', () {
    expect(
      describeStreamRate(requested: 15, used: null),
      'İstenen: 15 fps / Gözlüğün kullandığı: bilinmiyor',
    );
    expect(
      describeDevThermal(level: null, chipTempC: 50),
      'Isı seviyesi: bilinmiyor (STATUS uzantısı yok)',
    );
    expect(
      describeDevThermal(level: ThermalLevel.hot, chipTempC: 76),
      'Isı seviyesi: HOT (koruma modu, kamera kapalı), çip 76 °C',
    );
  });
}
