import 'dart:typed_data';

import '../services/frame_quality.dart';

/// One quality measurement and how long it took (including any isolate hop).
class FrameQualityMeasure {
  final FrameQuality quality;
  final int ms;

  const FrameQualityMeasure(this.quality, this.ms);
}

/// Measures the quality of a JPEG frame. Never throws: null when the bytes
/// cannot be decoded.
abstract class FrameQualityPort {
  Future<FrameQualityMeasure?> measure(Uint8List jpeg);
}
