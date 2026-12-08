import '../../domain/entities/detection.dart';
import '../../domain/services/detection_policy.dart';

/// How a detection fares against the active [DetectionPolicy] confidence thresholds. COMPUTED
/// from the thresholds only: temporal confirmation, fusion and ToF checks are applied by the
/// pipeline separately, so "named" means "passes the threshold", not "was announced".
enum DetectionVerdict {
  /// Below the overlay threshold: no box on screen.
  hidden,

  /// Shown, but the class name would not be spoken (generic obstacle).
  anonymous,

  /// Medium confidence: "probably `class`" (hedged name).
  hedged,

  /// At or above the class's high threshold: the class name would be spoken.
  named,
}

DetectionVerdict verdictFor(Detection detection, DetectionPolicy policy) {
  final c = detection.confidence;

  if (c < policy.overlayMinConfidence) return DetectionVerdict.hidden;
  if (policy.ignoredClasses.contains(detection.className)) {
    return DetectionVerdict.anonymous;
  }
  if (c < policy.mediumConfidence) return DetectionVerdict.anonymous;
  if (c < policy.highFor(detection.className)) return DetectionVerdict.hedged;

  return DetectionVerdict.named;
}
