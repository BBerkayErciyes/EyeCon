import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/ocr/external_fixture_source.dart';

void main() {
  group('isValidFixtureName', () {
    test('real fixture names are valid', () {
      for (final name in [
        'ean13_w30',
        'upca_rot90',
        'ean13_w30_blur_noise',
        'a-b.c_D1',
      ]) {
        expect(isValidFixtureName(name), isTrue, reason: name);
      }
    });

    test('path traversal, separators, absolute paths and empty are not', () {
      for (final name in [
        '',
        '../x',
        '..',
        'a..b',
        'a/b',
        'a\\b',
        '/etc/x',
        'C:\\x',
        'C:x',
        'a b',
        'x\n',
      ]) {
        expect(isValidFixtureName(name), isFalse, reason: name);
      }
    });
  });

  test('image() rejects an invalid name before touching the disk', () async {
    final source = ExternalBarcodeFixtureSource();

    for (final name in ['../x', 'a/b', 'a\\b', '']) {
      await expectLater(source.image(name), throwsArgumentError);
    }
  });
}
