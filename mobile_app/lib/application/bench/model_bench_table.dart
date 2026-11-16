import 'model_bench_runner.dart';

/// Markdown table of a model measurement, ready to paste into Trello.
/// [frame] is a ready one-line frame summary (e.g. `Kare: 640x480, 61 KB`).
/// Columns: varyant | tur | medyan ms | p95 ms | tespit | ort. güven | sınıflar.
/// The class column lets false detections (e.g. a microwave) be noted by hand.
String formatModelBenchMarkdown(List<ModelBenchRow> rows, {String? frame}) {
  String ms(Duration? d) =>
      d == null ? '-' : (d.inMicroseconds / 1000).toStringAsFixed(0);

  String cell(String text) => text.replaceAll('|', '/');

  final out = StringBuffer();

  if (frame != null) out.writeln('$frame\n');

  out
    ..writeln(
      '| varyant | tur | medyan ms | p95 ms | tespit | ort. güven | sınıflar |',
    )
    ..writeln('|---|---|---|---|---|---|---|');

  for (final row in rows) {
    if (row.failed) {
      out.writeln(
        '| ${cell(row.variant)} | ${row.round} | - | - | - | - | '
        '${cell(row.error!)} |',
      );

      continue;
    }

    out.writeln(
      '| ${cell(row.variant)} | ${row.round} | ${ms(row.median)} | '
      '${ms(row.p95)} | ${row.detectionCount} | '
      '${row.meanTopConfidence.toStringAsFixed(2)} | '
      '${cell(row.classSummary())} |',
    );
  }

  return out.toString().trimRight();
}
