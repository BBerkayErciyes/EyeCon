import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/ocr_providers.dart';
import '../../application/diagnostics/barcode_fixture_runner.dart';

/// Developer screen only: scans the fixture images pushed to the app's external
/// files folder with the production barcode reader and lists the result per
/// variant (name | solved | ms). Hidden unless developer options are visible.
class BarcodeFixtureSection extends ConsumerStatefulWidget {
  /// Test hook: replaces the PNG → JPEG conversion.
  final Uint8List Function(Uint8List png)? toJpeg;

  const BarcodeFixtureSection({super.key, this.toJpeg});

  @override
  ConsumerState<BarcodeFixtureSection> createState() => _State();
}

class _State extends ConsumerState<BarcodeFixtureSection> {
  bool _running = false;
  bool _missing = false;
  BarcodeFixtureReport? _report;

  Future<void> _run() async {
    setState(() {
      _running = true;
      _missing = false;
    });

    final runner = BarcodeFixtureRunner(
      reader: ref.read(barcodeReaderProvider),
      source: ref.read(barcodeFixtureSourceProvider),
      log: debugPrint,
      toJpeg: widget.toJpeg,
    );
    BarcodeFixtureReport? report;

    try {
      report = await runner.run();
    } catch (_) {
      report = null;
    }

    if (!mounted) return;

    setState(() {
      _running = false;
      _report = report;
      _missing = report == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(developerOptionsVisibleProvider)) {
      return const SizedBox.shrink();
    }

    final style = Theme.of(context).textTheme.bodyLarge;
    final report = _report;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 8),
            child: Text(
              'Barkod fixture ölçümü',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _running ? null : _run,
          child: Text(
            _running ? 'Ölçülüyor…' : 'Barkod fixture ölçümünü başlat',
          ),
        ),
        if (_missing)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'barcode_fixtures klasörü ya da manifest.json yok. '
              'Dosyaları adb push ile uygulamanın harici dosya klasörüne koyun.',
              style: style,
            ),
          ),
        if (report != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Özet: ${report.summary}', style: style),
          ),
          for (final row in report.rows)
            Text(
              '${row.name} | ${row.solved ? 'çözüldü' : 'çözülmedi'}'
              '${row.error == null ? '' : ' (${row.error})'} | ${row.ms} ms',
              style: style,
            ),
        ],
      ],
    );
  }
}
