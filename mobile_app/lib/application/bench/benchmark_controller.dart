import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/bench_providers.dart';
import '../../app/providers/metrics_providers.dart';
import '../../app/providers/vision_providers.dart';
import '../../domain/entities/model_profile.dart';
import '../../domain/ports/object_detector_port.dart';
import 'model_benchmark.dart';

/// Kameradan benchmark karesi alan kaynak (gerçek: `camera` paketi).
abstract class BenchCamera {
  Future<void> open();

  Future<BenchFrame> next();

  Future<void> close();
}

class BenchState {
  final bool running;

  /// Son çalıştırmanın `[BENCH]` satırları (ekranda gösterilir).
  final List<String> lines;

  const BenchState({this.running = false, this.lines = const []});
}

/// Geliştirici panelindeki `[BENCH]` eylemleri. Seçili model profili ve kamera
/// çözünürlüğü kullanılır. Asistan çalışırken (kamera ve model meşgul) panel
/// bu eylemleri kapalı tutar.
class BenchmarkController extends Notifier<BenchState> {
  static const int defaultFrames = 30;

  @override
  BenchState build() => const BenchState();

  void _log(String line) {
    ref.read(metricsLogProvider)(line);
    state = BenchState(running: true, lines: [...state.lines, line]);
  }

  /// Model-only: aynı sabit kare (bus 640x480) N kez; kamera etkisi yok.
  Future<void> runModel({int frames = defaultFrames}) {
    return _run(
      title: 'model (sabit kare)',
      frames: frames,
      camera: null,
    );
  }

  /// Kamera: gerçek yakalama + normalize + model; çözünürlük etkisini ölçer.
  Future<void> runCamera({int frames = defaultFrames}) {
    return _run(
      title: 'kamera',
      frames: frames,
      camera: ref.read(benchCameraFactoryProvider)(),
    );
  }

  Future<void> _run({
    required String title,
    required int frames,
    required BenchCamera? camera,
  }) async {
    if (state.running) return;

    state = const BenchState(running: true);

    final profile = ref.read(benchProfileProvider);
    final preset = ref.read(benchPresetProvider);
    final modelName = ref.read(activeModelNameProvider);
    final modelPath = ref.read(activeModelPathProvider);
    final scale = ref.read(activeConfidenceScaleProvider);
    final ObjectDetectorPort detector = ref.read(benchDetectorFactoryProvider)();
    final label = '$title profil=${profile.name} '
        'çözünürlük=${camera == null ? '-' : preset.name}';
    final source = camera == null ? 'model' : 'kamera ${preset.name}';

    try {
      Future<BenchFrame> Function() next;

      if (camera == null) {
        final bytes = await ref.read(benchAssetFrameProvider)();

        next = () async => BenchFrame(bytes);
      } else {
        await camera.open();
        next = camera.next;
      }

      final memory = ref.read(benchMemoryProvider);
      final metadata = await ref.read(modelMetadataReaderProvider)(modelPath);

      await ModelBenchmark(
        detector: detector,
        nextFrame: next,
        log: _log,
        rss: memory.rss,
        peakRss: memory.peak,
      ).run(
        label: label,
        modelName: modelName,
        inputSize: metadata?.inputLabel ?? 'bilinmiyor',
        source: source,
        confidenceScale: scale,
        frames: frames,
      );
    } catch (error) {
      _log('[BENCH] HATA ($label): $error');
    } finally {
      try {
        await camera?.close();
      } catch (_) {}

      try {
        await detector.dispose();
      } catch (_) {}

      state = BenchState(lines: state.lines);
    }
  }
}

final benchmarkControllerProvider =
    NotifierProvider<BenchmarkController, BenchState>(BenchmarkController.new);

/// Profil adı (arayüz etiketi için).
String profileName(ModelProfile profile) => profile.name;
