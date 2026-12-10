import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import '../../domain/entities/bounding_box.dart';
import '../../domain/entities/detection.dart';
import '../../domain/entities/detection_result.dart';
import '../../domain/entities/loaded_model.dart';
import '../../domain/ports/object_detector_port.dart';
import 'model_file_stager.dart';
import 'vision_config.dart';
import 'warmup_frame.dart';

/// After a failed model load, `detect()` does not try to load again for this
/// long (it fails fast with the same error); then one new attempt is made.
/// An explicit `initialize()` (assistant Start) always tries.
const Duration kModelRetryInterval = Duration(seconds: 30);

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
  final DateTime Function() _clock;
  final bool _isIOS;
  final Future<bool> Function(String assetPath) _assetExists;

  /// When and why the last load failed; null after a success.
  DateTime? _lastFailureAt;
  Object? _lastFailure;

  YOLO? _model;
  LoadedModel? _loadedModel;
  Future<void>? _loading;
  bool _busy = false;
  bool _disposed = false;

  VisionModelManager({
    this.config = const VisionConfig(),
    ModelFileStager? stager,
    void Function(String line)? log,
    DateTime Function()? clock,
    bool? isIOS,
    Future<bool> Function(String assetPath)? assetExists,
  }) : _log = log,
       _clock = clock ?? DateTime.now,
       _isIOS = isIOS ?? Platform.isIOS,
       _assetExists = assetExists ?? _bundledAsset {
    _stager = stager ?? ModelFileStager.platform();
  }

  /// iOS has no `.tflite`: a path that is already a zipped Core ML package is
  /// used as is; otherwise the profile's own package ([profileIosPath]) when it
  /// is bundled ([profileBundled]); anything else maps to the baseline
  /// [VisionConfig.iosModelPath] asset.
  static String iosPluginPathFor(
    String configuredPath, {
    String? profileIosPath,
    bool profileBundled = true,
  }) {
    if (configuredPath.endsWith(VisionConfig.iosModelSuffix)) {
      return configuredPath;
    }

    if (profileIosPath != null &&
        profileBundled &&
        profileIosPath.endsWith(VisionConfig.iosModelSuffix)) {
      return profileIosPath;
    }

    return VisionConfig.iosModelPath;
  }

  /// Whether [assetPath] is in the app bundle (the iOS zips are local, not in
  /// the repo). Any error counts as "missing".
  static Future<bool> _bundledAsset(String assetPath) async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);

      return manifest.listAssets().contains(assetPath);
    } catch (_) {
      return false;
    }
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

    return _loading ??= _loadAndWarmUp().then<void>(
      (_) {
        _lastFailureAt = null;
        _lastFailure = null;
      },
      onError: (Object error) {
        _loading = null;
        _lastFailureAt = _clock();
        _lastFailure = error;
        throw error;
      },
    );
  }

  /// `detect()` path: a load that failed less than [kModelRetryInterval] ago is
  /// not repeated for every frame (re-hashing and staging the model each time).
  Future<void> _ensureLoaded() {
    final failedAt = _lastFailureAt;

    if (_loading == null &&
        failedAt != null &&
        _clock().difference(failedAt) < kModelRetryInterval) {
      return Future.error(_lastFailure!);
    }

    return initialize();
  }

  Future<void> _loadAndWarmUp() async {
    var pluginPath = config.modelPath;

    if (_isIOS) {
      // iOS: the plugin loads the Core ML package straight from the Flutter
      // asset (a zipped .mlpackage); no asset-to-file copy is made here.
      final profileIos = config.iosProfileModelPath;
      var bundled = true;

      if (profileIos != null &&
          !pluginPath.endsWith(VisionConfig.iosModelSuffix)) {
        bundled = await _assetExists(profileIos);

        if (!bundled) {
          _log?.call(
            '[MODEL] iOS: profil modeli pakette yok (${_fileName(profileIos)}), '
            'baseline kullanılıyor: ${_fileName(VisionConfig.iosModelPath)}',
          );
        }
      }

      pluginPath = iosPluginPathFor(
        pluginPath,
        profileIosPath: profileIos,
        profileBundled: bundled,
      );
    } else if (pluginPath.startsWith('assets/')) {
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
      await _ensureLoaded();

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
