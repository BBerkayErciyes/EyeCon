import 'dart:io' show ProcessInfo;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/bench/benchmark_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../data/phone/camera_bench_source.dart';
import '../../data/vision/vision_model_manager.dart';
import '../../domain/entities/model_profile.dart';
import '../../domain/ports/object_detector_port.dart';
import 'metrics_providers.dart';
import 'vision_providers.dart';

/// Benchmark için ayrı model örneği (asistanın modelini paylaşmaz). `[MODEL]` satırı
/// günlüğe yazılır.
final benchDetectorFactoryProvider = Provider<ObjectDetectorPort Function()>(
  (ref) =>
      () => VisionModelManager(
        config: ref.read(visionConfigProvider),
        log: ref.read(metricsLogProvider),
      ),
);

/// Verilen model dosyası için ayrı örnek (çoklu model ölçümü ve karşılaştırma).
final benchDetectorForPathProvider =
    Provider<ObjectDetectorPort Function(String assetPath)>(
      (ref) =>
          (assetPath) => VisionModelManager(
            config: ref
                .read(visionConfigProvider)
                .withModelPath(
                  assetPath,
                  iosProfileModelPath: ref
                      .read(detectionPolicyProvider)
                      .iosModelPathFor(assetPath),
                ),
            log: ref.read(metricsLogProvider),
          ),
    );

/// Çoklu model ölçümünü TERS sırada çalıştır (ısınma/termal kısıtlama etkisini görmek için).
/// Oturumluk; kaydedilmez.
final benchReversedProvider = StateProvider<bool>((ref) => false);

final benchProfileProvider = Provider<ModelProfile>(
  (ref) => ref.read(modelProfileProvider),
);

final benchPresetProvider = Provider<CapturePreset>(
  (ref) => ref.read(userSettingsControllerProvider).capturePreset,
);

final benchCameraFactoryProvider = Provider<BenchCamera Function()>(
  (ref) =>
      () => CameraBenchSource(ref.read(benchPresetProvider)),
);

/// Model-only ölçümde kullanılan sabit kare.
final benchAssetFrameProvider = Provider<Future<Uint8List> Function()>(
  (ref) => () async {
    final data = await rootBundle.load('assets/benchmark/bus_640x480.jpg');

    return data.buffer.asUint8List();
  },
);

/// Süreç belleği (Android'de de çalışır); okunamazsa null.
final benchMemoryProvider =
    Provider<({int? Function() rss, int? Function() peak})>(
      (ref) => (
        rss: () {
          try {
            return ProcessInfo.currentRss;
          } catch (_) {
            return null;
          }
        },
        peak: () {
          try {
            return ProcessInfo.maxRss;
          } catch (_) {
            return null;
          }
        },
      ),
    );
