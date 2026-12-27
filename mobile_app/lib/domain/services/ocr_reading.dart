import 'ocr_text_choice.dart';
import 'text_layout.dart';

/// Lines the recognizer is less sure of than this are not read aloud. Start
/// value: not measured on real labels yet (see the `güven` numbers in the log).
const double kMinLineConfidence = 0.5;

/// What the OCR read in one frame.
class OcrReading {
  /// Only the lines the recognizer is sure of; this is what is spoken.
  final String text;

  /// Every line, also the unsure ones. For SAFETY checks only (allergen
  /// words): a word in an unsure line must not be lost silently.
  final String allText;

  /// What the allergen check looks at: [allText], or with several frames the
  /// lines of all of them.
  final String safetyText;

  /// Several frames were read and too many words differed (`voteReadings`).
  final bool disputed;

  const OcrReading(
    this.text, {
    String? allText,
    String? safetyText,
    this.disputed = false,
  }) : allText = allText ?? text,
       safetyText = safetyText ?? allText ?? text;

  /// Word-like text was left out of [text], or the frames disagreed about it.
  bool get hasUnclear =>
      disputed || readableCharacters(allText) > readableCharacters(text);
}

/// Splits [lines] by confidence. No confidence (iOS) or 0 (the recognizer does
/// not report one) counts as sure, so nothing is hidden without a reason.
OcrReading readingFromLines(
  List<TextLineBox> lines, {
  TextLayoutSorter sorter = const TextLayoutSorter(),
}) {
  bool sure(TextLineBox line) {
    final confidence = line.confidence;

    return confidence == null ||
        confidence <= 0 ||
        confidence >= kMinLineConfidence;
  }

  return OcrReading(
    sorter.text(lines.where(sure).toList()),
    allText: sorter.text(lines),
  );
}
