import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/pipeline/obstacle_pipeline.dart';
import '../../domain/services/sensor_fusion_evaluator.dart';
import 'device_providers.dart';
import 'vision_providers.dart';

/// Başlatma (`start()`) uygulama açılışındaki bir kontrolcünün işidir; provider
/// yalnızca bağımlılıkları bağlar ve kapatmayı bilir.
final obstaclePipelineProvider = Provider<ObstaclePipeline>((ref) {
  final pipeline = ObstaclePipeline(
    frames: ref.watch(frameSourceProvider),
    sensors: ref.watch(distanceSensorProvider),
    detector: ref.watch(objectDetectorProvider),
    evaluator: SensorFusionEvaluator(
      config: ref.watch(detectionPolicyProvider).toFusionConfig(),
    ),
  );

  ref.onDispose(pipeline.stop);

  return pipeline;
});
