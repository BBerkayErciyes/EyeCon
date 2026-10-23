import 'dart:typed_data';

import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import '../../domain/entities/bounding_box.dart';
import '../../domain/entities/detection.dart';
import '../../domain/entities/detection_result.dart';
import '../../domain/ports/object_detector_port.dart';
import 'vision_config.dart';
import 'warmup_frame.dart';

/// Modelin tek sahibi: `ultralytics_yolo` eklentisini sarar (çıkarım eklentinin
/// native thread'inde çalışır). Aynı anda tek çıkarım kabul eder; meşgulken
/// gelen kare `null` ile reddedilir.
///
/// `initialize()` modeli yükler ve siyah bir kareyle ısıtır; ilk çıkarımın
/// başlatma maliyeti (cihazda ~1 sn) sistem boştayken ödenir.
class VisionModelManager implements ObjectDetectorPort {
  final VisionConfig config;

  late final YOLO _model = YOLO(
    modelPath: config.modelPath,
    task: YOLOTask.detect,
    useGpu: config.useGpu,
    numItemsThreshold: config.maxDetections,
  );

  Future<void>? _loading;
  bool _busy = false;
  bool _disposed = false;

  VisionModelManager({this.config = const VisionConfig()});

  @override
  String get name => 'ultralytics/${config.useGpu ? 'gpu' : 'cpu'}';

  @override
  bool get isBusy => _busy;

  @override
  Future<void> initialize() {
    if (_disposed) {
      return Future.error(StateError('VisionModelManager kapatıldı.'));
    }

    return _loading ??= _loadAndWarmUp().catchError((Object error) {
      _loading = null;
      throw error;
    });
  }

  Future<void> _loadAndWarmUp() async {
    final loaded = await _model.loadModel();

    if (!loaded) throw StateError('Model yüklenemedi: ${config.modelPath}');

    for (var run = 0; run < config.warmupRuns; run++) {
      try {
        await _predict(warmupFrameJpeg);
      } catch (_) {
        // Isınma başarısızlığı yüklemeyi bozmaz; ilk gerçek kare öder.
        return;
      }
    }
  }

  Future<Map<String, dynamic>> _predict(Uint8List jpegBytes) {
    return _model.predict(
      jpegBytes,
      confidenceThreshold: config.confidenceThreshold,
      iouThreshold: config.iouThreshold,
    );
  }

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async {
    if (_disposed) throw StateError('VisionModelManager kapatıldı.');
    if (_busy) return null;

    _busy = true;

    try {
      await initialize();

      final stopwatch = Stopwatch()..start();
      final raw = await _predict(jpegBytes);
      final inference = stopwatch.elapsed;

      final boxes = raw['boxes'];

      if (boxes is! List) {
        throw FormatException('Beklenmeyen eklenti çıktısı: $raw');
      }

      return DetectionResult(
        detections: boxes.map(_toDetection).toList(),
        timings: StageTimings(inference: inference),
      );
    } finally {
      _busy = false;
    }
  }

  Detection _toDetection(Object? box) {
    if (box is! Map) throw const FormatException('Geçersiz tespit biçimi.');

    double read(String key) {
      final value = box[key];

      if (value is! num) {
        throw FormatException('Eksik koordinat: $key');
      }

      return value.toDouble();
    }

    return Detection(
      className: '${box['className'] ?? box['class'] ?? box['name']}',
      confidence: read('confidence'),
      box: BoundingBox(
        left: read('x1_norm'),
        top: read('y1_norm'),
        right: read('x2_norm'),
        bottom: read('y2_norm'),
      ),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;

    _disposed = true;

    if (_loading != null) await _model.dispose();
  }
}
