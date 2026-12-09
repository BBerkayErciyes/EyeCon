import 'allergen_text_scan.dart' show foldTurkish;

/// What the user can ask for by voice. [sos] never calls anyone: an emergency
/// call starts only from the glasses button, so it just tells the user that.
enum VoiceCommand {
  recognizeObjects,
  readText,
  repeat,
  status,
  start,
  stop,
  sos,
}

// Whole words or phrases, folded (no Turkish letters). Both languages at once:
// no phrase means something else in the other one.
const _cancel = [
  'vazgec',
  'vazgectim',
  'iptal',
  'hayir',
  'cancel',
  'never mind',
];

const _sos = [
  'sos',
  's o s',
  'imdat',
  'acil',
  'yardim et',
  'yardim edin',
  'emergency',
  'help me',
];

const _repeat = [
  'tekrar',
  'tekrarla',
  'yinele',
  'son sonuc',
  'son sonucu',
  'repeat',
  'again',
  'last result',
];

const _objects = [
  'nesne',
  'nesneyi',
  'nesneler',
  'nesneleri',
  'tani',
  'ne var',
  'neler var',
  'ne goruyorsun',
  'object',
  'objects',
  'recognize',
  'recognise',
  'what is in front',
  'whats in front',
  'what do you see',
];

const _text = [
  'metin',
  'metni',
  'yazi',
  'yaziyi',
  'barkod',
  'barkodu',
  'oku',
  'text',
  'barcode',
  'read',
];

const _status = [
  'durum',
  'durumu',
  'pil',
  'sarj',
  'bagli mi',
  'status',
  'battery',
  'connected',
];

// Stopping also stops the obstacle warnings: the sentence must be nothing but
// the command, so "okumayı durdur" or "durdurma" does not match.
const _start = ['baslat', 'basla', 'start'];
const _stop = ['durdur', 'dur', 'stop'];
const _filler = {'eyecon', 'lutfen', 'please'};

/// The command in what the speech recognizer heard: its guesses, best first.
/// Null when no guess is a command, or it could mean two different ones.
VoiceCommand? parseVoiceCommand(Iterable<String> guesses) {
  for (final guess in guesses) {
    final words = foldTurkish(guess)
        .replaceAll(RegExp("['’]"), '')
        .split(RegExp('[^a-z0-9]+'))
        .where((w) => w.isNotEmpty && !_filler.contains(w))
        .join(' ');

    bool has(List<String> phrases) =>
        phrases.any((p) => ' $words '.contains(' $p '));

    if (has(_sos)) return VoiceCommand.sos;
    if (has(_cancel)) return null;
    if (_start.contains(words)) return VoiceCommand.start;
    if (_stop.contains(words)) return VoiceCommand.stop;
    // Before reading: "son sonucu oku" is not a new reading.
    if (has(_repeat)) return VoiceCommand.repeat;

    final found = [
      if (has(_objects)) VoiceCommand.recognizeObjects,
      if (has(_text)) VoiceCommand.readText,
      if (has(_status)) VoiceCommand.status,
    ];

    if (found.length > 1) return null;
    if (found.isNotEmpty) return found.single;
  }

  return null;
}
