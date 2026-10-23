import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/device/device_link.dart';
import '../../data/device/device_signal_source.dart';
import '../../data/device/websocket_server.dart';
import '../../data/device/ws_device_ports.dart';
import '../../data/mocks/mock_device_ports.dart';
import '../../data/mocks/mock_signal_source.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/signal_source_port.dart';
import '../app_environment.dart';
import 'mock_providers.dart';
import 'phone_providers.dart';
import 'vision_providers.dart';

final webSocketServerProvider = Provider<WebSocketServer>((ref) {
  return WebSocketServer();
});

final deviceLinkProvider = Provider<DeviceLink>((ref) {
  final link = DeviceLink(ref.watch(webSocketServerProvider));

  ref.onDispose(link.stop);

  return link;
});

AppEnvironment _environment(Ref ref) => ref.watch(appEnvironmentProvider);

/// Ortama göre telefon kamerası, senaryo motoru ya da WebSocket sunucusu.
/// Başlatma/durdurma `AssistantController`'ın işidir.
final signalSourceProvider = Provider<SignalSourcePort>((ref) {
  switch (_environment(ref)) {
    case AppEnvironment.phone:
      return ref.watch(phoneCameraAdapterProvider);
    case AppEnvironment.mock:
      return MockSignalSource(
        ref.watch(scenarioEngineProvider),
        selected: () => ref.read(selectedScenarioProvider),
      );
    case AppEnvironment.device:
      return DeviceSignalSource(ref.watch(deviceLinkProvider));
  }
});

final deviceConnectionProvider = Provider<DeviceConnectionPort>((ref) {
  switch (_environment(ref)) {
    case AppEnvironment.phone:
      return ref.watch(localDeviceConnectionProvider);
    case AppEnvironment.mock:
      return ref.watch(mockDeviceConnectionProvider);
    case AppEnvironment.device:
      return WsDeviceConnection(ref.watch(deviceLinkProvider));
  }
});

final distanceSensorProvider = Provider<DistanceSensorPort>((ref) {
  switch (_environment(ref)) {
    case AppEnvironment.phone:
      return ref.watch(visionDistanceEstimatorProvider);
    case AppEnvironment.mock:
      return MockDistanceSensor(ref.watch(scenarioEngineProvider));
    case AppEnvironment.device:
      return WsDistanceSensor(ref.watch(deviceLinkProvider));
  }
});

final frameSourceProvider = Provider<FrameSourcePort>((ref) {
  switch (_environment(ref)) {
    case AppEnvironment.phone:
      return ref.watch(phoneCameraAdapterProvider);
    case AppEnvironment.mock:
      return MockFrameSource(ref.watch(scenarioEngineProvider));
    case AppEnvironment.device:
      return WsFrameSource(ref.watch(deviceLinkProvider));
  }
});

final hapticProvider = Provider<HapticPort>((ref) {
  switch (_environment(ref)) {
    case AppEnvironment.phone:
      return ref.watch(phoneHapticAdapterProvider);
    case AppEnvironment.mock:
      return ref.watch(mockHapticDriverProvider);
    case AppEnvironment.device:
      return WsHapticDriver(ref.watch(deviceLinkProvider));
  }
});
