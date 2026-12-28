import 'ocr_reading.dart';

/// The enhanced frame's text replaces the original's only when it has at least
/// this many times its readable characters. Start value.
const double kEnhancedTextGain = 1.2;

final RegExp _word = RegExp(r'\p{L}{3,}|\d{2,}', unicode: true);

/// Characters in word-like runs (3+ letters or 2+ digits). Single characters
/// and punctuation, the usual OCR noise, do not count.
int readableCharacters(String text) =>
    _word.allMatches(text).fold(0, (sum, m) => sum + m.end - m.start);

/// Picks one of two readings of the same frame; ties and small gains keep
/// [original].
///
/// Only sure lines are compared; with none on either side, all lines are.
OcrReading chooseOcrText(OcrReading original, OcrReading enhanced) {
  final sure =
      readableCharacters(original.text) + readableCharacters(enhanced.text) > 0;
  int size(OcrReading r) => readableCharacters(sure ? r.text : r.allText);
  final gained = size(enhanced);

  if (gained == 0) return original;

  return gained >= size(original) * kEnhancedTextGain ? enhanced : original;
}
