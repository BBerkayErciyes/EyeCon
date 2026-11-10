import 'dart:typed_data';

import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import '../../domain/entities/bounding_box.dart';
import '../../domain/entities/detection.dart';
import '../../domain/entities/detection_result.dart';
import '../../domain/entities/loaded_model.dart';
import '../../domain/ports/object_detector_port.dart';
import 'model_file_stager.dart';
import 'vision_config.dart';
import 'warmup_frame.dart';

/// Modelin tek sahibi: `ultralytics_yolo` eklentisini sarar (çıkarım eklentinin
/// native thread'inde çalışır). Aynı anda tek çıkarım kabul eder; meşgulken
/// gelen kare `null` ile reddedilir.
///
/// `initialize()` modeli yükler ve siyah bir kareyle ısıtır; ilk çıkarımın
/// başlatma maliyeti (cihazda ~1 sn) sistem boştayken ödenir.
///
/// Model dosyası eklentiye `assets/...` yoluyla DEĞİL, [ModelFileStager]'ın hazırladığı
/// içerik adresli mutlak yolla verilir: eklenti asset'leri dosya adına göre önbelleğe
/// alıp içeriğe bakmadan yeniden kullandığından, aynı adlı iki model karışıyordu.
class VisionModelManager implements ObjectDetectorPort, LoadedModelSource {
  final VisionConfig config;
  final void Function(String line)? _log;
  late final ModelFileStager _stager;

  YOLO? _model;
  LoadedModel? _loadedModel;
  Future<void>? _loading;
  bool _busy = false;
  bool _disposed = false;

  VisionModelManager({
    this.config = const VisionConfig(),
    ModelFileStager? stager,
    void Function(String line)? log,
  }) : _log = log {
    _stager = stager ?? ModelFileStager.platform();
  }

  @override
  LoadedModel? get loadedModel => _loadedModel;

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
    var pluginPath = config.modelPath;

    if (pluginPath.startsWith('assets/')) {
      _loadedModel = await _stager.stage(pluginPath);
      pluginPath = _loadedModel!.filePath;
    }

    if (_disposed) throw StateError('VisionModelManager kapatıldı.');

    final model = _model = YOLO(
      modelPath: pluginPath,
      task: YOLOTask.detect,
      useGpu: config.useGpu,
      numItemsThreshold: config.maxDetections,
    );
    final loaded = await model.loadModel();

    if (!loaded) {
      throw StateError('Model yüklenemedi: ${_fileName(config.modelPath)}');
    }

    final info = _loadedModel;

    _log?.call(
      info == null
          ? '[MODEL] yüklendi: dosya=${_fileName(pluginPath)}'
          : '[MODEL] yüklendi: varyant=${info.name} ${info.describe()}'
                '${info.reusedFile ? ' (hazır dosya yeniden kullanıldı)' : ' (yeni yazıldı)'}',
    );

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
    return _model!.predict(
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

    await _model?.dispose();
  }
}

/// Last path segment only: logs never carry the device's directory layout.
String _fileName(String path) => path.split(RegExp(r'[/\\]')).last;
