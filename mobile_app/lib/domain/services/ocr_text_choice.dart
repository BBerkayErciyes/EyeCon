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
String chooseOcrText(String original, String enhanced) {
  final gained = readableCharacters(enhanced);

  if (gained == 0) return original;

  return gained >= readableCharacters(original) * kEnhancedTextGain
      ? enhanced
      : original;
}
