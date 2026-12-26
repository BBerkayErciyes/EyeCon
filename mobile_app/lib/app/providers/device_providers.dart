import 'dart:io' show Platform;

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        debugPrint,
        defaultTargetPlatform,
        kIsWeb,
        kReleaseMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/device/protocol_error_monitor.dart';
import '../../data/device/android_network_adapter.dart';
import '../../data/device/device_connection_config.dart';
import '../../data/device/device_signal_source.dart';
import '../../data/device/websocket_client_link.dart';
import '../../data/device/ws_channel.dart';
import '../../data/device/ws_device_ports.dart';
import '../../data/mocks/mock_device_network.dart';
import '../../data/mocks/mock_device_ports.dart';
import '../../data/mocks/mock_signal_source.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/ports/device_network_port.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/signal_source_port.dart';
import '../app_environment.dart';
import 'metrics_providers.dart';
import 'mock_providers.dart';
import 'mode_providers.dart';
import 'persistence_providers.dart';
import 'phone_providers.dart';
import 'vision_providers.dart';

/// Gerçek WebSocket bağlantısı; testlerde sahte bağlantıyla geçersiz kılınır.
final Provider<WsConnector> wsConnectorProvider = Provider<WsConnector>(
  (ref) => connectDartIoWebSocket,
);

/// `EYECON_DEVICE_URI` / `EYECON_NET` (yalnızca geliştirme; release'te yok sayılır).
/// Testlerde `overrideWithValue` ile açık değerler verilir.
final Provider<DeviceConnectionConfig> deviceConnectionConfigProvider =
    Provider<DeviceConnectionConfig>((ref) {
      final config = DeviceConnectionConfig.fromEnvironment(
        isRelease: kReleaseMode,
      );
      final warning = config.warning;

      if (warning != null) debugPrint(warning);

      return config;
    });

/// Protokol v2 istemcisi (gözlük = sunucu, varsayılan `ws://192.168.4.1:8765/ws`).
final Provider<WebSocketClientLink> webSocketClientLinkProvider =
    Provider<WebSocketClientLink>((ref) {
      final link = WebSocketClientLink(
        connector: ref.watch(wsConnectorProvider),
        uri: ref.watch(deviceConnectionConfigProvider).uri,
      );

      ref.onDispose(link.dispose);

      return link;
    });

/// Android'de `WifiNetworkSpecifier` + `bindProcessToNetwork`; diğer
/// platformlarda katılım yok (iOS'ta kullanıcı ağa Ayarlar'dan bağlanır).
/// Device mode only: protocol errors from the link go to the event log.
final Provider<ProtocolErrorMonitor?> protocolErrorMonitorProvider =
    Provider<ProtocolErrorMonitor?>((ref) {
      if (ref.watch(appEnvironmentProvider) != AppEnvironment.device) {
        return null;
      }

      final monitor = ProtocolErrorMonitor(
        errors: ref.watch(webSocketClientLinkProvider).protocolErrors,
        logger: ref.watch(eventLoggerProvider),
      );

      ref.onDispose(monitor.stop);

      return monitor;
    });

final Provider<DeviceNetworkPort> deviceNetworkPortProvider =
    Provider<DeviceNetworkPort>((ref) {
      if (_environment(ref) == AppEnvironment.mock) return MockDeviceNetwork();

      return Platform.isAndroid
          ? AndroidNetworkAdapter(
              log: ref.read(metricsLogProvider),
              useSuggestion:
                  ref.watch(deviceConnectionConfigProvider).experiment ==
                  DeviceNetExperiment.suggestion,
            )
          : PassthroughNetwork();
    });

/// Single source of truth for "real glasses are part of this run": true only in
/// the `device` environment. Failure sentences and the foreground notification
/// text both derive from this.
final Provider<bool> glassesEnvironmentProvider = Provider<bool>(
  (ref) => ref.watch(appEnvironmentProvider) == AppEnvironment.device,
);

/// True with real glasses on iOS: the app cannot join their Wi-Fi itself, so
/// the user has to do it in Settings (and allow the Local Network permission).
final Provider<bool> manualGlassesWifiJoinProvider = Provider<bool>(
  (ref) =>
      ref.watch(glassesEnvironmentProvider) &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS,
);

AppEnvironment _environment(Ref ref) => ref.watch(appEnvironmentProvider);

/// Ortama göre telefon kamerası, senaryo motoru ya da gözlük. Başlatma/durdurma
/// `AssistantController`'ın işidir.
final Provider<SignalSourcePort> signalSourceProvider =
    Provider<SignalSourcePort>((ref) {
      switch (_environment(ref)) {
        case AppEnvironment.phone:
          return ref.watch(phoneCameraAdapterProvider);
        case AppEnvironment.mock:
          return MockSignalSource(
            ref.watch(scenarioEngineProvider),
            selected: () => ref.read(selectedScenarioProvider),
          );
        case AppEnvironment.device:
          return DeviceSignalSource(
            link: ref.watch(webSocketClientLinkProvider),
            network: ref.watch(deviceNetworkPortProvider),
            store: ref.watch(pairedDeviceStoreProvider),
            skipNetwork: ref.watch(deviceConnectionConfigProvider).skipNetwork,
            keepNetworkRequest:
                ref.watch(deviceConnectionConfigProvider).experiment ==
                DeviceNetExperiment.keepRequest,
          );
      }
    });

final Provider<DeviceConnectionPort> deviceConnectionProvider =
    Provider<DeviceConnectionPort>((ref) {
      switch (_environment(ref)) {
        case AppEnvironment.phone:
          return ref.watch(localDeviceConnectionProvider);
        case AppEnvironment.mock:
          return ref.watch(mockDeviceConnectionProvider);
        case AppEnvironment.device:
          return WsDeviceConnection(ref.watch(webSocketClientLinkProvider));
      }
    });

final distanceSensorProvider = Provider<DistanceSensorPort>((ref) {
  switch (_environment(ref)) {
    case AppEnvironment.phone:
      return ref.watch(visionDistanceEstimatorProvider);
    case AppEnvironment.mock:
      return MockDistanceSensor(ref.watch(scenarioEngineProvider));
    case AppEnvironment.device:
      return WsDistanceSensor(ref.watch(webSocketClientLinkProvider));
  }
});

final Provider<FrameSourcePort> frameSourceProvider = Provider<FrameSourcePort>(
  (ref) {
    switch (_environment(ref)) {
      case AppEnvironment.phone:
        return ref.watch(phoneCameraAdapterProvider);
      case AppEnvironment.mock:
        return MockFrameSource(ref.watch(scenarioEngineProvider));
      case AppEnvironment.device:
        return WsFrameSource(
          ref.watch(webSocketClientLinkProvider),
          // Full modda FRAME_DONE gönderilmez; mod her karede güncel okunur.
          ackEnabled: () =>
              ref.read(modePortProvider).state.effective != OperatingMode.full,
        );
    }
  },
);

final hapticProvider = Provider<HapticPort>((ref) {
  switch (_environment(ref)) {
    case AppEnvironment.phone:
      return ref.watch(phoneHapticAdapterProvider);
    case AppEnvironment.mock:
      return ref.watch(mockHapticDriverProvider);
    case AppEnvironment.device:
      return WsHapticDriver(ref.watch(webSocketClientLinkProvider));
  }
});
