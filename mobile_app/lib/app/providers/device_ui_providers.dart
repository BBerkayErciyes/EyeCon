import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/device/device_signal_source.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/operating_mode.dart';
import '../app_environment.dart';
import 'persistence_providers.dart';
import 'device_providers.dart';
import 'mode_providers.dart';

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

/// Debug builds only: show the latest glasses frame. `kDebugMode` is a compile-time constant,
/// so in release the preview code path is never built or subscribed.
final Provider<bool> framePreviewEnabledProvider = Provider<bool>(
  (ref) =>
      kDebugMode && ref.watch(appEnvironmentProvider) == AppEnvironment.device,
);

/// Raw frames from the glasses (no acknowledgement side effects).
final Provider<Stream<CameraFrame>> deviceFrameStreamProvider =
    Provider<Stream<CameraFrame>>(
      (ref) => ref.watch(webSocketClientLinkProvider).frames,
    );
