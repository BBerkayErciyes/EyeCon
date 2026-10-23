import '../../domain/entities/detection.dart';
import '../../domain/entities/detection_result.dart';
import '../../domain/entities/fused_obstacle.dart';

enum ReportKind {
  /// Yalnızca ToF ile (refleks aşaması): sınıf bilinmez.
  sensor,

  /// Kare + ToF birleştirmesi (anlamsal aşama).
  vision,
}

class ObstacleReport {
  final ReportKind kind;

  /// Önem sırasına göre; boş liste "engel yok" demektir.
  final List<FusedObstacle> obstacles;

  /// Yalnızca `vision` raporlarında.
  final int? frameSequence;

  /// Karenin telefona ulaşmasından sonucun üretilmesine kadar geçen süre.
  final Duration? latency;
  final StageTimings? timings;

  /// Raporu doğuran kare telefona ulaştığı an (ToF tetiklemesinin vekili).
  final DateTime? triggeredAt;

  /// Karedeki ham YOLO tespitleri (canlı görüntü kaplaması ve eşya arama için).
  /// Tehdit oluşturmayan nesneler de burada yer alır. Yalnızca `vision` raporlarında dolu.
  final List<Detection> detections;

  const ObstacleReport({
    required this.kind,
    required this.obstacles,
    this.frameSequence,
    this.latency,
    this.timings,
    this.triggeredAt,
    this.detections = const [],
  });
}

class PipelineFailure {
  final int frameSequence;
  final Object error;

  const PipelineFailure(this.frameSequence, this.error);

  @override
  String toString() => 'Kare $frameSequence işlenemedi: $error';
}
