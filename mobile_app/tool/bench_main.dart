// Headless on-device latency measurement entry point (NOT part of the app).
//
// Mirrors ModelBenchRunner (3 warm-up + 15 timed inferences per variant on one
// in-memory frame, same detector class and production VisionConfig) but keeps
// the raw samples so min/max can be reported. One pass in listing order per
// launch. Prints numbers only, tagged `BENCHOUT`, then exits.
//
// Build: flutter build apk --profile -t tool/bench_main.dart
import 'dart:io' show exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

import 'package:mobile_app/app/bootstrap.dart';
import 'package:mobile_app/core/metrics/latency_stats.dart';
import 'package:mobile_app/data/vision/asset_model_variants.dart';
import 'package:mobile_app/data/vision/vision_config.dart';
import 'package:mobile_app/data/vision/vision_model_manager.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';

const _warmup = 3;
const _measures = 15;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  const mode = kReleaseMode ? 'release' : (kProfileMode ? 'profile' : 'debug');
  debugPrint('BENCHOUT start mode=$mode');

  try {
    final policy = await loadDetectionPolicy();
    final base = VisionConfig.fromPolicy(policy, ModelProfile.balanced);
    final jpeg = (await rootBundle.load(
      'assets/benchmark/bus_640x480.jpg',
    )).buffer.asUint8List();
    final variants = await AssetModelVariantSource().list();

    for (final v in variants) {
      final stem = v.name.split('/').last;
      final detector = VisionModelManager(
        config: base.withModelPath(v.assetPath),
        log: (_) {},
      );
      var skipped = 0;
      final samples = <Duration>[];

      try {
        await detector.initialize();

        for (var i = 0; i < _warmup + _measures; i++) {
          final r = await detector.detect(jpeg);

          if (i < _warmup) continue;

          if (r == null) {
            skipped++;
          } else {
            samples.add(r.timings.inference);
          }
        }

        if (samples.isEmpty) {
          debugPrint('BENCHOUT variant=$stem n=0 skipped=$skipped FAIL');
        } else {
          final s = LatencyStats.from(samples);
          String ms(Duration d) => (d.inMicroseconds / 1000).toStringAsFixed(1);
          debugPrint(
            'BENCHOUT variant=$stem n=${s.count} skipped=$skipped '
            'median=${ms(s.p50)} p95=${ms(s.p95)} min=${ms(s.min)} '
            'max=${ms(s.max)} mean=${ms(s.mean)}',
          );
        }
      } catch (_) {
        debugPrint('BENCHOUT variant=$stem ERROR');
      } finally {
        try {
          await detector.dispose();
        } catch (_) {}
      }
    }
  } catch (_) {
    debugPrint('BENCHOUT setup ERROR');
  }

  debugPrint('BENCHOUT done');
  await Future<void>.delayed(const Duration(seconds: 1));
  exit(0);
}
