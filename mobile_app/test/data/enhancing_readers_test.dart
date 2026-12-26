import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mobile_app/data/ocr/enhancing_readers.dart';
import 'package:mobile_app/data/ocr/jpeg_enhancer.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/text_reader_port.dart';
import 'package:mobile_app/domain/services/luma_enhance.dart';
import 'package:mobile_app/domain/services/ocr_text_choice.dart';

final _original = Uint8List.fromList([1]);
final _enhanced = Uint8List.fromList([2]);

Future<Uint8List?> _enhance(Uint8List _) async => _enhanced;

class _Barcodes implements BarcodeReaderPort {
  final Object original;
  final Object enhanced;
  int reads = 0;

  _Barcodes({this.original = const <BarcodeResult>[], required this.enhanced});

  @override
  Future<List<BarcodeResult>> read(Uint8List jpegBytes) async {
    reads++;

    final result = identical(jpegBytes, _enhanced) ? enhanced : original;

    return result is List<BarcodeResult> ? result : throw result;
  }

  @override
  Future<void> dispose() async {}
}

class _Texts implements TextReaderPort {
  final String original;
  final Object enhanced;

  _Texts(this.original, this.enhanced);

  @override
  Future<OcrReading> readText(Uint8List jpegBytes) async {
    if (!identical(jpegBytes, _enhanced)) return OcrReading(original);

    final result = enhanced;

    return result is String ? OcrReading(result) : throw result;
  }

  @override
  Future<void> dispose() async {}
}

int _range(Iterable<int> v) =>
    v.reduce((a, b) => a > b ? a : b) - v.reduce((a, b) => a < b ? a : b);

void main() {
  const ean = BarcodeResult(value: '8690000000001', format: 'ean13');
  const itf = BarcodeResult(value: '12345678', format: 'itf');

  group('barcode', () {
    test('original hit: no second attempt', () async {
      final inner = _Barcodes(original: [itf], enhanced: [ean]);
      final found = await EnhancingBarcodeReader(
        inner,
        enhance: _enhance,
      ).read(_original);

      expect(found, [itf]);
      expect(inner.reads, 1);
    });

    test('no original hit: the enhanced copy is read', () async {
      final inner = _Barcodes(enhanced: [itf, ean]);
      final found = await EnhancingBarcodeReader(
        inner,
        enhance: _enhance,
      ).read(_original);

      expect(found, [ean], reason: 'itf has no mandatory check digit');
    });

    test('second attempt fails: no barcode, no error', () async {
      final failing = _Barcodes(enhanced: StateError('x'));

      expect(
        await EnhancingBarcodeReader(
          failing,
          enhance: _enhance,
        ).read(_original),
        isEmpty,
      );
      expect(
        await EnhancingBarcodeReader(
          _Barcodes(enhanced: [ean]),
          enhance: (_) async => null,
        ).read(_original),
        isEmpty,
      );
    });

    test('an error on the original frame is still reported', () {
      final inner = _Barcodes(original: StateError('x'), enhanced: [ean]);

      expect(
        EnhancingBarcodeReader(inner, enhance: _enhance).read(_original),
        throwsStateError,
      );
    });
  });

  group('text', () {
    Future<String> read(String original, Object enhanced) async =>
        (await EnhancingTextReader(
          _Texts(original, enhanced),
          enhance: _enhance,
        ).readText(_original)).text;

    test('clearly more words win', () async {
      expect(await read('', 'İçindekiler süt'), 'İçindekiler süt');
      expect(await read('süt', 'süt tozu, şeker'), 'süt tozu, şeker');
    });

    test('equal, small gain or noise keeps the original', () async {
      expect(await read('süt tozu', 'sut tozu'), 'süt tozu');
      expect(await read('buğday unu', 'buğday unuu'), 'buğday unu');
      expect(await read('', '. | , i'), '');
    });

    test('second attempt fails: original text', () async {
      expect(await read('süt', StateError('x')), 'süt');
    });

    test('Turkish letters and digits count, single characters do not', () {
      expect(readableCharacters('şeğ 12 a . 3'), 5);
    });
  });

  group('image', () {
    test('low contrast stripes are stretched, a flat noisy area is not', () {
      const w = 64;
      final stripes = Uint8List.fromList([
        for (var i = 0; i < w * w; i++) (i % w) ~/ 4 % 2 == 0 ? 90 : 160,
      ]);
      final flat = Uint8List.fromList([
        for (var i = 0; i < w * w; i++) 120 + i % 3,
      ]);

      expect(_range(stretchLocalContrast(stripes, w, w)), 255);
      expect(_range(stretchLocalContrast(flat, w, w)), lessThan(12));
    });

    test('faint bars stay clear of the noise after the enhancement', () {
      // 3 px bars, 25 luma steps of contrast, noise of up to 12 steps.
      const w = 240;
      final random = math.Random(1);
      final noisy = img.Image(width: w, height: w);

      for (final p in noisy) {
        final v = (p.x ~/ 3).isEven ? 115 : 140;

        p.r = p.g = p.b = v + random.nextInt(25) - 12;
      }

      // Contrast between bar centres divided by the spread inside the bars.
      double separation(Uint8List jpeg) {
        final image = img.decodeJpg(jpeg)!;
        final scale = image.width ~/ w;
        final groups = [<double>[], <double>[]];

        for (var y = 60; y < 180; y++) {
          for (var bar = 20; bar < 60; bar++) {
            groups[bar % 2].add(
              image
                  .getPixel((bar * 3 + 1) * scale + scale ~/ 2, y * scale)
                  .r
                  .toDouble(),
            );
          }
        }

        double mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;
        double sd(List<double> v) {
          final m = mean(v);

          return math.sqrt(mean([for (final x in v) (x - m) * (x - m)]));
        }

        return (mean(groups[1]) - mean(groups[0])) /
            (sd(groups[0]) + sd(groups[1]));
      }

      final jpeg = img.encodeJpg(noisy, quality: 95);

      expect(
        separation(enhanceBarcodeJpeg(jpeg)!),
        greaterThan(separation(jpeg) * 1.8),
      );
    });

    test('bars are averaged along their own direction, also when tilted', () {
      const w = 192;
      final random = math.Random(2);

      for (final degrees in [0, 15, 90]) {
        final a = degrees * math.pi / 180;
        double clean(int i) {
          final u = (i % w) * math.cos(a) + (i ~/ w) * math.sin(a);

          return 128 + 60 * math.sin(u * 2 * math.pi / 8);
        }

        double error(Uint8List v) {
          var sum = 0.0;

          for (var y = 40; y < 150; y++) {
            for (var x = 40; x < 150; x++) {
              sum += (v[y * w + x] - clean(y * w + x)).abs();
            }
          }

          return sum / (110 * 110);
        }

        final noisy = Uint8List.fromList([
          for (var i = 0; i < w * w; i++)
            (clean(i) + random.nextInt(61) - 30).round().clamp(0, 255),
        ]);

        expect(
          error(smoothAlongBars(noisy, w, w)),
          lessThan(error(smoothLuma(noisy, w, w)) * 0.7),
          reason: '$degrees degrees',
        );
      }
    });

    test('a shadow over half of the label is evened out', () {
      const w = 160;
      final luma = Uint8List.fromList([
        for (var i = 0; i < w * w; i++)
          ((i % w) ~/ 4 % 2 == 0 ? 60 : 200) ~/ (i % w < w ~/ 2 ? 2 : 1),
      ]);
      final out = stretchLocalContrast(luma, w, w);
      final row = out.sublist(80 * w, 81 * w);

      expect(_range(luma.sublist(80 * w, 80 * w + 40)), 70);
      expect(_range(row.take(40)), greaterThan(200));
      expect(_range(row.skip(120)), greaterThan(200));
    });

    test(
      'enhanceJpeg enlarges small frames at most 2x, never past the cap',
      () {
        Uint8List jpeg(int w, int h) =>
            img.encodeJpg(img.Image(width: w, height: h));
        (int, int) size(Uint8List? bytes) {
          final image = img.decodeJpg(bytes!)!;

          return (image.width, image.height);
        }

        expect(size(enhanceTextJpeg(jpeg(320, 240))), (640, 480));
        expect(size(enhanceTextJpeg(jpeg(600, 800))), (1200, 1600));
        expect(size(enhanceTextJpeg(jpeg(1700, 100))), (1700, 100));
      },
    );

    test('unreadable bytes give null', () {
      expect(enhanceTextJpeg(Uint8List.fromList([1, 2, 3])), isNull);
    });

    test('the low contrast barcode fixture gains contrast', () {
      final png = img.decodePng(
        File('test/fixtures/barcodes/ean13_lowcontrast.png').readAsBytesSync(),
      )!;
      final jpeg = img.encodeJpg(png.convert(numChannels: 3), quality: 90);
      double spread(Uint8List bytes) {
        final v = [
          for (final p in img.decodeJpg(bytes)!) img.getLuminance(p).toDouble(),
        ];
        final mean = v.reduce((a, b) => a + b) / v.length;

        return v.fold(0.0, (s, x) => s + (x - mean) * (x - mean)) / v.length;
      }

      final watch = Stopwatch()..start();
      final out = enhanceBarcodeJpeg(jpeg)!;

      printOnFailure('${watch.elapsedMilliseconds} ms');
      expect(spread(out), greaterThan(spread(jpeg) * 2));

      final corner = img.decodeJpg(out)!.getPixel(3, 3);

      expect(corner.g, closeTo(corner.r, 3), reason: 'grey, not red');
      expect(corner.b, closeTo(corner.r, 3), reason: 'grey, not red');
    });
  });
}
