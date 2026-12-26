import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../domain/ports/barcode_reader_port.dart';

/// Where the fixtures come from (the app's external files folder on the phone,
/// a fake in tests).
abstract class BarcodeFixtureSource {
  /// Text of `manifest.json`; null when the folder or file is missing.
  Future<String?> manifest();

  Future<Uint8List> image(String name);
}

class BarcodeFixtureRow {
  final String name;

  /// The expected value was among the results.
  final bool solved;

  /// The scanner returned any barcode at all.
  final bool anyFound;
  final int ms;

  /// Short error class (no barcode data); null when the scan completed.
  final String? error;

  const BarcodeFixtureRow({
    required this.name,
    required this.solved,
    required this.anyFound,
    required this.ms,
    this.error,
  });
}

/// "stage:Type: short message" — the exception type and the first ~80 characters
/// of its message, with anything path-like (and digit runs, which could be a
/// value) masked. No file path or user data reaches the table or the log.
String describeFixtureError(String stage, Object error) {
  final raw = error.toString().replaceAll(RegExp(r'\s+'), ' ');
  final safe = raw
      .replaceAll(RegExp(r'(?:[A-Za-z]:)?[/\\][^\s]*'), '[yol]')
      .replaceAll(RegExp(r'\d{6,}'), '[sayı]');
  final cut = safe.length > 80 ? '${safe.substring(0, 80)}…' : safe;

  return '$stage:${error.runtimeType}: $cut';
}

class BarcodeFixtureReport {
  final List<BarcodeFixtureRow> rows;

  const BarcodeFixtureReport(this.rows);

  int get total => rows.length;
  int get solved => rows.where((r) => r.solved).length;

  double get rate => total == 0 ? 0 : solved / total;

  int? _percentile(int p) {
    final times = [for (final r in rows) r.ms]..sort();

    if (times.isEmpty) return null;

    return times[((p * times.length) / 100).ceil().clamp(1, times.length) - 1];
  }

  int? get p50 => _percentile(50);
  int? get maxMs => rows.isEmpty
      ? null
      : rows.map((r) => r.ms).reduce((a, b) => a > b ? a : b);

  String get summary =>
      'çözülen $solved/$total (%${(rate * 100).round()}) '
      'p50=${p50 ?? '-'} ms maks=${maxMs ?? '-'} ms';
}

/// Scans every image of a fixture folder with the PRODUCTION reader (the same
/// [BarcodeReaderPort] the app uses) and reports solved/not solved and ms per
/// variant. Variant names only: barcode values are compared, never shown or
/// logged. The reader gets a JPEG, like a camera frame.
class BarcodeFixtureRunner {
  final BarcodeReaderPort reader;
  final BarcodeFixtureSource source;
  final void Function(String line)? log;

  /// PNG → JPEG (a camera frame is a JPEG); replaceable in tests.
  final Uint8List Function(Uint8List png) toJpeg;

  BarcodeFixtureRunner({
    required this.reader,
    required this.source,
    this.log,
    Uint8List Function(Uint8List png)? toJpeg,
  }) : toJpeg = toJpeg ?? _pngToJpeg;

  static Uint8List _pngToJpeg(Uint8List png) {
    final decoded = img.decodePng(png);

    if (decoded == null) throw const FormatException('png');

    // Three channels: encodeJpg writes a 1-channel (grey) image as pure red.
    return Uint8List.fromList(
      img.encodeJpg(decoded.convert(numChannels: 3), quality: 90),
    );
  }

  /// Null when there is no usable manifest (nothing was pushed to the phone).
  Future<BarcodeFixtureReport?> run() async {
    final text = await source.manifest();

    if (text == null) return null;

    final List<dynamic> manifest;

    try {
      manifest = jsonDecode(text) as List<dynamic>;
    } catch (_) {
      return null;
    }

    final rows = <BarcodeFixtureRow>[];

    for (final entry in manifest) {
      final item = entry as Map<String, dynamic>;
      final name = item['name'] as String;
      final expected = item['value'] as String;
      final watch = Stopwatch()..start();

      // The failing step is named: dosya (read the file), png (PNG → JPEG) or
      // tarama (the barcode reader).
      var stage = 'dosya';

      try {
        final png = await source.image(name);

        stage = 'png';

        final jpeg = toJpeg(png);

        stage = 'tarama';

        final found = await reader.read(jpeg);

        watch.stop();
        rows.add(
          BarcodeFixtureRow(
            name: name,
            solved: found.any((b) => b.value == expected),
            anyFound: found.isNotEmpty,
            ms: watch.elapsedMilliseconds,
          ),
        );
      } catch (error) {
        watch.stop();
        rows.add(
          BarcodeFixtureRow(
            name: name,
            solved: false,
            anyFound: false,
            ms: watch.elapsedMilliseconds,
            error: describeFixtureError(stage, error),
          ),
        );
      }

      final row = rows.last;

      log?.call(
        '[BARCODE-FIXTURE] $name çözüldü=${row.solved} bulundu=${row.anyFound} '
        'ms=${row.ms}${row.error == null ? '' : ' hata=${row.error}'}',
      );
    }

    final report = BarcodeFixtureReport(rows);

    log?.call('[BARCODE-FIXTURE] ÖZET ${report.summary}');

    return report;
  }
}
