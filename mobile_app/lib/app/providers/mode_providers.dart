import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/buttons/button_action_controller.dart';
import '../../application/mode/mode_observer.dart';
import '../../application/recognition/recognition_controller.dart';
import '../../application/sos/sos_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../../data/device/ws_device_ports.dart';
import '../../data/device/ws_mode_port.dart';
import '../../data/local/local_mode_port.dart';
import '../../data/local/no_device_events.dart';
import '../../data/mocks/mock_device_ports.dart';
import '../../data/mocks/mock_emergency_call.dart';
import '../../data/phone/dry_run_emergency_call.dart';
import '../../data/phone/emergency_call_adapters.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/emergency_call_port.dart';
import '../../domain/ports/mode_ports.dart';
import '../../domain/services/mode_controller.dart';
import '../../domain/entities/operating_mode.dart';
import '../app_environment.dart';
import 'device_providers.dart';
import 'diagnostics_providers.dart';
import 'mock_providers.dart';
import 'persistence_providers.dart';
import 'speech_providers.dart';
import 'ui_mode_provider.dart';
import 'vision_providers.dart';

final modeControllerProvider = Provider<ModeController>((ref) {
  final controller = ModeController();

  ref.onDispose(controller.dispose);

  return controller;
});

final mockDeviceEventsProvider = Provider<MockDeviceEvents>(
  (ref) => MockDeviceEvents(ref.watch(scenarioEngineProvider)),
);

/// Düğme/SOS olayları: mock'ta senaryodan, gerçek cihazda protokol v2
/// bağlantısından, telefon modunda yok.
final Provider<DeviceEventPort> deviceEventPortProvider =
    Provider<DeviceEventPort>((ref) {
      switch (ref.watch(appEnvironmentProvider)) {
        case AppEnvironment.mock:
          return ref.watch(mockDeviceEventsProvider);
        case AppEnvironment.device:
          return WsDeviceEvents(ref.watch(webSocketClientLinkProvider));
        case AppEnvironment.phone:
          return const NoDeviceEvents();
      }
    });

final Provider<DeviceStatusPort> deviceStatusPortProvider =
    Provider<DeviceStatusPort>((ref) {
      switch (ref.watch(appEnvironmentProvider)) {
        case AppEnvironment.mock:
          return MockDeviceStatus(ref.watch(scenarioEngineProvider));
        case AppEnvironment.device:
          return WsDeviceStatus(ref.watch(webSocketClientLinkProvider));
        case AppEnvironment.phone:
          return const NoDeviceStatus();
      }
    });

final Provider<StreamStatePort> streamStatePortProvider =
    Provider<StreamStatePort>((ref) {
      if (ref.watch(appEnvironmentProvider) == AppEnvironment.device) {
        return WsStreamState(ref.watch(webSocketClientLinkProvider));
      }

      return const NoStreamState();
    });

/// Yerel simülasyon (`phone`/`mock`); başlatma/durdurma `AssistantController`'ın işidir.
final Provider<LocalModePort> localModePortProvider = Provider<LocalModePort>((
  ref,
) {
  final port = LocalModePort(
    ref.watch(modeControllerProvider),
    status: ref.watch(deviceStatusPortProvider),
    connection: ref.watch(deviceConnectionProvider),
  );

  ref.onDispose(port.stop);

  return port;
});

/// Gerçek gözlükte mod yetkisi firmware'dedir; yalnızca `MODE_STATE` yansıtılır.
final Provider<WsModePort> wsModePortProvider = Provider<WsModePort>((ref) {
  final port = WsModePort(ref.watch(webSocketClientLinkProvider));

  ref.onDispose(port.stop);

  return port;
});

final Provider<ModePort> modePortProvider = Provider<ModePort>((ref) {
  return ref.watch(appEnvironmentProvider) == AppEnvironment.device
      ? ref.watch(wsModePortProvider)
      : ref.watch(localModePortProvider);
});

/// `EYECON_SOS_DRY_RUN=true` (debug/profile only): SOS never calls anybody.
final sosDryRunProvider = Provider<bool>((ref) {
  final enabled = sosDryRunEnabled(
    define: const bool.fromEnvironment('EYECON_SOS_DRY_RUN'),
    isRelease: kReleaseMode,
  );

  if (enabled) {
    debugPrint(
      'UYARI: SOS deneme modu açık (EYECON_SOS_DRY_RUN), arama yapılmaz.',
    );
  }

  return enabled;
});

final emergencyCallPortProvider = Provider<EmergencyCallPort>((ref) {
  if (ref.watch(sosDryRunProvider)) {
    return DryRunEmergencyCall(log: debugPrint);
  }

  // Mock ortamında gerçek arama yapılmaz; ekran kapalı elle testi için
  // `--dart-define=EYECON_REAL_CALL=true` ile platform adaptörü seçilir.
  const realCall = bool.fromEnvironment('EYECON_REAL_CALL');

  if (ref.watch(appEnvironmentProvider) == AppEnvironment.mock && !realCall) {
    return MockEmergencyCall();
  }

  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      return AndroidCallAdapter();
    case TargetPlatform.iOS:
      return IosCallAdapter();
    default:
      return const UnsupportedCallAdapter();
  }
});

final recognitionControllerProvider = Provider<RecognitionController>((ref) {
  return RecognitionController(
    frames: ref.watch(frameSourceProvider),
    detector: ref.watch(userDetectorProvider),
    announcements: ref.watch(announcementQueueProvider),
    repository: ref.watch(recognitionFeedProvider),
    policy: ref.watch(activePolicyProvider),
    mode: ref.watch(modePortProvider),
  );
});

/// True when the real glasses give no obstacle warning. Only the glasses environment: the
/// phone camera and the mock scenarios keep warning in Home.
bool glassesWarningOff(AppEnvironment environment, ModeState state) =>
    environment == AppEnvironment.device && state.obstacleWarningOff;

final modeObserverProvider = Provider<ModeObserver>((ref) {
  return ModeObserver(
    mode: ref.watch(modePortProvider),
    announcements: ref.watch(announcementQueueProvider),
    logger: ref.watch(eventLoggerProvider),
    settings: ref.watch(settingsRepositoryProvider),
    announceHomeOnConnect:
        ref.watch(appEnvironmentProvider) == AppEnvironment.device,
  );
});

final buttonActionControllerProvider = Provider<ButtonActionController>((ref) {
  return ButtonActionController(
    buttons: ref.watch(deviceEventPortProvider).buttons,
    mode: ref.watch(modePortProvider),
    announcements: ref.watch(announcementQueueProvider),
    logger: ref.watch(eventLoggerProvider),
    onRecognise: () => ref.read(recognitionControllerProvider).recognise(),
    onReadText: () => ref
        .read(textReadingControllerProvider.notifier)
        .readText(trigger: RecognitionTrigger.buttonDouble),
  );
});

/// Read-only SOS status for the home screen SOS card. Phone mode has no SOS
/// source, so it never leaves `idle` there.
final StreamProvider<SosStatus> sosStatusProvider = StreamProvider<SosStatus>(
  (ref) => ref.watch(sosControllerProvider).statuses,
);

final sosControllerProvider = Provider<SosController>((ref) {
  final device = ref.watch(deviceEventPortProvider);

  return SosController(
    events: device.sosEvents,
    device: device,
    call: ref.watch(emergencyCallPortProvider),
    settings: ref.watch(settingsRepositoryProvider),
    announcements: ref.watch(announcementQueueProvider),
    logger: ref.watch(eventLoggerProvider),
    mode: ref.watch(modePortProvider),
    connection: ref.watch(deviceConnectionProvider),
    dryRun: ref.watch(sosDryRunProvider),
    // Read at each new SOS (not watched): flipping the switch never rebuilds the controller.
    // Only while the Developer screen is the active face: User mode keeps the real SOS flow.
    devDryRun: () =>
        ref.read(debugOrProfileBuildProvider) &&
        ref.read(uiModeProvider) == UiMode.developer &&
        ref.read(devSosDryRunProvider),
  );
});
