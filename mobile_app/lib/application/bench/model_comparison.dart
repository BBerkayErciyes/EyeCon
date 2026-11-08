import 'dart:typed_data';

import '../../core/metrics/latency_stats.dart';
import '../../domain/entities/detection.dart';
import '../../domain/entities/loaded_model.dart';
import '../../domain/ports/object_detector_port.dart';

/// Ölçülecek/karşılaştırılacak bir model dosyası.
class BenchTarget {
  /// `assets/models/` altındaki yol, uzantısız (`variants/yolo26s_int8`).
  final String name;
  final String assetPath;

  const BenchTarget(this.name, this.assetPath);
}

/// Bir modelin aynı kare üzerindeki sonucu.
class ModelComparisonEntry {
  final BenchTarget target;
  final LoadedModel? loaded;

  /// Güvene göre azalan; ham model çıktısı (politika/ölçek uygulanmaz).
  final List<Detection> detections;

  /// Zamanlanan çalıştırmaların ortancası; hata varsa null.
  final Duration? inference;
  final String? error;

  const ModelComparisonEntry({
    required this.target,
    this.loaded,
    this.detections = const [],
    this.inference,
    this.error,
  });
}

class ModelComparisonReport {
  final List<ModelComparisonEntry> entries;
  final String frameLabel;

  const ModelComparisonReport({
    required this.entries,
    required this.frameLabel,
  });

  static String _conf(double value) => value.toStringAsFixed(2);

  static String _box(Detection d) =>
      '[${d.box.left.toStringAsFixed(2)},'
      '${d.box.top.toStringAsFixed(2)},${d.box.right.toStringAsFixed(2)},'
      '${d.box.bottom.toStringAsFixed(2)}]';

  String _ms(Duration? d) =>
      d == null ? '-' : (d.inMicroseconds / 1000).toStringAsFixed(0);

  /// Sınıf -> (model adı -> o modelin bu sınıftaki tespitleri).
  Map<String, Map<String, List<Detection>>> _byClass() {
    final result = <String, Map<String, List<Detection>>>{};

    for (final entry in entries) {
      for (final detection in entry.detections) {
        result
            .putIfAbsent(detection.className, () => {})
            .putIfAbsent(entry.target.name, () => [])
            .add(detection);
      }
    }

    return result;
  }

  /// Hücre: o modelin sınıf için en yüksek güveni; birden çok kutu varsa `(xN)`.
  static String _cell(List<Detection>? detections) {
    if (detections == null || detections.isEmpty) return '-';

    final top = detections
        .map((d) => d.confidence)
        .reduce((a, b) => a > b ? a : b);

    return detections.length == 1
        ? _conf(top)
        : '${_conf(top)} (x${detections.length})';
  }

  /// `[COMPARE]` satırları: model başına ayrıntı, sınıf x model tablosu, yalnızca bazı
  /// modellerde görülen sınıflar (yanlış pozitif adayları).
  List<String> lines() {
    final names = [for (final e in entries) e.target.name];
    final out = <String>[
      '[COMPARE] $frameLabel model=${entries.length} (ham tespit: politika ve güven '
          'ölçeği uygulanmaz; her model aynı kareyi görür)',
    ];

    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      final head =
          '[COMPARE] ${i + 1}/${entries.length} ${e.target.name} '
          'sha=${e.loaded?.shortSha ?? '-'}';

      if (e.error != null) {
        out.add('$head HATA: ${e.error}');
        continue;
      }

      final list = e.detections.isEmpty
          ? 'yok'
          : e.detections
                .map((d) => '${d.className} ${_conf(d.confidence)} ${_box(d)}')
                .join('; ');

      out.add(
        '$head çıkarım=${_ms(e.inference)} ms tespit=${e.detections.length}: $list',
      );
    }

    final classes = _byClass();
    final ordered = classes.keys.toList()
      ..sort((a, b) {
        double best(String c) => classes[c]!.values
            .expand((l) => l)
            .map((d) => d.confidence)
            .reduce((x, y) => x > y ? x : y);

        return best(b).compareTo(best(a));
      });

    out.add('[COMPARE] tablo-başlık: sınıf | ${names.join(' | ')}');

    for (final className in ordered) {
      out.add(
        '[COMPARE] tablo: $className | '
        '${[for (final n in names) _cell(classes[className]![n])].join(' | ')}',
      );
    }

    out.add(
      '[COMPARE] tablo: çıkarım ms | '
      '${[for (final e in entries) e.error != null ? 'HATA' : _ms(e.inference)].join(' | ')}',
    );
    out.add(
      '[COMPARE] tablo: tespit sayısı | '
      '${[for (final e in entries) e.error != null ? 'HATA' : '${e.detections.length}'].join(' | ')}',
    );

    final okNames = [
      for (final e in entries)
        if (e.error == null) e.target.name,
    ];
    final partial = <String>[];

    for (final className in ordered) {
      final seenIn = [
        for (final n in okNames)
          if (classes[className]!.containsKey(n)) n,
      ];

      if (seenIn.isNotEmpty && seenIn.length < okNames.length) {
        partial.add('$className (${seenIn.join(', ')})');
      }
    }

    out.add(
      partial.isEmpty
          ? '[COMPARE] tüm modellerde aynı sınıf kümesi görüldü'
          : '[COMPARE] yalnızca bazı modellerde: ${partial.join('; ')}',
    );

    return out;
  }
}

/// Aynı kareyi sırayla birden çok modelden geçirir. Her model için ayrı dedektör
/// oluşturulur ve işi bitince kapatılır (aynı anda tek model bellekte).
class ModelComparison {
  final ObjectDetectorPort Function(String assetPath) _detectorFor;
  final void Function(String line) _log;

  /// Zamanlanan çalıştırma sayısı (ilkinin tespitleri raporlanır, süre ortancadır).
  final int runs;

  ModelComparison({
    required ObjectDetectorPort Function(String assetPath) detectorFor,
    required void Function(String line) log,
    this.runs = 3,
  }) : _detectorFor = detectorFor,
       _log = log;

  Future<ModelComparisonReport> run({
    required Uint8List jpeg,
    required String frameLabel,
    required List<BenchTarget> targets,
  }) async {
    final entries = <ModelComparisonEntry>[];

    for (final target in targets) {
      entries.add(await _one(target, jpeg));
    }

    final report = ModelComparisonReport(
      entries: entries,
      frameLabel: frameLabel,
    );

    report.lines().forEach(_log);

    return report;
  }

  Future<ModelComparisonEntry> _one(BenchTarget target, Uint8List jpeg) async {
    final detector = _detectorFor(target.assetPath);

    try {
      await detector.initialize();

      final times = <Duration>[];
      List<Detection> first = const [];

      for (var i = 0; i < runs; i++) {
        final result = await detector.detect(jpeg);

        if (result == null) throw StateError('model meşgul, kare reddedildi');

        times.add(result.timings.inference);

        if (i == 0) {
          first = [...result.detections]
            ..sort((a, b) => b.confidence.compareTo(a.confidence));
        }
      }

      return ModelComparisonEntry(
        target: target,
        loaded: detector is LoadedModelSource
            ? (detector as LoadedModelSource).loadedModel
            : null,
        detections: first,
        inference: LatencyStats.from(times).p50,
      );
    } catch (error) {
      return ModelComparisonEntry(
        target: target,
        loaded: detector is LoadedModelSource
            ? (detector as LoadedModelSource).loadedModel
            : null,
        error: '$error',
      );
    } finally {
      try {
        await detector.dispose();
      } catch (_) {}
    }
  }
}
