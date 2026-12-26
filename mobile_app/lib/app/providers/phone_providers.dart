import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/settings/user_settings_controller.dart';
import '../../data/phone/local_device_connection.dart';
import '../../data/phone/phone_camera_adapter.dart';
import '../../data/phone/phone_haptic_adapter.dart';
import '../../data/phone/vision_distance_estimator.dart';
import '../../domain/entities/detection.dart';
import '../../domain/entities/failure.dart';
import '../../domain/ports/dev_camera_port.dart';
import '../../domain/ports/device_ports.dart';
import '../app_environment.dart';
import 'resilience_providers.dart';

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
    // The camera stopped delivering frames: one sentence, one "working again".
    onStalled: () => ref
        .read(failureReporterProvider)
        .report(FailureComponent.camera, FailureKind.componentUnavailable),
    onRecovered: () =>
        ref.read(failureReporterProvider).recovered(FailureComponent.camera),
  );

  ref.onDispose(adapter.dispose);

  return adapter;
});

/// Capture gap of the developer screen's phone-camera YOLO test: at most four frames per
/// second, and only one frame in flight (the next capture waits for its acknowledgement).
const Duration kDevPhoneFramePeriod = Duration(milliseconds: 250);

/// The developer screen's own phone camera (isolated YOLO test, no assistant). A separate
/// [PhoneCameraAdapter] so a stall is never reported (or spoken) as an assistant failure. Never
/// opened while [sharedPhoneCameraBusyProvider] is true; closed when the screen, the source or
/// the app's foreground is left (autoDispose + `DevPhoneVisionController`).
final devPhoneCameraProvider = Provider.autoDispose<DevCameraPort>((ref) {
  final preset = ref.watch(
    userSettingsControllerProvider.select((settings) => settings.capturePreset),
  );
  final adapter = PhoneCameraAdapter(
    driver: CameraPackageDriver(preset: resolutionFor(preset)),
    framePeriod: kDevPhoneFramePeriod,
  );

  ref.onDispose(adapter.dispose);

  return adapter;
});

/// Whether the assistant's phone camera ([phoneCameraAdapterProvider]) has a session open.
/// Read only if that adapter already exists, so asking never creates it.
final sharedPhoneCameraBusyProvider = Provider<bool Function()>(
  (ref) =>
      () =>
          ref.exists(phoneCameraAdapterProvider) &&
          ref.read(phoneCameraAdapterProvider).isRunning,
);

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
