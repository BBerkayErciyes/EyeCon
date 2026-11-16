import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/bench_providers.dart';
import '../../app/providers/metrics_providers.dart';
import '../../app/providers/vision_providers.dart';
import 'model_bench_runner.dart';
import 'model_comparison.dart' show BenchTarget;

class ModelBenchState {
  /// The captured frame. Memory only, never written to disk; the screen shows
  /// just [frameSummary].
  final Uint8List? frame;
  final String? frameSummary;

  final bool capturing;
  final bool running;
  final bool cancelling;

  final int done;
  final int total;
  final String progressLabel;

  final List<ModelBenchRow> rows;

  /// User-visible one-line problem (Turkish); null when fine.
  final String? message;

  const ModelBenchState({
    this.frame,
    this.frameSummary,
    this.capturing = false,
    this.running = false,
    this.cancelling = false,
    this.done = 0,
    this.total = 0,
    this.progressLabel = '',
    this.rows = const [],
    this.message,
  });

  bool get busy => capturing || running;

  ModelBenchState copyWith({
    Uint8List? frame,
    String? frameSummary,
    bool? capturing,
    bool? running,
    bool? cancelling,
    int? done,
    int? total,
    String? progressLabel,
    List<ModelBenchRow>? rows,
    String? message,
    bool clearMessage = false,
  }) {
    return ModelBenchState(
      frame: frame ?? this.frame,
      frameSummary: frameSummary ?? this.frameSummary,
      capturing: capturing ?? this.capturing,
      running: running ?? this.running,
      cancelling: cancelling ?? this.cancelling,
      done: done ?? this.done,
      total: total ?? this.total,
      progressLabel: progressLabel ?? this.progressLabel,
      rows: rows ?? this.rows,
      message: clearMessage ? null : (message ?? this.message),
    );
  }
}

/// Developer panel "Model ölçümü": capture ONE frame with the existing bench
/// camera path, then run [ModelBenchRunner] over every variant file found in
/// the package (forward, then reverse). Thresholds are the production ones:
/// the detectors come from `benchDetectorForPathProvider`, which uses the
/// production `VisionConfig` (model confidence, IoU, max detections).
class ModelBenchController extends Notifier<ModelBenchState> {
  bool _cancel = false;

  @override
  ModelBenchState build() => const ModelBenchState();

  /// Captures one upright frame (the second one: the first can arrive before
  /// auto exposure settles). Replaces the previous frame and results.
  Future<void> captureFrame() async {
    if (state.busy) return;

    state = ModelBenchState(
      frame: state.frame,
      frameSummary: state.frameSummary,
      capturing: true,
    );

    final camera = ref.read(benchCameraFactoryProvider)();

    try {
      await camera.open();
      await camera.next();

      final frame = await camera.next();
      final size = frame.width > 0 ? '${frame.width}x${frame.height}' : '?';

      state = ModelBenchState(
        frame: frame.jpeg,
        frameSummary: 'Kare: $size, ${(frame.jpeg.length / 1024).round()} KB',
      );
      ref.read(metricsLogProvider)('[MODEL-BENCH] kare yakalandı boyut=$size');
    } catch (_) {
      state = ModelBenchState(
        frame: state.frame,
        frameSummary: state.frameSummary,
        message:
            'Kare yakalanamadı. Kamera izni ve asistanın durduğunu '
            'kontrol edin.',
      );
      ref.read(metricsLogProvider)('[MODEL-BENCH] kare yakalanamadı');
    } finally {
      try {
        await camera.close();
      } catch (_) {}
    }
  }

  /// The variant files that really are in the package, in listing order.
  Future<List<BenchTarget>> targets() async {
    final variants = await ref.read(modelVariantSourceProvider).list();

    return [for (final v in variants) BenchTarget(v.name, v.assetPath)];
  }

  Future<void> measure() async {
    final jpeg = state.frame;

    if (state.busy || jpeg == null) return;

    _cancel = false;
    state = state.copyWith(
      running: true,
      cancelling: false,
      rows: const [],
      done: 0,
      total: 0,
      progressLabel: 'hazırlanıyor',
      clearMessage: true,
    );

    try {
      final list = await targets();

      if (list.isEmpty) {
        state = state.copyWith(
          running: false,
          message: 'assets/models/variants/ içinde .tflite yok.',
        );

        return;
      }

      final rows = <ModelBenchRow>[];
      final runner = ModelBenchRunner(
        detectorFor: ref.read(benchDetectorForPathProvider),
        log: ref.read(metricsLogProvider),
      );

      await runner.run(
        jpeg: jpeg,
        targets: list,
        isCancelled: () => _cancel,
        onProgress: (done, total, label) => state = state.copyWith(
          done: done,
          total: total,
          progressLabel: label,
        ),
        onRow: (row) {
          rows.add(row);
          state = state.copyWith(rows: List.unmodifiable(rows));
        },
      );

      state = state.copyWith(
        running: false,
        cancelling: false,
        message: _cancel
            ? 'Ölçüm iptal edildi; tamamlanan satırlar duruyor.'
            : null,
        clearMessage: !_cancel,
      );
    } catch (_) {
      ref.read(metricsLogProvider)('[MODEL-BENCH] HATA');
      state = state.copyWith(
        running: false,
        cancelling: false,
        message: 'Ölçüm tamamlanamadı.',
      );
    }
  }

  /// Stops after the current inference; finished rows are kept.
  void cancel() {
    if (!state.running) return;

    _cancel = true;
    state = state.copyWith(cancelling: true);
  }
}

final modelBenchControllerProvider =
    NotifierProvider<ModelBenchController, ModelBenchState>(
      ModelBenchController.new,
    );
