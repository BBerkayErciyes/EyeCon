import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/voice_command.dart';

void main() {
  const heard = <String, VoiceCommand?>{
    // Objects
    'nesne tanı': VoiceCommand.recognizeObjects,
    'NESNE TANI': VoiceCommand.recognizeObjects,
    'EyeCon, nesneleri tanı lütfen.': VoiceCommand.recognizeObjects,
    'Önümde ne var?': VoiceCommand.recognizeObjects,
    "what's in front of me": VoiceCommand.recognizeObjects,
    'recognize objects': VoiceCommand.recognizeObjects,
    // Text
    'metin oku': VoiceCommand.readText,
    'Metni oku': VoiceCommand.readText,
    'yazıyı oku': VoiceCommand.readText,
    'Barkod oku': VoiceCommand.readText,
    'read text': VoiceCommand.readText,
    // Repeat wins over a new reading
    'tekrarla': VoiceCommand.repeat,
    'tekrar oku': VoiceCommand.repeat,
    'Son sonucu oku': VoiceCommand.repeat,
    'say it again': VoiceCommand.repeat,
    // Status
    'Durum': VoiceCommand.status,
    'pil ne kadar': VoiceCommand.status,
    'gözlük bağlı mı': VoiceCommand.status,
    'battery status': VoiceCommand.status,
    // Start, stop
    'Başlat': VoiceCommand.start,
    'EyeCon başlat': VoiceCommand.start,
    'Durdur': VoiceCommand.stop,
    'lütfen durdur': VoiceCommand.stop,
    'STOP': VoiceCommand.stop,
    // SOS guidance, whatever else is said
    'İmdat!': VoiceCommand.sos,
    'SOS': VoiceCommand.sos,
    'acil durum': VoiceCommand.sos,
    'yardım edin metin oku': VoiceCommand.sos,
    'sos iptal': VoiceCommand.sos,
    // Not a command
    '': null,
    '  ': null,
    'merhaba': null,
    'bugün hava nasıl': null,
    'yardım': null,
    'vazgeç': null,
    'metin oku hayır vazgeç': null,
    'nesne mi metin mi': null,
    // Whole words only
    'durumsuz': null,
    'spilt milk': null,
    'already': null,
  };

  for (final MapEntry(key: text, value: command) in heard.entries) {
    test('"$text" -> ${command?.name}', () {
      expect(parseVoiceCommand([text]), command);
    });
  }

  group('stopping needs exactly the command (obstacle warnings stop too)', () {
    for (final text in [
      'durdurma',
      'sakın durdurma',
      'okumayı durdur',
      'durdur ve devam et',
      'burada dur diyor',
      "don't stop",
    ]) {
      test(text, () {
        expect(parseVoiceCommand([text]), isNot(VoiceCommand.stop));
      });
    }
  });

  group('several guesses of the recognizer', () {
    test('the first one that is a command wins', () {
      expect(
        parseVoiceCommand(['nes netanya', 'nesne tanı', 'metin oku']),
        VoiceCommand.recognizeObjects,
      );
    });

    test(
      'a cancelled or unclear best guess is not replaced by a worse one',
      () {
        expect(parseVoiceCommand(['vazgeç', 'durdur']), isNull);
        expect(parseVoiceCommand(['nesne mi metin mi', 'metin']), isNull);
      },
    );

    test('nothing heard', () => expect(parseVoiceCommand([]), isNull));
  });
}
