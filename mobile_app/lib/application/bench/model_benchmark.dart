import 'dart:typed_data';

import '../../core/metrics/latency_stats.dart';
import '../../domain/entities/loaded_model.dart';
import '../../domain/ports/object_detector_port.dart';

/// Benchmark için tek bir kare. `capture` kameradan alma süresidir (asset
/// karesinde sıfır); `width/height` 0 ise bilinmiyor.
class BenchFrame {
  final Uint8List jpeg;
  final Duration capture;
  final int width;
  final int height;

  const BenchFrame(
    this.jpeg, {
    this.capture = Duration.zero,
    this.width = 0,
    this.height = 0,
  });
}

class BenchmarkResult {
  final String label;

  /// Ölçülen model dosyası adı (`yolo26n_int8`) ve model giriş boyutu (`640x640`).
  final String modelName;
  final String inputSize;

  /// `model` (sabit kare) ya da `kamera orta|yüksek`.
  final String source;

  /// Güven ölçeği (1.0 = kapalı); ham skor ölçeklenmeden ölçülür, ölçekli karşılığı ayrıca yazılır.
  final double confidenceScale;

  /// Yüklenen dosyanın kimliği (asset yolu, boyut, sha256, kalibrasyon, exporter); dedektör
  /// bildirmiyorsa null.
  final LoadedModel? loadedModel;

  /// Ölçüm sırası: `tek`, `ileri 2/5` ya da `ters 1/5`; dizi başlangıcından geçen süre
  /// (`t+41s`) ısınma/termal etkiyi okumak içindir.
  final String order;

  final int frames;
  final int skipped;

  /// Yalnızca model çıkarımı (eklenti `predict` süresi) ve çağrının toplamı
  /// (JPEG çözme + ön/son işlem dahil).
  final LatencyStats? inference;
  final LatencyStats? total;

  /// Kamera yakalama süresi; asset karesinde yok.
  final LatencyStats? capture;

  final double meanTopConfidence;
  final double meanDetections;
  final double meanFrameKb;
  final String frameSize;

  /// Bayt; platform vermiyorsa null.
  final int? rssBytes;
  final int? peakRssBytes;

  const BenchmarkResult({
    required this.label,
    required this.modelName,
    required this.inputSize,
    required this.source,
    required this.confidenceScale,
    required this.frames,
    required this.skipped,
    this.loadedModel,
    this.order = 'tek',
    required this.inference,
    required this.total,
    required this.capture,
    required this.meanTopConfidence,
    required this.meanDetections,
    required this.meanFrameKb,
    required this.frameSize,
    required this.rssBytes,
    required this.peakRssBytes,
  });

  String _ms(Duration d) => (d.inMicroseconds / 1000).toStringAsFixed(0);

  String _pair(LatencyStats? s) => s == null ? '-' : '${_ms(s.p50)}/${_ms(s.p95)}';

  String _mb(int? bytes) =>
      bytes == null ? '-' : (bytes / 1048576).toStringAsFixed(0);

  /// Panoya kopyalanacak başlık ve tek satırlık özet (sütunlar ` | ` ile ayrılı).
  static const String summaryHeader =
      'varyant | sha256 | giriş | kaynak | sıra | çıkarım p50/p95 ms | yakalama p50/p95 ms | '
      'ort. en yüksek güven | rss MB';

  String get summaryRow => [
        modelName,
        loadedModel?.shortSha ?? '-',
        inputSize,
        source,
        order,
        _pair(inference),
        _pair(capture),
        meanTopConfidence.toStringAsFixed(2),
        _mb(rssBytes),
      ].join(' | ');

  /// `[BENCH]` satırları (günlüğe ve ekrana).
  List<String> lines() {
    String stats(String name, LatencyStats? s) => s == null
        ? '$name -'
        : '$name p50=${_ms(s.p50)} p95=${_ms(s.p95)} ms';

    final scaled = confidenceScale == 1.0
        ? ''
        : ' (ölçekli x${confidenceScale.toStringAsFixed(2)}='
            '${(meanTopConfidence * confidenceScale).clamp(0.0, 1.0).toStringAsFixed(2)})';

    return [
      '[BENCH] $label kare=$frames atlanan=$skipped sıra=$order',
      '[BENCH] varyant=$modelName giriş=$inputSize kaynak=$source '
          'güven-ölçeği=${confidenceScale.toStringAsFixed(2)}${confidenceScale == 1.0 ? ' (kapalı)' : ''}',
      '[BENCH] model: ${loadedModel == null ? 'kimlik bildirilmedi (dosya yüklenmedi?)' : loadedModel!.describe()}',
      '[BENCH] ${stats('çıkarım', inference)} | ${stats('toplam', total)}'
          '${capture == null ? '' : ' | ${stats('yakalama', capture)}'}',
      '[BENCH] kalite: ort. en yüksek güven=${meanTopConfidence.toStringAsFixed(2)}$scaled '
          'ort. tespit=${meanDetections.toStringAsFixed(1)} '
          'kare=$frameSize ort. ${meanFrameKb.toStringAsFixed(0)} KB',
      '[BENCH] bellek: rss=${_mb(rssBytes) == '-' ? '-' : '${_mb(rssBytes)} MB'} '
          'tepe=${_mb(peakRssBytes) == '-' ? '-' : '${_mb(peakRssBytes)} MB'}',
      '[BENCH] özet-başlık: $summaryHeader',
      '[BENCH] özet: $summaryRow',
    ];
  }
}

/// N kareyi seçili modelden geçirip gecikme (p50/p95), kalite ve bellek ölçer.
/// Kare kaynağı ve bellek ölçümü dışarıdan verilir (testte sahte).
class ModelBenchmark {
  final ObjectDetectorPort _detector;
  final Future<BenchFrame> Function() _nextFrame;
  final void Function(String line) _log;
  final int? Function()? _rss;
  final int? Function()? _peakRss;

  ModelBenchmark({
    required ObjectDetectorPort detector,
    required Future<BenchFrame> Function() nextFrame,
    required void Function(String line) log,
    int? Function()? rss,
    int? Function()? peakRss,
  })  : _detector = detector,
        _nextFrame = nextFrame,
        _log = log,
        _rss = rss,
        _peakRss = peakRss;

  /// [warmup] kare ölçüme katılmaz (ilk çıkarım başlatma maliyeti taşır).
  Future<BenchmarkResult> run({
    required String label,
    String modelName = '-',
    String inputSize = '-',
    String source = 'model',
    double confidenceScale = 1.0,
    int frames = 30,
    int warmup = 3,
    String order = 'tek',
  }) async {
    if (frames < 1) throw ArgumentError('En az 1 kare gerekli.');

    await _detector.initialize();

    final inference = <Duration>[];
    final total = <Duration>[];
    final capture = <Duration>[];
    var sumTop = 0.0;
    var sumDetections = 0;
    var sumBytes = 0;
    var skipped = 0;
    var width = 0;
    var height = 0;
    var cameraFrames = false;

    for (var i = 0; i < frames + warmup; i++) {
      final frame = await _nextFrame();
      final watch = Stopwatch()..start();
      final result = await _detector.detect(frame.jpeg);

      watch.stop();

      if (i < warmup) continue;

      if (result == null) {
        skipped++;
        continue;
      }

      inference.add(result.timings.inference);
      total.add(watch.elapsed);
      sumDetections += result.detections.length;
      sumTop += result.detections
          .fold<double>(0, (best, d) => d.confidence > best ? d.confidence : best);
      sumBytes += frame.jpeg.length;

      if (frame.capture > Duration.zero) {
        cameraFrames = true;
        capture.add(frame.capture);
      }

      width = frame.width;
      height = frame.height;
    }

    final measured = inference.length;
    final n = measured == 0 ? 1 : measured;

    final benchmark = BenchmarkResult(
      label: label,
      modelName: modelName,
      inputSize: inputSize,
      source: source,
      confidenceScale: confidenceScale,
      loadedModel: _detector is LoadedModelSource
          ? (_detector as LoadedModelSource).loadedModel
          : null,
      order: order,
      frames: measured,
      skipped: skipped,
      inference: measured == 0 ? null : LatencyStats.from(inference),
      total: measured == 0 ? null : LatencyStats.from(total),
      capture: cameraFrames ? LatencyStats.from(capture) : null,
      meanTopConfidence: sumTop / n,
      meanDetections: sumDetections / n,
      meanFrameKb: sumBytes / n / 1024,
      frameSize: width > 0 ? '${width}x$height' : '-',
      rssBytes: _rss?.call(),
      peakRssBytes: _peakRss?.call(),
    );

    benchmark.lines().forEach(_log);

    return benchmark;
  }
}
