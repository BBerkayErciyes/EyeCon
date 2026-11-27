# SDD-02 Device modu bağlantı durum makinesi

`DeviceConnectionState` (`mobile_app/lib/domain/ports/device_ports.dart`) değerleri: `listening`, `connected`,
`incompatible`, `networkFailed`. WebSocket tarafını `WebSocketClientLink`
(`mobile_app/lib/data/device/websocket_client_link.dart`), Wi-Fi katılımını `DeviceSignalSource`
(`.../device_signal_source.dart`) yönetir; katılma Android'de `NetworkJoiner.kt` ile yapılır
(`mobile_app/android/app/src/main/kotlin/com/example/mobile_app/NetworkJoiner.kt`, Dart köprüsü
`data/device/android_network_adapter.dart`).

```mermaid
stateDiagram-v2
  [*] --> listening: start() / ağa katıl
  listening --> listening: bağlanma veya el sıkışma başarısız<br/>geri çekilme 0.5, 1, 2, 5, 10 sn
  listening --> connected: HELLO alındı, uyumlu, HELLO_ACK(0) gönderildi
  connected --> listening: kapandı / liveness 12 sn mesaj yok
  listening --> incompatible: sürüm uyumsuz<br/>HELLO_ACK(1) + kapatma 4001 protocol_mismatch
  connected --> incompatible: aynı (HELLO ile uyumsuzluk)
  incompatible --> listening: retry()
  listening --> networkFailed: katılma 3 denemede başarısız<br/>veya kayıp sonrası 5 dk içinde 5 yeniden katılma aşıldı
  connected --> networkFailed: ağ kaybı sonrası yeniden katılma hakkı bitti
  networkFailed --> listening: retry() ("Yeniden dene")<br/>sayaçlar sıfırlanır, önce ağa katıl
  listening --> [*]: stop()
  connected --> [*]: stop()
```

## Katılma ve yeniden katılma kuralları

```mermaid
flowchart TD
  S["start(): kayıtlı bilgiler (PairedDeviceStore.credentials)"] --> J["_join: NetworkJoiner.join"]
  J -->|joined| W["WebSocket bağlan (ws://192.168.4.1:8765/ws)"]
  J -->|unavailable / timeout / denied| R{"joinFailures >= maxJoinAttempts (3)?"}
  R -->|hayır| T["joinRetryDelays: 3 sn, 6 sn sonra tekrar"]
  T --> J
  R -->|evet| NF["networkFailed (asistan bir kez söyler)"]
  J -->|unsupported / invalid| E["DeviceSetupException (başlatma hatası)"]
  W -->|ağ lost| L["lostRejoinAfter 15 sn bekle"]
  L --> B{"rejoinWindow 5 dk içinde maxRejoins (5) aşıldı mı?"}
  B -->|hayır| J
  B -->|evet| NF
  NF -->|retry| J
```

Sabitler: `maxJoinAttempts=3`, `joinRetryDelays=[3 sn, 6 sn]`, `lostRejoinAfter=15 sn`, `maxRejoins=5`,
`rejoinWindow=5 dk` (`DeviceSignalSource` kurucusu); `connectTimeout=5 sn`, `handshakeTimeout=3 sn`,
`livenessTimeout=12 sn`, `backoff=[0.5, 1, 2, 5, 10 sn]` (`WebSocketClientLink` kurucusu); 4001 =
`WebSocketClientLink.mismatchCloseCode`. `EYECON_NET=none` ağ katılımını atlar (`skipNetwork`).
Kritik pil sonrası SOS penceresi için `criticalReconnectInterval=2 sn`, `criticalReconnectWindow=60 sn`.

Not: Protokol belgesi 3 sn el sıkışma zaman aşımı ve 4001 kodunu aynen verir (`docs/device_protocol_v2.md` §3);
SRS metninde bu sayılar yer almadığı için karşılaştırma yapılamadı.

## Dokunmasız yeniden bağlanma kuralı (eklendi 2026-11-27)

**Cihaz modunda yeniden bağlanma kullanıcı dokunuşu istemez; başarısızlıkta sesli bilgi verilir.**

Gerekçe: gözlüğü takan kullanıcı görme engellidir. Kopup geri gelen gözlüğe telefon kendi bağlanmalı ve sesle haber vermelidir; "Yeniden dene", "Bağlan" ya da bir sistem penceresinde onay gerektiren bir adım kabul edilebilir bir tek yol olamaz. Düğme yalnız yedek olarak kalabilir.

Bu kuralı bozan, ölçülmüş durumlar (2026-11-27, Android 12 telefon; ayrıntı ve öneriler raporda): `networkFailed` durumunda otomatik deneme durur ve yalnız "Yeniden dene" yeniden başlatır; "Yeniden dene" ile başlatılan `WifiNetworkSpecifier` isteği sistem penceresini ("Cihaza bağlanın, İptal / Bağlan") açtı ve pencere basılmadan kapanınca yeni pencereler çıktı. Kartın uykusuz kopup dönmesinde (59 sn) pencere görülmedi, ama bu tek bir gözlemdir. Bunlar **henüz düzeltilmedi**; bu not kuralı koyar, kodu değiştirmez.
