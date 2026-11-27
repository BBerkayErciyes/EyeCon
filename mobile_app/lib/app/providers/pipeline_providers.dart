import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/pipeline/obstacle_pipeline.dart';
import '../../domain/services/image_distance_estimator.dart';
import '../../domain/services/sensor_fusion_evaluator.dart';
import '../app_environment.dart';
import 'device_providers.dart';
import 'vision_providers.dart';

/// Başlatma (`start()`) uygulama açılışındaki bir kontrolcünün işidir; provider
/// yalnızca bağımlılıkları bağlar ve kapatmayı bilir.
final obstaclePipelineProvider = Provider<ObstaclePipeline>((ref) {
  final pipeline = ObstaclePipeline(
    frames: ref.watch(frameSourceProvider),
    sensors: ref.watch(distanceSensorProvider),
    detector: ref.watch(streamDetectorProvider),
    // Debug builds: one received/analyzed/dropped line every ~5 s.
    statsLog: kDebugMode ? debugPrint : null,
    evaluator: SensorFusionEvaluator(
      config: ref.watch(activePolicyProvider).toFusionConfig(),
      // Glasses without ToF: a frame-only obstacle gets an approximate band. The phone
      // environment already feeds box-derived readings, so it does not use this.
      imageDistance: ref.watch(appEnvironmentProvider) == AppEnvironment.device
          ? const ImageDistanceEstimator()
          : null,
    ),
  );

  ref.onDispose(pipeline.stop);

  return pipeline;
});
