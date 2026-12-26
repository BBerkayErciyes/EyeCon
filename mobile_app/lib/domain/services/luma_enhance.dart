import 'dart:math' as math;
import 'dart:typed_data';

// Contrast and sharpness steps for the second barcode/OCR attempt. Pure Dart:
// no I/O, no platform, no state; the JPEG work lives in
// `data/ocr/jpeg_enhancer.dart`.
//
// START VALUES. Compared on synthetic barcodes (a simple EAN-13 decoder) and on
// small rendered Turkish text (the Windows OCR engine), never with ML Kit or real
// glasses frames; to be calibrated with those.

/// Tiles along the longest side for the local contrast stretch.
const int kEnhanceTiles = 8;

/// Share of the darkest / brightest pixels of a tile that is ignored.
const double kEnhanceClip = 0.02;

/// A tile with a smaller luma range is stretched as if it had this range, so
/// sensor noise on an empty surface is not blown up into fake edges.
const int kEnhanceMinRange = 64;

/// One 3x3 binomial blur (1-2-1) against sensor noise. Not for text: it wipes
/// out small letters. Border pixels are copied unchanged.
Uint8List smoothLuma(Uint8List luma, int width, int height) {
  if (width < 3 || height < 3 || luma.length < width * height) return luma;

  final out = Uint8List.fromList(luma);

  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      final i = y * width + x;
      final a = i - width;
      final b = i + width;
      final corners = luma[a - 1] + luma[a + 1] + luma[b - 1] + luma[b + 1];
      final sides = luma[a] + luma[b] + luma[i - 1] + luma[i + 1];

      out[i] = (corners + 2 * sides + 4 * luma[i] + 8) >> 4;
    }
  }

  return out;
}

/// Tile size of the bar direction search.
const int _kBarTile = 32;

/// Averages along the bars of a 1D barcode ([reach] pixels to both sides), so
/// noise goes away while the bar edges stay sharp. The bar direction comes from
/// the gradients (structure tensor), so a tilted barcode works too. Everywhere
/// else (text, QR, plain surfaces) it is the same as [smoothLuma].
Uint8List smoothAlongBars(
  Uint8List luma,
  int width,
  int height, {
  int reach = 10,
}) {
  final base = smoothLuma(luma, width, height);

  if (width < _kBarTile || height < _kBarTile || identical(base, luma)) {
    return base;
  }

  final cols = width ~/ _kBarTile;
  final rows = height ~/ _kBarTile;
  final difference = Float64List(cols * rows); // gxx - gyy
  final cross = Float64List(cols * rows); // 2 * gxy
  final directed = List<bool>.filled(cols * rows, false);
  var sumDifference = 0.0;
  var sumCross = 0.0;

  for (var t = 0; t < cols * rows; t++) {
    var xx = 0.0;
    var yy = 0.0;
    var xy = 0.0;
    final x0 = t % cols * _kBarTile;
    final y0 = t ~/ cols * _kBarTile;

    for (
      var y = math.max(1, y0);
      y < math.min(height - 1, y0 + _kBarTile);
      y++
    ) {
      for (
        var x = math.max(1, x0);
        x < math.min(width - 1, x0 + _kBarTile);
        x++
      ) {
        final i = y * width + x;
        final gx = base[i + 1] - base[i - 1];
        final gy = base[i + width] - base[i - width];

        xx += gx * gx;
        yy += gy * gy;
        xy += gx * gy;
      }
    }

    difference[t] = xx - yy;
    cross[t] = 2 * xy;

    final strength = math.sqrt(
      difference[t] * difference[t] + cross[t] * cross[t],
    );

    if (strength > 0.5 * (xx + yy) && strength > 0) {
      directed[t] = true;
      sumDifference += difference[t];
      sumCross += cross[t];
    }
  }

  final total = math.sqrt(sumDifference * sumDifference + sumCross * sumCross);

  if (total == 0) return base;

  // The gradient crosses the bars; the bars run at a right angle to it.
  final across = math.atan2(sumCross, sumDifference) / 2;
  final dx = -math.sin(across);
  final dy = math.cos(across);
  final out = Uint8List.fromList(base);

  for (var t = 0; t < cols * rows; t++) {
    if (!directed[t]) continue;

    // Same direction as the barcode (doubled angle within 30 degrees)?
    final own = math.sqrt(difference[t] * difference[t] + cross[t] * cross[t]);
    final agree =
        (difference[t] * sumDifference + cross[t] * sumCross) / (own * total);

    if (agree < 0.866) continue;

    final x0 = t % cols * _kBarTile;
    final y0 = t ~/ cols * _kBarTile;

    for (var y = y0; y < y0 + _kBarTile; y++) {
      for (var x = x0; x < x0 + _kBarTile; x++) {
        var sum = 0.0;
        var count = 0;

        for (var k = -reach; k <= reach; k++) {
          final sx = x + k * dx;
          final sy = y + k * dy;
          final ix = sx.floor();
          final iy = sy.floor();

          if (ix < 0 || iy < 0 || ix + 1 >= width || iy + 1 >= height) continue;

          final fx = sx - ix;
          final fy = sy - iy;
          final i = iy * width + ix;

          sum +=
              (luma[i] * (1 - fx) + luma[i + 1] * fx) * (1 - fy) +
              (luma[i + width] * (1 - fx) + luma[i + width + 1] * fx) * fy;
          count++;
        }

        if (count > 0) out[y * width + x] = (sum / count).round();
      }
    }
  }

  return out;
}

/// Stretches the contrast locally (tile black/white points, interpolated
/// between tile centres), so a shadow or a bright spot on one side does not
/// decide the contrast of the whole label. Returns a new buffer.
Uint8List stretchLocalContrast(Uint8List luma, int width, int height) {
  if (width <= 0 || height <= 0 || luma.length < width * height) return luma;

  final tile = math.max(16, (math.max(width, height) / kEnhanceTiles).ceil());
  final cols = (width / tile).ceil();
  final rows = (height / tile).ceil();
  final low = Float64List(cols * rows);
  final high = Float64List(cols * rows);

  for (var ty = 0; ty < rows; ty++) {
    for (var tx = 0; tx < cols; tx++) {
      final histogram = Uint32List(256);
      final x1 = math.min(width, (tx + 1) * tile);
      final y1 = math.min(height, (ty + 1) * tile);
      var count = 0;

      for (var y = ty * tile; y < y1; y++) {
        for (var x = tx * tile; x < x1; x++) {
          histogram[luma[y * width + x]]++;
          count++;
        }
      }

      final skip = (count * kEnhanceClip).floor();
      var lo = 0;
      var hi = 255;

      for (var seen = histogram[0]; seen <= skip && lo < 255;) {
        seen += histogram[++lo];
      }
      for (var seen = histogram[255]; seen <= skip && hi > 0;) {
        seen += histogram[--hi];
      }

      final missing = kEnhanceMinRange - (hi - lo);
      final pad = missing > 0 ? missing / 2 : 0.0;

      low[ty * cols + tx] = lo - pad;
      high[ty * cols + tx] = hi + pad;
    }
  }

  final out = Uint8List(width * height);

  for (var y = 0; y < height; y++) {
    final gy = ((y + 0.5) / tile - 0.5).clamp(0.0, rows - 1.0);
    final r0 = gy.floor();
    final r1 = math.min(rows - 1, r0 + 1);
    final fy = gy - r0;

    for (var x = 0; x < width; x++) {
      final gx = ((x + 0.5) / tile - 0.5).clamp(0.0, cols - 1.0);
      final c0 = gx.floor();
      final c1 = math.min(cols - 1, c0 + 1);
      final fx = gx - c0;

      double at(Float64List v) {
        final top = v[r0 * cols + c0] * (1 - fx) + v[r0 * cols + c1] * fx;
        final bottom = v[r1 * cols + c0] * (1 - fx) + v[r1 * cols + c1] * fx;

        return top * (1 - fy) + bottom * fy;
      }

      final lo = at(low);
      final i = y * width + x;

      out[i] = ((luma[i] - lo) * 255 / (at(high) - lo)).round().clamp(0, 255);
    }
  }

  return out;
}

/// Unsharp mask with a 3x3 box blur. Border pixels are copied unchanged.
Uint8List sharpenLuma(
  Uint8List luma,
  int width,
  int height, {
  required double amount,
}) {
  if (width < 3 || height < 3 || luma.length < width * height || amount <= 0) {
    return luma;
  }

  final out = Uint8List.fromList(luma);

  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      final i = y * width + x;
      final a = i - width;
      final b = i + width;
      final sum =
          luma[a - 1] +
          luma[a] +
          luma[a + 1] +
          luma[i - 1] +
          luma[i] +
          luma[i + 1] +
          luma[b - 1] +
          luma[b] +
          luma[b + 1];

      out[i] = (luma[i] + amount * (luma[i] - sum / 9)).round().clamp(0, 255);
    }
  }

  return out;
}
