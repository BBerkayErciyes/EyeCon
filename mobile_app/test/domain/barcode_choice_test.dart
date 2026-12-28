import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';

BarcodeResult _code(String format) => BarcodeResult(value: '1', format: format);

void main() {
  test('only EAN-13, EAN-8, UPC-A and UPC-E are product codes', () {
    for (final format in ['ean13', 'ean8', 'upca', 'upce']) {
      expect(_code(format).isProductCode, isTrue, reason: format);
    }
    for (final format in [
      'qrCode',
      'code128',
      'code39',
      'code93',
      'itf',
      'codabar',
      'dataMatrix',
      'pdf417',
      'aztec',
      'unknown',
    ]) {
      expect(_code(format).isProductCode, isFalse, reason: format);
    }
  });

  test('product formats first, then the largest (list order)', () {
    final itf = _code('itf');
    final qr = _code('qrCode');
    final ean8 = _code('ean8');
    final ean13 = _code('ean13');

    expect(preferredBarcode([itf, qr, ean8, ean13]), same(ean8));
    expect(preferredBarcode([ean13, ean8]), same(ean13));
    expect(preferredBarcode([qr, itf]), same(qr));
    expect(preferredBarcode([]), isNull);
  });
}
