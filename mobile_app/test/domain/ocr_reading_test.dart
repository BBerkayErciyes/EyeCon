import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/ocr_reading.dart';
import 'package:mobile_app/domain/services/ocr_text_choice.dart';
import 'package:mobile_app/domain/services/text_layout.dart';

TextLineBox _line(String text, double top, double? confidence) =>
    TextLineBox(text, 0, top, 100, top + 10, confidence: confidence);

void main() {
  test('unsure lines are kept apart, order stays top to bottom', () {
    final reading = readingFromLines([
      _line('doiouhu elak', 40, 0.3),
      _line('yumuşak dokulu', 20, 0.8),
      _line('Islak havlu', 0, 0.9),
    ]);

    expect(reading.text, 'Islak havlu yumuşak dokulu');
    expect(reading.allText, 'Islak havlu yumuşak dokulu doiouhu elak');
    expect(reading.hasUnclear, isTrue);
  });

  test('no confidence (iOS) or 0 (not reported) hides nothing', () {
    final reading = readingFromLines([
      _line('Islak', 0, null),
      _line('havlu', 20, 0),
    ]);

    expect(reading.text, 'Islak havlu');
    expect(reading.hasUnclear, isFalse);
  });

  test('two readings are compared by their SURE text', () {
    const original = OcrReading('Islak havlu');
    const noisy = OcrReading('Islak', allText: 'Islak hovls doiouhu katak');

    expect(chooseOcrText(original, noisy), same(original));
  });

  test('nothing sure on either side: the longer one is kept', () {
    const original = OcrReading('', allText: 'süt');
    const enhanced = OcrReading('', allText: 'süt tozu şeker');

    expect(chooseOcrText(original, enhanced), same(enhanced));
  });
}
