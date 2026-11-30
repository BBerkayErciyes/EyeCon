import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/presentation/widgets/device_status_card.dart';

import '../support/semantics_stops.dart';

void main() {
  test('icon is Wi-Fi (connected) or Wi-Fi off, never Bluetooth', () {
    expect(
      describeDeviceStatus(
        const DeviceStatusState(link: DeviceConnectionState.connected),
      ).icon,
      Icons.wifi,
    );

    for (final link in [
      DeviceConnectionState.listening,
      DeviceConnectionState.incompatible,
      DeviceConnectionState.networkFailed,
    ]) {
      expect(
        describeDeviceStatus(DeviceStatusState(link: link)).icon,
        Icons.wifi_off,
        reason: link.name,
      );
    }
  });

  testWidgets(
    'card shows the Wi-Fi icon and the SSID, one screen reader stop',
    (tester) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
            pairedSsidProvider.overrideWith((ref) async => 'EyeCon-A1B2'),
          ],
          child: const MaterialApp(home: Scaffold(body: DeviceStatusCard())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.wifi_off), findsOneWidget);
      expect(find.byIcon(Icons.bluetooth_disabled), findsNothing);
      expect(find.text('Wi-Fi: EyeCon-A1B2'), findsOneWidget);

      final stops = screenReaderStops(tester);

      expect(stops, hasLength(1), reason: 'the card is a single stop');
      expect(stops.single, startsWith('Gözlük durumu.'));
      expect(stops.single, contains('Gözlük ağı: EyeCon-A1B2'));
      expect(stops.single.toLowerCase(), isNot(contains('parola')));

      handle.dispose();
    },
  );

  testWidgets('no paired glasses: no SSID line', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
          pairedSsidProvider.overrideWith((ref) async => null),
        ],
        child: const MaterialApp(home: Scaffold(body: DeviceStatusCard())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Wi-Fi:'), findsNothing);
  });
}
