import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../domain/ports/frame_quality_port.dart';
import '../../domain/services/frame_quality.dart';

/// JPEG decode + luma extraction + [analyzeLuma] in a background isolate
/// (`compute`), so the UI isolate never decodes a camera frame. [FrameQualityMeasure.ms]
/// is the wall time seen by the caller, isolate hop included.
class IsolateFrameQuality implements FrameQualityPort {
  const IsolateFrameQuality();

  @override
  Future<FrameQualityMeasure?> measure(Uint8List jpeg) async {
    final watch = Stopwatch()..start();

    try {
      final q = await compute(measureJpegQuality, jpeg);

      if (q == null) return null;

      return FrameQualityMeasure(q, watch.elapsedMilliseconds);
    } catch (_) {
      return null;
    }
  }
}

/// Top-level so it can run in an isolate; also callable directly in tests.
FrameQuality? measureJpegQuality(Uint8List jpeg) {
  final img.Image? decoded;

  try {
    decoded = img.decodeJpg(jpeg);
  } catch (_) {
    return null;
  }

  if (decoded == null) return null;

  final longest = decoded.width > decoded.height
      ? decoded.width
      : decoded.height;
  final small = longest <= kQualityAnalysisMaxSide
      ? decoded
      : img.copyResize(
          decoded,
          width: decoded.width >= decoded.height
              ? kQualityAnalysisMaxSide
              : null,
          height: decoded.height > decoded.width
              ? kQualityAnalysisMaxSide
              : null,
          interpolation: img.Interpolation.average,
        );
  final luma = Uint8List(small.width * small.height);
  var i = 0;

  for (final p in small) {
    // decodeJpg always yields 3 channels (checked), so getLuminance is right.
    luma[i++] = img.getLuminance(p).round().clamp(0, 255);
  }

  return analyzeLuma(luma, small.width, small.height);
}
