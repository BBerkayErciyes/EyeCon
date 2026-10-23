import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/phone/vision_distance_estimator.dart';
import '../../data/vision/vision_config.dart';
import '../../data/vision/vision_model_manager.dart';
import '../../domain/ports/object_detector_port.dart';
import '../app_environment.dart';

final visionConfigProvider = Provider<VisionConfig>(
  (ref) => const VisionConfig(),
);

/// Ham YOLO dedektörü. Sahibi `visionDistanceEstimatorProvider` (phone) ya da
/// `objectDetectorProvider` (diğer ortamlar) olduğundan kapatmayı onlar yapar.
final _rawDetectorProvider = Provider<ObjectDetectorPort>(
  (ref) => VisionModelManager(config: ref.watch(visionConfigProvider)),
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
