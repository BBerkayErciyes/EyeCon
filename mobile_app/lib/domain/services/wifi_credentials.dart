import 'dart:convert';

enum WifiCredentialError {
  emptySsid,
  ssidTooLong,
  passphraseLength,
  passphraseCharacters,
}

/// Gözlüğün SoftAP bilgileri için WPA2-PSK kuralları: SSID 1-32 bayt,
/// parola 8-63 yazdırılabilir ASCII karakter. Alan geçerliyse hatası null'dır.
({WifiCredentialError? ssid, WifiCredentialError? passphrase})
    validateWifiCredentials({
  required String ssid,
  required String passphrase,
}) {
  WifiCredentialError? ssidError;
  WifiCredentialError? passphraseError;

  if (ssid.trim().isEmpty) {
    ssidError = WifiCredentialError.emptySsid;
  } else if (utf8.encode(ssid).length > 32) {
    ssidError = WifiCredentialError.ssidTooLong;
  }

  if (passphrase.length < 8 || passphrase.length > 63) {
    passphraseError = WifiCredentialError.passphraseLength;
  } else if (!RegExp(r'^[\x20-\x7e]+$').hasMatch(passphrase)) {
    passphraseError = WifiCredentialError.passphraseCharacters;
  }

  return (ssid: ssidError, passphrase: passphraseError);
}

/// Doğrulama hatalarının kullanıcıya okunan Türkçe metni; hata yoksa null.
/// Metin girilen değerleri (ağ adı, parola) asla içermez.
String? describeWifiCredentialErrors(
  ({WifiCredentialError? ssid, WifiCredentialError? passphrase}) errors,
) {
  final ssid = switch (errors.ssid) {
    WifiCredentialError.emptySsid => 'Gözlüğün ağ adını girin.',
    WifiCredentialError.ssidTooLong => 'Ağ adı en fazla 32 bayt olabilir.',
    _ => null,
  };
  final passphrase = switch (errors.passphrase) {
    WifiCredentialError.passphraseLength =>
      'Parola 8 ile 63 karakter arasında olmalı.',
    WifiCredentialError.passphraseCharacters =>
      'Parolada yalnızca standart harf, rakam ve işaret kullanın.',
    _ => null,
  };
  final all = [ssid, passphrase].whereType<String>().toList();

  return all.isEmpty ? null : all.join(' ');
}
