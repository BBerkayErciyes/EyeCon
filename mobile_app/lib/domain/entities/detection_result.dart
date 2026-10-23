import 'detection.dart';

class StageTimings {
  final Duration preprocess;
  final Duration inference;
  final Duration postprocess;

  const StageTimings({
    required this.inference,
    this.preprocess = Duration.zero,
    this.postprocess = Duration.zero,
  });

  Duration get total => preprocess + inference + postprocess;
}

class DetectionResult {
  final List<Detection> detections;
  final StageTimings timings;

  const DetectionResult({
    required this.detections,
    required this.timings,
  });
}
