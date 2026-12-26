import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/device/device_signal_source.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/operating_mode.dart';
import '../app_environment.dart';
import '../../application/settings/user_settings_controller.dart';
import 'diagnostics_providers.dart';
import 'persistence_providers.dart';
import 'device_providers.dart';
import 'mode_providers.dart';
import 'ui_mode_provider.dart';

/// Mode as the glasses report it (MODE_STATE), device mode only. Emits nothing until the first
/// MODE_STATE of a connection arrives: the UI never shows an app-side guess.
final StreamProvider<ModeState> deviceModeStateProvider =
    StreamProvider<ModeState>((ref) {
      if (ref.watch(appEnvironmentProvider) != AppEnvironment.device) {
        return const Stream<ModeState>.empty();
      }

      return ref.watch(modePortProvider).states;
    });

/// SSID of the paired glasses (display only; never logged). Null when none is paired.
final FutureProvider<String?> pairedSsidProvider = FutureProvider<String?>((
  ref,
) async {
  final device = await ref.watch(pairedDeviceStoreProvider).active();

  return device?.ssid;
});

/// "Retry now" for a lost, blocked or network-failed connection; null outside device mode.
/// The device signal source re-joins the glasses' Wi-Fi first, then retries the WebSocket.
final Provider<void Function()?> deviceRetryProvider =
    Provider<void Function()?>((ref) {
      if (ref.watch(appEnvironmentProvider) != AppEnvironment.device) {
        return null;
      }

      final source = ref.watch(signalSourceProvider);

      if (source is DeviceSignalSource) return source.retry;

      return ref.watch(webSocketClientLinkProvider).retry;
    });

/// Consecutive failed Wi-Fi join attempts of the glasses (0 = recovered or stopped); null
/// outside device mode. Drives the voice guidance while the glasses cannot be reached.
final Provider<Stream<int>?> deviceJoinFailureStreakProvider =
    Provider<Stream<int>?>((ref) {
      if (ref.watch(appEnvironmentProvider) != AppEnvironment.device) {
        return null;
      }

      final source = ref.watch(signalSourceProvider);

      return source is DeviceSignalSource ? source.joinFailureStreak : null;
    });

/// Single gate for the latest-glasses-frame preview (device environment only):
/// - debug or profile build ([debugOrProfileBuildProvider], overridable in tests): on while the
///   developer screen is open, otherwise the developer switch (`UserSettings.framePreviewEnabled`);
/// - release build: off, unless the user explicitly turned developer mode on
///   (`UserSettings.developerMode`) AND the developer screen is open. The saved switch is ignored
///   in release, so the user face never shows frames.
/// Frames stay in memory only (never on disk or in a log); leaving the developer screen closes
/// the gate and the last-frame controller drops them.
final Provider<bool> framePreviewEnabledProvider = Provider<bool>((ref) {
  if (ref.watch(appEnvironmentProvider) != AppEnvironment.device) return false;

  final developerScreen = ref.watch(uiModeProvider) == UiMode.developer;

  if (!ref.watch(debugOrProfileBuildProvider)) {
    return developerScreen &&
        ref.watch(
          userSettingsControllerProvider.select((s) => s.developerMode),
        );
  }

  return developerScreen ||
      ref.watch(
        userSettingsControllerProvider.select((s) => s.framePreviewEnabled),
      );
});

/// Raw frames from the glasses (no acknowledgement side effects).
final Provider<Stream<CameraFrame>> deviceFrameStreamProvider =
    Provider<Stream<CameraFrame>>(
      (ref) => ref.watch(webSocketClientLinkProvider).frames,
    );
