import '../entities/bounding_box.dart';
import '../entities/detection.dart';
import '../entities/distance_band.dart';

/// Rough distance from the height of a detection box (pinhole model):
///
/// `distance = focalNorm * realHeight / boxHeightFraction`
///
/// where `focalNorm` is the focal length in pixels divided by the image height in
/// pixels, so one constant serves every resolution. The result is a BAND with a
/// confidence, not a metre value: the real height comes from a per-class table, and
/// a person or a chair is easily 20-30 % off the table.
///
/// Used only when no ToF reading covers the object (the glasses today: no ToF
/// fitted). It never gives any assurance that a way is free.
class ImageDistanceEstimator {
  /// PROVISIONAL, NOT CALIBRATED. Derived from the 60 degree horizontal field of
  /// view the app has always assumed for the phone, on a 4:3 frame:
  /// `0.5 / tan(vFov / 2)` with `vFov = 2 * atan(tan(30 deg) * 3 / 4)`. The OV3660
  /// datasheet describes the sensor, not the lens that Seeed fitted, so the glasses'
  /// value must come from `tools/calibrate_distance.py` (docs/distance_calibration.md).
  static const double provisionalFocalNorm = 1.155;

  /// Glasses camera (OV3660). Replace with the measured value after calibration.
  static const double glassesFocalNorm = provisionalFocalNorm;

  /// Phone back camera. Replace after calibration on the real phone.
  static const double phoneFocalNorm = provisionalFocalNorm;

  /// Typical full height (m) of the few classes whose size is steady enough:
  /// - person: adult standing, about 1.7 m;
  /// - chair: seat plus back, standard furniture, about 0.9 m;
  /// - dining table: standard table top height, about 0.75 m;
  /// - car: roof height of a passenger car, about 1.5 m.
  /// Bottles, cups, plants, couches and the rest vary too much: no estimate.
  static const Map<String, double> typicalHeightsM = {
    'person': 1.7,
    'chair': 0.9,
    'dining table': 0.75,
    'car': 1.5,
  };

  /// A box this close to the top or bottom edge is cut off, so its height is not the
  /// object's height: no estimate (the true distance would be shorter).
  static const double edgeMargin = 0.02;

  /// Boxes shorter than this fraction of the frame are too small to judge.
  static const double minHeightFraction = 0.04;

  /// Band limits in millimetres.
  static const int veryCloseBelowMm = 1000;
  static const int closeBelowMm = 2000;
  static const int mediumBelowMm = 4000;

  /// An estimate this close (relative) to a band limit is low confidence: a small
  /// size error moves it to the next band.
  static const double boundaryTolerance = 0.15;

  final double focalNorm;

  const ImageDistanceEstimator({this.focalNorm = glassesFocalNorm});

  const ImageDistanceEstimator.phone() : focalNorm = phoneFocalNorm;

  /// `null` when the class is not in the table, the box is cut off at the top or
  /// bottom, or the box is too small.
  ImageDistanceEstimate? estimate(Detection detection) {
    final heightM = typicalHeightsM[detection.className];

    if (heightM == null) return null;

    final box = detection.box;
    final fraction = box.bottom - box.top;

    if (fraction < minHeightFraction) return null;
    if (box.top <= edgeMargin || box.bottom >= 1 - edgeMargin) return null;

    final mm = focalNorm * heightM / fraction * 1000;
    final band = _bandOf(mm);
    final low = _touchesSide(box) || _nearBoundary(mm);

    return ImageDistanceEstimate(
      band: band,
      confidence: low ? EstimateConfidence.low : EstimateConfidence.medium,
      approxMm: mm.round(),
    );
  }

  bool _touchesSide(BoundingBox box) =>
      box.left <= edgeMargin || box.right >= 1 - edgeMargin;

  bool _nearBoundary(double mm) {
    for (final limit in const [veryCloseBelowMm, closeBelowMm, mediumBelowMm]) {
      if ((mm - limit).abs() <= limit * boundaryTolerance) return true;
    }

    return false;
  }

  DistanceBand _bandOf(double mm) {
    if (mm < veryCloseBelowMm) return DistanceBand.veryClose;
    if (mm < closeBelowMm) return DistanceBand.close;
    if (mm < mediumBelowMm) return DistanceBand.medium;

    return DistanceBand.far;
  }
}
