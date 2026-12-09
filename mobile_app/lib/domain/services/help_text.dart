import '../localization/app_language.dart';

/// The short spoken introduction (Yardım).
String get audioIntroText => tr(
  'EyeCon, gözlüğün gördüğünü size sesle anlatır. Ana ekranda Başlat düğmesine '
      'basınca telefon gözlüğe bağlanır. Gözlüğün düğmesine bir kez basınca '
      'önünüzdeki nesneler söylenir. İki kez basınca metin ya da barkod okunur. '
      'Üç kez basınca güç modu değişir. Üç saniye basılı tutunca acil kişiniz '
      'aranır. Yakında engel varsa gözlük titrer.',
  'EyeCon tells you what the glasses see. Press Start on the home screen to '
      'connect the phone to the glasses. Press the glasses button once to hear '
      'the objects in front of you. Press it twice to read text or a barcode. '
      'Press it three times to change the power mode. Hold it for three seconds '
      'to call your emergency contact. The glasses vibrate when an obstacle is '
      'near.',
);

/// Privacy note for the voice command: the phone's own speech service listens,
/// not EyeCon, and it may send the audio to the cloud.
String get voicePrivacyNote => tr(
  'Sesli komutta konuşmanızı telefonun kendi konuşma hizmeti dinler. Bu '
      'hizmet sesi internet üzerinden buluta gönderebilir. EyeCon sesi '
      'kaydetmez; yalnızca anlaşılan komut metnini kullanır.',
  "For a voice command, your phone's own speech service listens. That "
      'service may send the audio to the cloud over the internet. EyeCon does '
      'not record the audio; it only uses the recognised command text.',
);

/// What the glasses button does, one line each.
List<String> get glassesButtonHelp => [
  tr('Tek basış: nesne tanı', 'One press: recognise objects'),
  tr('Çift basış: metin ve barkod oku', 'Two presses: read text and barcodes'),
  tr('Üç basış: güç modunu değiştir', 'Three presses: change the power mode'),
  tr('3 saniye basılı tut: SOS', 'Hold for 3 seconds: SOS'),
];
