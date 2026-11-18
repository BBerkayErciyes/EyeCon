import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/background/background_permission_coordinator.dart';
import '../../data/phone/android_background_adapter.dart';
import '../../data/phone/camera_permission_adapter.dart';
import '../../data/phone/permission_settings_adapter.dart';
import '../../domain/ports/background_ports.dart';
import 'device_providers.dart';
import 'mode_providers.dart';
import 'persistence_providers.dart';
import 'speech_providers.dart';

/// Yalnızca gerçek Android'de; masaüstü testlerinde ve iOS'ta servis yoktur.
final backgroundAdapterProvider = Provider<Object>((ref) {
  return Platform.isAndroid
      ? AndroidBackgroundAdapter(
          glasses: () => ref.read(glassesEnvironmentProvider),
        )
      : const NoBackgroundSupport();
});

/// Pil kısıtlaması (Android); diğer platformlarda gerekmez.
final batteryOptimizationProvider = Provider<BatteryOptimizationPort>(
  (ref) => ref.watch(backgroundAdapterProvider) as BatteryOptimizationPort,
);

final cameraPermissionProvider = Provider<CameraPermissionPort>(
  (ref) => CameraPermissionAdapter(),
);

final permissionSettingsProvider = Provider<PermissionSettingsPort>(
  (ref) => Platform.isAndroid
      ? AndroidPermissionSettings()
      : const NoPermissionSettings(),
);

final backgroundServiceProvider = Provider<BackgroundServicePort>(
  (ref) => ref.watch(backgroundAdapterProvider) as BackgroundServicePort,
);

/// Platformda ön plan servisi var mı (yalnızca Android). Yoksa `start()`'ın
/// `false` dönmesi beklenen durumdur ve kullanıcıya uyarı verilmez.
final backgroundServiceSupportedProvider = Provider<bool>(
  (ref) => Platform.isAndroid,
);

final notificationPermissionProvider = Provider<NotificationPermissionPort>(
  (ref) => ref.watch(backgroundAdapterProvider) as NotificationPermissionPort,
);

final backgroundPermissionCoordinatorProvider =
    Provider<BackgroundPermissionCoordinator>((ref) {
      return BackgroundPermissionCoordinator(
        notifications: ref.watch(notificationPermissionProvider),
        call: ref.watch(emergencyCallPortProvider),
        permissionSettings: ref.watch(permissionSettingsProvider),
        settings: ref.watch(settingsRepositoryProvider),
        announcements: ref.watch(announcementQueueProvider),
      );
    });
