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
  /// Ham tespitler: kutu çizimi ve "Eşya Bul" bunları kullanır.
  final List<Detection> detections;
  final StageTimings timings;

  final List<Detection>? _obstacleDetections;

  const DetectionResult({
    required this.detections,
    required this.timings,
    List<Detection>? obstacleDetections,
  }) : _obstacleDetections = obstacleDetections;

  /// Engel politikasından (sınıf listesi, eşik, zamansal doğrulama) geçen
  /// tespitler; füzyon ve mesafe tahmini bunları kullanır. Politika
  /// uygulanmadıysa ham tespitlerle aynıdır.
  List<Detection> get obstacleDetections => _obstacleDetections ?? detections;
}
