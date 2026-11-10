import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mobile_app/data/vision/isolate_frame_quality.dart';
import 'package:mobile_app/domain/services/frame_quality.dart';

const _fixtureDir = 'test/fixtures/barcodes';

/// Not sharp or not well lit on purpose (named in the fixture manifest).
const _degraded = {
  'ean13_blur.png',
  'ean13_lowcontrast.png',
  'ean13_w30_blur_noise.png',
};

Uint8List _luma(img.Image image) {
  final out = Uint8List(image.width * image.height);
  var i = 0;

  for (final p in image) {
    out[i++] = (image.numChannels == 1 ? p.r : img.getLuminance(p))
        .round()
        .clamp(0, 255);
  }

  return out;
}

FrameQuality _analyze(img.Image image) =>
    analyzeLuma(_luma(image), image.width, image.height);

img.Image _load(String name) => img
    .decodePng(File('$_fixtureDir/$name').readAsBytesSync())!
    .convert(numChannels: 3);

/// Every pixel scaled to [factor] of its value.
img.Image _darken(img.Image source, double factor) {
  final out = source.clone();

  for (final p in out) {
    p
      ..r = p.r * factor
      ..g = p.g * factor
      ..b = p.b * factor;
  }

  return out;
}

/// A white block covering [share] of the frame height (a reflection).
img.Image _glare(img.Image source, double share) {
  final out = source.clone();
  final rows = (out.height * share).round();

  img.fillRect(
    out,
    x1: 0,
    y1: 0,
    x2: out.width,
    y2: rows,
    color: img.ColorRgb8(255, 255, 255),
  );

  return out;
}

Uint8List _flat(int w, int h, int value) =>
    Uint8List(w * h)..fillRange(0, w * h, value);

void main() {
  final sharp = [
    for (final f in Directory(_fixtureDir).listSync().whereType<File>())
      if (f.path.endsWith('.png') &&
          !_degraded.contains(f.uri.pathSegments.last))
        f.uri.pathSegments.last,
  ];

  test('there are sharp fixtures to check', () {
    expect(sharp.length, greaterThanOrEqualTo(15));
  });

  for (final name in sharp) {
    test('sharp fixture $name is ok', () {
      final q = _analyze(_load(name));

      expect(q.kind, FrameQualityKind.ok, reason: '$q');
    });
  }

  test('blurred derivative of a sharp fixture is blurry', () {
    final base = _load('ean13_w50.png');
    final blurred = img.gaussianBlur(base.clone(), radius: 8);

    final before = _analyze(base);
    final after = _analyze(blurred);

    expect(after.kind, FrameQualityKind.blurry, reason: '$after');
    expect(after.blurScore, lessThan(before.blurScore / 4));
  });

  test('blur score falls as blur grows', () {
    final base = _load('code128_w80.png');
    final s0 = _analyze(base).blurScore;
    final s1 = _analyze(img.gaussianBlur(base.clone(), radius: 2)).blurScore;
    final s2 = _analyze(img.gaussianBlur(base.clone(), radius: 6)).blurScore;

    expect(s0, greaterThan(s1));
    expect(s1, greaterThan(s2));
  });

  test('darkened derivative is dark, and not reported as blurry', () {
    final dark = _analyze(_darken(_load('ean13_w50.png'), 0.2));

    expect(dark.kind, FrameQualityKind.dark, reason: '$dark');
    expect(dark.meanBrightness, lessThan(kDarkMeanMax));
  });

  test('glare derivative is glare', () {
    final glare = _analyze(_glare(_load('ean13_w50.png'), 0.5));

    expect(glare.kind, FrameQualityKind.glare, reason: '$glare');
    expect(glare.glareRatio, greaterThan(kGlareRatioMax));
  });

  test('a small reflection stays below the glare limit', () {
    final q = _analyze(_glare(_load('ean13_w50.png'), 0.1));

    expect(q.hasGlare, isFalse, reason: '$q');
  });

  test('an all-white frame is glare, not blur', () {
    final q = analyzeLuma(_flat(100, 100, 255), 100, 100);

    expect(q.kind, FrameQualityKind.glare);
    expect(q.isBlurry, isFalse);
  });

  test('a flat mid-gray frame is blurry (no edges)', () {
    final q = analyzeLuma(_flat(100, 100, 128), 100, 100);

    expect(q.blurScore, 0);
    expect(q.kind, FrameQualityKind.blurry);
  });

  test('all black is dark', () {
    final q = analyzeLuma(Uint8List(64 * 64), 64, 64);

    expect(q.kind, FrameQualityKind.dark);
  });

  test('degenerate input does not throw', () {
    expect(analyzeLuma(Uint8List(0), 0, 0).blurScore, 0);
    expect(analyzeLuma(Uint8List(2), 2, 1).blurScore, 0);
    expect(analyzeLuma(Uint8List(9), 3, 3).blurScore, 0);
  });

  test('downscaleLuma keeps small images and reduces large ones', () {
    final small = downscaleLuma(Uint8List(10 * 10), 10, 10);

    expect((small.width, small.height), (10, 10));

    final big = downscaleLuma(Uint8List(640 * 480), 640, 480);

    expect(big.width, lessThanOrEqualTo(kQualityAnalysisMaxSide));
    expect(big.height, lessThanOrEqualTo(kQualityAnalysisMaxSide));
    expect(big.luma.length, big.width * big.height);
  });

  test('half the capture resolution is still ok', () {
    final base = _load('ean13_w50.png');
    final half = img.copyResize(base, width: base.width ~/ 2);

    expect(_analyze(base).kind, FrameQualityKind.ok);
    expect(
      _analyze(half).kind,
      FrameQualityKind.ok,
      reason: '${_analyze(half)}',
    );
  });

  test('JPEG path (what the isolate runs) classifies like the luma path', () {
    final base = _load('ean13_w50.png');
    final jpeg = Uint8List.fromList(img.encodeJpg(base, quality: 90));
    final viaJpeg = measureJpegQuality(jpeg)!;

    expect(viaJpeg.kind, FrameQualityKind.ok, reason: '$viaJpeg');

    final blurJpeg = Uint8List.fromList(
      img.encodeJpg(img.gaussianBlur(base.clone(), radius: 8), quality: 90),
    );

    expect(measureJpegQuality(blurJpeg)!.kind, FrameQualityKind.blurry);
    expect(measureJpegQuality(Uint8List.fromList([1, 2, 3])), isNull);
  });

  test(
    'IsolateFrameQuality measures in a background isolate and times it',
    () async {
      final base = _load('ean13_w50.png');
      final jpeg = Uint8List.fromList(img.encodeJpg(base, quality: 90));
      final measure = await const IsolateFrameQuality().measure(jpeg);

      expect(measure, isNotNull);
      expect(measure!.quality.kind, FrameQualityKind.ok);
      expect(measure.ms, greaterThanOrEqualTo(0));
      expect(await const IsolateFrameQuality().measure(Uint8List(5)), isNull);
    },
  );
}
