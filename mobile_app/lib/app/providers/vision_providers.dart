import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/phone/vision_distance_estimator.dart';
import '../../data/vision/policy_detector.dart';
import '../../data/vision/vision_config.dart';
import '../../domain/services/detection_policy.dart';
import '../../data/vision/vision_model_manager.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/entities/model_profile.dart';
import '../../domain/ports/object_detector_port.dart';
import '../app_environment.dart';

/// Engel eşikleri ve sınıf listeleri. `main()` `assets/config/detection_policy.json`
/// ile geçersiz kılar; testlerde varsayılan kullanılır.
final detectionPolicyProvider = Provider<DetectionPolicy>(
  (ref) => DetectionPolicy.defaults,
);

/// Seçili model profili (ayarlarda kalıcı; geliştirici panelinden değiştirilir).
final modelProfileProvider = Provider<ModelProfile>(
  (ref) => ref.watch(
    userSettingsControllerProvider.select((settings) => settings.modelProfile),
  ),
);

/// Seçili profilin eşik geçersiz kılmaları uygulanmış politika.
final activePolicyProvider = Provider<DetectionPolicy>(
  (ref) => ref
      .watch(detectionPolicyProvider)
      .forProfile(ref.watch(modelProfileProvider)),
);

/// Geliştirici anahtarı "Tüm tespitleri göster": ham adayların hepsini çizer.
/// Kalıcı değildir; uygulama açılışında her zaman kapalıdır.
final showAllDetectionsProvider = StateProvider<bool>((ref) => false);

final visionConfigProvider = Provider<VisionConfig>(
  (ref) => VisionConfig.fromPolicy(
    ref.watch(detectionPolicyProvider),
    ref.watch(modelProfileProvider),
  ),
);

/// Ham YOLO dedektörü. Sahibi `visionDistanceEstimatorProvider` (phone) ya da
/// `objectDetectorProvider` (diğer ortamlar) olduğundan kapatmayı onlar yapar.
final _rawDetectorProvider = Provider<ObjectDetectorPort>(
  (ref) => PolicyDetector(
    VisionModelManager(config: ref.watch(visionConfigProvider)),
    ref.watch(activePolicyProvider),
    // Gerçek ToF olmayan telefon modunda Danger bandı kutudan tahmin edilir;
    // gözlükte Danger zaten ToF'tan gelir (füzyon, sınıf doğrulamasından bağımsız).
    distanceMm: ref.watch(appEnvironmentProvider) == AppEnvironment.phone
        ? const BoxDistanceModel().estimateMm
        : null,
  ),
);

/// Phone-Only modda dedektörü sarar ve tespitlerden sol/sağ mesafe okuması
/// üretir. Hem dedektör hem mesafe sensörü olarak aynı örnek kullanılır.
final visionDistanceEstimatorProvider =
    Provider<VisionBasedDistanceEstimator>((ref) {
  final estimator =
      VisionBasedDistanceEstimator(inner: ref.watch(_rawDetectorProvider));

  ref.onDispose(estimator.dispose);

  return estimator;
});

final objectDetectorProvider = Provider<ObjectDetectorPort>((ref) {
  if (ref.watch(appEnvironmentProvider) == AppEnvironment.phone) {
    return ref.watch(visionDistanceEstimatorProvider);
  }

  final detector = ref.watch(_rawDetectorProvider);

  ref.onDispose(detector.dispose);

  return detector;
});
