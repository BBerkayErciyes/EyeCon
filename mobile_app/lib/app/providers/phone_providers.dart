import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/settings/user_settings_controller.dart';
import '../../data/phone/local_device_connection.dart';
import '../../data/phone/phone_camera_adapter.dart';
import '../../data/phone/phone_haptic_adapter.dart';
import '../../data/phone/vision_distance_estimator.dart';
import '../../domain/entities/detection.dart';
import '../../domain/ports/device_ports.dart';
import '../app_environment.dart';

/// Hem kare kaynağı (`FrameSourcePort`) hem de yakalama döngüsünü başlatan
/// sinyal kaynağıdır (`SignalSourcePort`); tek örnek paylaşılır.
final phoneCameraAdapterProvider = Provider<PhoneCameraAdapter>((ref) {
  // Çözünürlük ayarı (geliştirici paneli) değişince yeni adaptör kurulur; panel
  // yalnızca asistan çalışmıyorken değişikliğe izin verir.
  final preset = ref.watch(
    userSettingsControllerProvider.select((settings) => settings.capturePreset),
  );
  final adapter = PhoneCameraAdapter(
    driver: CameraPackageDriver(preset: resolutionFor(preset)),
    log: debugPrint,
  );

  ref.onDispose(adapter.dispose);

  return adapter;
});

final phoneHapticAdapterProvider = Provider<PhoneHapticAdapter>(
  (ref) => PhoneHapticAdapter(),
);

final localDeviceConnectionProvider = Provider<DeviceConnectionPort>(
  (ref) => LocalDeviceConnection(),
);

/// Canlı kamera önizlemesi için denetleyici; yalnızca telefon modunda vardır
/// (diğer ortamlarda null). Kamera kapalıyken değeri null olur.
final cameraPreviewProvider = Provider<ValueListenable<CameraController?>?>((
  ref,
) {
  if (ref.watch(appEnvironmentProvider) != AppEnvironment.phone) return null;

  return ref.watch(phoneCameraAdapterProvider).previewController;
});

/// Bir tespitin kutusundan kaba mesafe (mm). Gerçek sensör olmayan telefon
/// modunda tahmin yapar; diğer ortamlarda mesafe tahmini yoktur (null).
final detectionDistanceProvider = Provider<int? Function(Detection detection)>((
  ref,
) {
  if (ref.watch(appEnvironmentProvider) != AppEnvironment.phone) {
    return (detection) => null;
  }

  return const BoxDistanceModel().estimateMm;
});
