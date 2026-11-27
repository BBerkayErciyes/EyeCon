/// Coarse distance class from an image-based estimate. Never an exact metre value:
/// the size of the object is guessed from its class.
enum DistanceBand {
  /// Under 1 m.
  veryClose,

  /// 1 to 2 m.
  close,

  /// 2 to 4 m.
  medium,

  /// Over 4 m.
  far,
}

/// How far the app trusts an estimate. `low` estimates are never spoken.
enum EstimateConfidence { low, medium }

class ImageDistanceEstimate {
  final DistanceBand band;
  final EstimateConfidence confidence;

  /// The pinhole result in millimetres, kept for logs and calibration only; the
  /// user hears [band].
  final int approxMm;

  const ImageDistanceEstimate({
    required this.band,
    required this.confidence,
    required this.approxMm,
  });
}
