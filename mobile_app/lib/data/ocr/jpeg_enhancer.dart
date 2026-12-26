import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../domain/services/luma_enhance.dart';

/// Small frames are enlarged up to this longest side (at most 2x): the glasses
/// send 800x600 at best, where small print and thin bars are 1-2 pixels wide.
const int kEnhanceMaxSide = 1600;

/// Returns an enhanced copy of a camera JPEG, or null when it cannot be read.
typedef JpegEnhancer = Future<Uint8List?> Function(Uint8List jpeg);

/// [enhanceBarcodeJpeg] in a background isolate (the UI isolate never decodes).
Future<Uint8List?> enhanceBarcodeInIsolate(Uint8List jpeg) =>
    compute(enhanceBarcodeJpeg, jpeg);

/// [enhanceTextJpeg] in a background isolate.
Future<Uint8List?> enhanceTextInIsolate(Uint8List jpeg) =>
    compute(enhanceTextJpeg, jpeg);

/// For bars: average along the bars (removes noise, keeps the edges), undo some
/// blur, local contrast, enlarge. Top-level so it can run in an isolate; also
/// callable directly in tests.
Uint8List? enhanceBarcodeJpeg(Uint8List jpeg) => _enhance(
  jpeg,
  (luma, w, h) => stretchLocalContrast(
    sharpenLuma(smoothAlongBars(luma, w, h), w, h, amount: 1),
    w,
    h,
  ),
  interpolation: img.Interpolation.linear,
  sharpen: 0.3,
);

/// For text: local contrast, enlarge, sharpen. No smoothing, which made small
/// letters LESS readable than the original.
Uint8List? enhanceTextJpeg(Uint8List jpeg) => _enhance(
  jpeg,
  stretchLocalContrast,
  interpolation: img.Interpolation.cubic,
  sharpen: 1,
);

Uint8List? _enhance(
  Uint8List jpeg,
  Uint8List Function(Uint8List luma, int width, int height) prepare, {
  required img.Interpolation interpolation,
  required double sharpen,
}) {
  final img.Image? decoded;

  try {
    decoded = img.decodeJpg(jpeg);
  } catch (_) {
    return null;
  }

  if (decoded == null) return null;

  final luma = Uint8List(decoded.width * decoded.height);
  var i = 0;

  for (final p in decoded) {
    luma[i++] = img.getLuminance(p).round().clamp(0, 255);
  }

  var image = _grey(
    prepare(luma, decoded.width, decoded.height),
    decoded.width,
    decoded.height,
  );
  final scale = math.min(
    2.0,
    kEnhanceMaxSide / math.max(image.width, image.height),
  );

  if (scale > 1) {
    image = img.copyResize(
      image,
      width: (image.width * scale).round(),
      height: (image.height * scale).round(),
      interpolation: interpolation,
    );
  }

  final sharp = sharpenLuma(
    image.getBytes(order: img.ChannelOrder.red),
    image.width,
    image.height,
    amount: sharpen,
  );

  // encodeJpg writes a 1-channel image as pure red (G = B = 0), so the grey
  // value is copied to all three channels first.
  return img.encodeJpg(
    _grey(sharp, image.width, image.height).convert(numChannels: 3),
    quality: 95,
  );
}

img.Image _grey(Uint8List luma, int width, int height) => img.Image.fromBytes(
  width: width,
  height: height,
  bytes: luma.buffer,
  bytesOffset: luma.offsetInBytes,
  numChannels: 1,
);
