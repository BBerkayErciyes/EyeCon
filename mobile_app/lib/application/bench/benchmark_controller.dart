import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/bench_providers.dart';
import '../../app/providers/metrics_providers.dart';
import '../../app/providers/vision_providers.dart';
import '../../domain/entities/model_profile.dart';
import '../../domain/services/detection_policy.dart';
import 'model_benchmark.dart';
import 'model_comparison.dart';

/// Kameradan benchmark karesi alan kaynak (gerçek: `camera` paketi).
abstract class BenchCamera {
  Future<void> open();

  Future<BenchFrame> next();

  Future<void> close();
}

class BenchState {
  final bool running;

  /// Son çalıştırmanın `[BENCH]`/`[COMPARE]` satırları (ekranda gösterilir).
  final List<String> lines;

  /// Karşılaştırmada kullanılan kare (küçük resim için); yoksa null.
  final Uint8List? compareFrame;

  const BenchState({
    this.running = false,
    this.lines = const [],
    this.compareFrame,
  });
}

/// Geliştirici panelindeki `[BENCH]` ve `[COMPARE]` eylemleri. Seçili model profili ve
/// kamera çözünürlüğü kullanılır. Asistan çalışırken (kamera ve model meşgul) panel bu
/// eylemleri kapalı tutar.
class BenchmarkController extends Notifier<BenchState> {
  static const int defaultFrames = 30;

  @override
  BenchState build() => const BenchState();

  void _log(String line) {
    ref.read(metricsLogProvider)(line);
    state = BenchState(
      running: true,
      lines: [...state.lines, line],
      compareFrame: state.compareFrame,
    );
  }

  /// Model-only: aynı sabit kare (bus 640x480) N kez; kamera etkisi yok.
  Future<void> runModel({int frames = defaultFrames}) {
    return _run(
      title: 'model (sabit kare)',
      frames: frames,
      useCamera: false,
      all: false,
    );
  }

  /// Kamera: gerçek yakalama + normalize + model; çözünürlük etkisini ölçer.
  Future<void> runCamera({int frames = defaultFrames}) {
    return _run(title: 'kamera', frames: frames, useCamera: true, all: false);
  }

  /// Profil varsayılanları + `variants/` içindeki TÜM dosyalar sırayla (sabit kare).
  /// `benchReversedProvider` açıksa ters sırada; sıra her satırda yazılır.
  Future<void> runAllModels({int frames = defaultFrames}) {
    return _run(
      title: 'tüm modeller (sabit kare)',
      frames: frames,
      useCamera: false,
      all: true,
    );
  }

  Future<void> runAllModelsCamera({int frames = defaultFrames}) {
    return _run(
      title: 'tüm modeller (kamera)',
      frames: frames,
      useCamera: true,
      all: true,
    );
  }

  /// Ölçülecek dosyalar: profillerin varsayılan modelleri, sonra `variants/` (yinelenenler atılır).
  Future<List<BenchTarget>> targets() async {
    final policy = ref.read(detectionPolicyProvider);
    final paths = <String>[
      for (final profile in ModelProfile.values) policy.modelPathFor(profile),
    ];

    try {
      final variants = await ref.read(modelVariantSourceProvider).list();

      paths.addAll([for (final v in variants) v.assetPath]);
    } catch (_) {}

    final seen = <String>{};

    return [
      for (final path in paths)
        if (seen.add(path))
          BenchTarget(DetectionPolicy.modelNameOf(path), path),
    ];
  }

  Future<void> _run({
    required String title,
    required int frames,
    required bool useCamera,
    required bool all,
  }) async {
    if (state.running) return;

    state = const BenchState(running: true);

    final profile = ref.read(benchProfileProvider);
    final preset = ref.read(benchPresetProvider);
    final scaleEnabled = ref.read(confidenceScaleEnabledProvider);
    final policy = ref.read(detectionPolicyProvider);
    final camera = useCamera ? ref.read(benchCameraFactoryProvider)() : null;
    final label =
        '$title profil=${profile.name} '
        'çözünürlük=${camera == null ? '-' : preset.name}';
    final source = camera == null ? 'model' : 'kamera ${preset.name}';
    final reversed = all && ref.read(benchReversedProvider);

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
      var list = all
          ? await targets()
          : [
              BenchTarget(
                ref.read(activeModelNameProvider),
                ref.read(activeModelPathProvider),
              ),
            ];

      if (reversed) list = list.reversed.toList();

      final direction = reversed ? 'ters' : 'ileri';

      if (all) {
        _log(
          '[BENCH] sıra: $direction | ${list.length} model: '
          '${list.map((t) => t.name).join(' -> ')} | kare=$frames kaynak=$source',
        );
      }

      final started = Stopwatch()..start();
      final rows = <String>[];

      for (var i = 0; i < list.length; i++) {
        final target = list[i];
        final order = all
            ? '$direction ${i + 1}/${list.length} t+${started.elapsed.inSeconds}s'
            : 'tek';
        final scale = all
            ? policy.confidenceScaleFor(target.name, enabled: scaleEnabled)
            : ref.read(activeConfidenceScaleProvider);
        final detector = all
            ? ref.read(benchDetectorForPathProvider)(target.assetPath)
            : ref.read(benchDetectorFactoryProvider)();

        try {
          final metadata = await ref.read(modelMetadataReaderProvider)(
            target.assetPath,
          );
          final result =
              await ModelBenchmark(
                detector: detector,
                nextFrame: next,
                log: _log,
                rss: memory.rss,
                peakRss: memory.peak,
              ).run(
                label: label,
                modelName: target.name,
                inputSize: metadata?.inputLabel ?? 'bilinmiyor',
                source: source,
                confidenceScale: scale,
                frames: frames,
                order: order,
              );

          rows.add(result.summaryRow);
        } catch (error) {
          _log('[BENCH] HATA ($label, ${target.name}): $error');
        } finally {
          try {
            await detector.dispose();
          } catch (_) {}
        }
      }

      if (all && rows.isNotEmpty) {
        _log('[BENCH] dizi-özet başlık: ${BenchmarkResult.summaryHeader}');

        for (final row in rows) {
          _log('[BENCH] dizi-özet: $row');
        }
      }
    } catch (error) {
      _log('[BENCH] HATA ($label): $error');
    } finally {
      try {
        await camera?.close();
      } catch (_) {}

      state = BenchState(lines: state.lines);
    }
  }

  /// Aynı kareyi (kameradan bir kare ya da sabit kare) profil varsayılanları + tüm
  /// `variants/` dosyalarından sırayla geçirir; model başına tespit listesi, çıkarım
  /// süresi ve sınıf x model tablosu `[COMPARE]` satırları olarak yazılır.
  Future<void> compareAll({bool useCamera = true}) async {
    if (state.running) return;

    state = const BenchState(running: true);

    final preset = ref.read(benchPresetProvider);
    final camera = useCamera ? ref.read(benchCameraFactoryProvider)() : null;

    try {
      Uint8List jpeg;
      String frameLabel;

      if (camera == null) {
        jpeg = await ref.read(benchAssetFrameProvider)();
        frameLabel =
            'kare=sabit (bus 640x480) ${(jpeg.length / 1024).toStringAsFixed(0)} KB';
      } else {
        await camera.open();

        // İlk kare otomatik pozlama oturmadan gelebilir; ikincisi kullanılır.
        await camera.next();

        final frame = await camera.next();

        jpeg = frame.jpeg;
        frameLabel =
            'kare=kamera ${preset.name} '
            '${frame.width > 0 ? '${frame.width}x${frame.height} ' : ''}'
            '${(jpeg.length / 1024).toStringAsFixed(0)} KB';
      }

      state = BenchState(running: true, lines: state.lines, compareFrame: jpeg);

      await ModelComparison(
        detectorFor: ref.read(benchDetectorForPathProvider),
        log: _log,
      ).run(jpeg: jpeg, frameLabel: frameLabel, targets: await targets());
    } catch (error) {
      _log('[COMPARE] HATA: $error');
    } finally {
      try {
        await camera?.close();
      } catch (_) {}

      state = BenchState(lines: state.lines, compareFrame: state.compareFrame);
    }
  }
}

final benchmarkControllerProvider =
    NotifierProvider<BenchmarkController, BenchState>(BenchmarkController.new);

/// Profil adı (arayüz etiketi için).
String profileName(ModelProfile profile) => profile.name;
