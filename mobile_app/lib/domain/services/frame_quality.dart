import 'dart:math' as math;
import 'dart:typed_data';

// Frame quality measures for the guided scan session. Pure Dart: no I/O, no
// platform, no state. The JPEG decoding lives in the data layer
// (`data/vision/isolate_frame_quality.dart`); this file only sees luma bytes.
//
// START VALUES, to be calibrated on the phone with real frames (and again with
// the glasses camera). They were only checked against the synthetic barcode
// fixtures in test/fixtures/barcodes (sharp ones score 830..17000 on the blur
// measure, mean luma 190..230) and their blurred / darkened / glared
// derivatives. Nothing here was measured on a device. See
// docs/hardware_day_checklist.md.

/// Longest side of the luma image the measures run on. The Laplacian is taken
/// on this reduced image so the cost stays small and the score does not depend
/// on the capture resolution.
const int kQualityAnalysisMaxSide = 160;

/// Laplacian variance (4-neighbour kernel, luma 0..255, reduced image) below
/// this is "blurry". Start value.
const double kBlurScoreMin = 250;

/// Mean luma (0..255) below this is "dark". Start value.
const double kDarkMeanMax = 60;

/// A pixel at or above this luma counts as saturated (glare candidate).
const int kGlareSaturatedLuma = 250;

/// Share of saturated pixels above this is "glare". Start value.
const double kGlareRatioMax = 0.35;

enum FrameQualityKind { ok, blurry, dark, glare }

class FrameQuality {
  /// Variance of the 4-neighbour Laplacian over the reduced luma image.
  final double blurScore;

  /// Mean luma, 0..255.
  final double meanBrightness;

  /// Share of pixels at or above [kGlareSaturatedLuma], 0..1.
  final double glareRatio;

  const FrameQuality({
    required this.blurScore,
    required this.meanBrightness,
    required this.glareRatio,
  });

  bool get isDark => meanBrightness < kDarkMeanMax;
  bool get hasGlare => glareRatio > kGlareRatioMax;

  /// Low Laplacian variance. A blown-out frame has almost no edges either, so
  /// the score only counts as blur while there is no glare; a dark frame is
  /// low in contrast too, which [kind] resolves by checking dark first.
  bool get isBlurry => !hasGlare && blurScore < kBlurScoreMin;

  /// One class per frame; priority dark, blurry, glare (the blur and glare
  /// flags are exclusive, see [isBlurry]).
  FrameQualityKind get kind {
    if (isDark) return FrameQualityKind.dark;
    if (isBlurry) return FrameQualityKind.blurry;
    if (hasGlare) return FrameQualityKind.glare;

    return FrameQualityKind.ok;
  }

  @override
  String toString() =>
      'FrameQuality(blur=${blurScore.toStringAsFixed(1)}, '
      'brightness=${meanBrightness.toStringAsFixed(1)}, '
      'glare=${glareRatio.toStringAsFixed(3)}, ${kind.name})';
}

/// Box-averages [luma] ([width] x [height]) down so the longest side is at most
/// [maxSide]. Returns the input unchanged when it is already small enough.
({Uint8List luma, int width, int height}) downscaleLuma(
  Uint8List luma,
  int width,
  int height, {
  int maxSide = kQualityAnalysisMaxSide,
}) {
  final longest = math.max(width, height);

  if (longest <= maxSide || width <= 0 || height <= 0) {
    return (luma: luma, width: width, height: height);
  }

  final factor = (longest / maxSide).ceil();
  final outW = math.max(1, width ~/ factor);
  final outH = math.max(1, height ~/ factor);
  final out = Uint8List(outW * outH);

  for (var y = 0; y < outH; y++) {
    for (var x = 0; x < outW; x++) {
      var sum = 0;

      for (var dy = 0; dy < factor; dy++) {
        final row = (y * factor + dy) * width + x * factor;

        for (var dx = 0; dx < factor; dx++) {
          sum += luma[row + dx];
        }
      }

      out[y * outW + x] = sum ~/ (factor * factor);
    }
  }

  return (luma: out, width: outW, height: outH);
}

/// Measures a luma image (row-major, one byte per pixel). The image is reduced
/// to [kQualityAnalysisMaxSide] first. Images smaller than 3x3 have no
/// Laplacian: blurScore is 0.
FrameQuality analyzeLuma(Uint8List luma, int width, int height) {
  if (width <= 0 || height <= 0 || luma.length < width * height) {
    return const FrameQuality(blurScore: 0, meanBrightness: 0, glareRatio: 0);
  }

  final small = downscaleLuma(luma, width, height);
  final w = small.width;
  final h = small.height;
  final px = small.luma;

  var sum = 0;
  var saturated = 0;

  for (var i = 0; i < w * h; i++) {
    sum += px[i];

    if (px[i] >= kGlareSaturatedLuma) saturated++;
  }

  var blur = 0.0;

  if (w >= 3 && h >= 3) {
    var lapSum = 0.0;
    var lapSq = 0.0;
    var n = 0;

    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final i = y * w + x;
        final lap = 4 * px[i] - px[i - 1] - px[i + 1] - px[i - w] - px[i + w];

        lapSum += lap;
        lapSq += lap * lap;
        n++;
      }
    }

    final mean = lapSum / n;

    blur = lapSq / n - mean * mean;
  }

  return FrameQuality(
    blurScore: blur,
    meanBrightness: sum / (w * h),
    glareRatio: saturated / (w * h),
  );
}
