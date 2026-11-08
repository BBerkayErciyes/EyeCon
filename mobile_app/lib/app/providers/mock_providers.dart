import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/mocks/frame_image_source.dart';
import '../../data/mocks/mock_device_ports.dart';
import '../../data/mocks/scenario.dart';
import '../../data/mocks/scenario_engine.dart';
import '../../data/mocks/scenarios.dart';
import '../../domain/ports/device_ports.dart';
import 'mode_providers.dart';

final frameImageSourceProvider = Provider<FrameImageSource>(
  (ref) => AssetFrameImageSource(),
);

final Provider<ScenarioEngine>
scenarioEngineProvider = Provider<ScenarioEngine>((ref) {
  final engine = ScenarioEngine(
    images: ref.watch(frameImageSourceProvider),
    // Kare akışı etkin moda uyar; okuma tick anında yapılır (döngüsel bağımlılık yok).
    modeProvider: () => ref.read(modePortProvider).state.effective,
  );

  ref.onDispose(engine.dispose);

  return engine;
});

final selectedScenarioProvider = StateProvider<Scenario>(
  (ref) => Scenarios.approachingLeft,
);

final mockHapticDriverProvider = Provider<MockHapticDriver>((ref) {
  final driver = MockHapticDriver();

  ref.onDispose(driver.dispose);

  return driver;
});

final mockDeviceConnectionProvider = Provider<MockDeviceConnection>((ref) {
  final connection = MockDeviceConnection();

  // Senaryodaki bağlantı kopma/dönme olayları.
  final subscription = ref
      .watch(scenarioEngineProvider)
      .connection
      .listen(
        (connected) => connection.simulate(
          connected
              ? DeviceConnectionState.connected
              : DeviceConnectionState.listening,
        ),
      );

  ref.onDispose(() {
    subscription.cancel();
    connection.dispose();
  });

  return connection;
});
