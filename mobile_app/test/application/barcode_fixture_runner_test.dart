import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/application/diagnostics/barcode_fixture_runner.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/presentation/widgets/barcode_fixture_section.dart';

class _Source implements BarcodeFixtureSource {
  final String? text;

  _Source(this.text);

  @override
  Future<String?> manifest() async => text;

  @override
  Future<Uint8List> image(String name) async =>
      Uint8List.fromList(name.codeUnits);
}

/// Returns what the test tells it per image name (the bytes are the name).
class _Reader implements BarcodeReaderPort {
  final Map<String, List<BarcodeResult>> byName;
  final Set<String> failing;

  _Reader(this.byName, {this.failing = const {}});

  @override
  Future<List<BarcodeResult>> read(Uint8List jpegBytes) async {
    final name = String.fromCharCodes(jpegBytes);

    if (failing.contains(name)) throw StateError('boom');

    return byName[name] ?? const [];
  }

  @override
  Future<void> dispose() async {}
}

const _manifest =
    '[{"name":"a","value":"111","format":"ean13"},'
    '{"name":"b","value":"222","format":"ean13"},'
    '{"name":"c","value":"333","format":"ean13"},'
    '{"name":"d","value":"444","format":"ean8"}]';

Uint8List _same(Uint8List png) => png;

void main() {
  errorDetailTests();

  test('solved, wrong value, nothing found and error are told apart', () async {
    final lines = <String>[];
    final runner = BarcodeFixtureRunner(
      reader: _Reader(
        {
          'a': [const BarcodeResult(value: '111')],
          'b': [const BarcodeResult(value: '999')],
        },
        failing: {'d'},
      ),
      source: _Source(_manifest),
      toJpeg: _same,
      log: lines.add,
    );

    final report = (await runner.run())!;

    expect(
      [for (final r in report.rows) r.solved],
      [true, false, false, false],
    );
    expect(report.rows[1].anyFound, isTrue, reason: 'found, but not the value');
    expect(report.rows[2].anyFound, isFalse);
    expect(report.rows[3].error, startsWith('tarama:StateError'));
    expect(report.solved, 1);
    expect(report.total, 4);
    expect(report.rate, 0.25);
    expect(report.p50, isNotNull);
    expect(report.maxMs, greaterThanOrEqualTo(report.p50!));
    expect(report.summary, contains('çözülen 1/4 (%25)'));
  });

  test(
    'log lines carry variant names only, never the barcode values',
    () async {
      final lines = <String>[];

      await BarcodeFixtureRunner(
        reader: _Reader({
          'a': [const BarcodeResult(value: '111')],
        }),
        source: _Source(_manifest),
        toJpeg: _same,
        log: lines.add,
      ).run();

      expect(lines.length, 5, reason: '4 variants + summary');
      expect(lines.first, startsWith('[BARCODE-FIXTURE] a çözüldü=true'));
      expect(lines.join('\n'), isNot(contains('111')));
      expect(lines.join('\n'), isNot(contains('222')));
    },
  );

  test('missing or broken manifest gives null, no scan', () async {
    for (final text in [null, 'not json']) {
      final report = await BarcodeFixtureRunner(
        reader: _Reader({}),
        source: _Source(text),
        toJpeg: _same,
      ).run();

      expect(report, isNull);
    }
  });

  Future<void> pumpSection(WidgetTester tester, {required bool visible}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          developerOptionsVisibleProvider.overrideWithValue(visible),
          barcodeReaderProvider.overrideWithValue(
            _Reader({
              'a': [const BarcodeResult(value: '111')],
            }),
          ),
          barcodeFixtureSourceProvider.overrideWithValue(_Source(_manifest)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BarcodeFixtureSection(toJpeg: _same),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('hidden for normal users (developer options off)', (
    tester,
  ) async {
    await pumpSection(tester, visible: false);

    expect(find.text('Barkod fixture ölçümü'), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('developer: button runs the fixtures and lists the table', (
    tester,
  ) async {
    await pumpSection(tester, visible: true);

    expect(find.text('Barkod fixture ölçümü'), findsOneWidget);

    await tester.tap(find.byType(OutlinedButton));
    await tester.pumpAndSettle();

    expect(find.textContaining('Özet: çözülen 1/4'), findsOneWidget);
    expect(find.textContaining('a | çözüldü | '), findsOneWidget);
    expect(find.textContaining('b | çözülmedi | '), findsOneWidget);
    expect(find.textContaining('111'), findsNothing, reason: 'no values shown');
  });
}

class _FailingSource implements BarcodeFixtureSource {
  final Object error;

  _FailingSource(this.error);

  @override
  Future<String?> manifest() async => '[{"name":"a","value":"111"}]';

  @override
  Future<Uint8List> image(String name) async => throw error;
}

void errorDetailTests() {
  test(
    'error names the failing step, the type and a short safe message',
    () async {
      final lines = <String>[];
      final path =
          '/storage/emulated/0/Android/data/x/files/barcode_fixtures/a.png';

      final fileFail = (await BarcodeFixtureRunner(
        reader: _Reader({}),
        source: _FailingSource(
          PathAccessException(path, const OSError('Permission denied', 13)),
        ),
        log: lines.add,
      ).run())!;

      expect(
        fileFail.rows.single.error,
        startsWith('dosya:PathAccessException: '),
      );
      expect(fileFail.rows.single.error, isNot(contains('/storage')));
      expect(fileFail.rows.single.error, contains('[yol]'));
      expect(lines.first, contains('hata=dosya:PathAccessException'));

      final pngFail = (await BarcodeFixtureRunner(
        reader: _Reader({}),
        source: _Source('[{"name":"a","value":"111"}]'),
        toJpeg: (png) => throw const FormatException('bad png'),
      ).run())!;

      expect(pngFail.rows.single.error, startsWith('png:FormatException: '));

      final scanFail = (await BarcodeFixtureRunner(
        reader: _Reader({}, failing: {'a'}),
        source: _Source('[{"name":"a","value":"111"}]'),
        toJpeg: _same,
      ).run())!;

      expect(scanFail.rows.single.error, startsWith('tarama:StateError: '));
    },
  );

  test('long messages are cut at ~80 characters, digit runs are masked', () {
    final text = describeFixtureError('tarama', StateError('x' * 300));

    expect(text.length, lessThan(140));
    expect(
      describeFixtureError('png', StateError('kod 8690000000001 hata')),
      contains('[sayı]'),
    );
    expect(
      describeFixtureError('png', StateError('kod 8690000000001')),
      isNot(contains('8690')),
    );
  });
}
