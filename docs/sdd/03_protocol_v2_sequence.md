# SDD-03 Protokol v2 ardışık diyagramı

Kaynak: `docs/device_protocol_v2.md` (mesaj tablosu §2, el sıkışma §3, kararlar §7). Telefon tarafı kodlama/çözme
`mobile_app/lib/data/device/device_protocol_v2.dart`, istemci `websocket_client_link.dart`, mod portu `ws_mode_port.dart`,
kare/FRAME_DONE `ws_device_ports.dart`. Gözlük `ws://192.168.4.1:8765/ws` adresinde sunucudur, telefon istemcidir.

## El sıkışma ve mod

```mermaid
sequenceDiagram
  participant G as Gözlük (ESP32)
  participant P as Telefon (WebSocketClientLink)
  G->>P: HELLO (protoVersion, minCompatible, caps, firmware)
  alt sürümler uyumlu
    P->>G: HELLO_ACK (status 0)
    G->>P: MODE_STATE (cause 0 boot veya 4 sync)
    Note over P: cause=0 ise telefon UserSettings.lastUserMode ile MODE_SET gönderir
    G->>P: STATUS, STREAM_STATE, TOF akışı başlar
  else uyumsuz
    P->>G: HELLO_ACK (status 1)
    P-->>G: WebSocket kapat 4001 protocol_mismatch
    Note over P: durum = incompatible, yeniden bağlanma yok
  end
  Note over G,P: 3 sn içinde HELLO_ACK/HELLO gelmezse kapatılır
  P->>G: MODE_SET (userMode 0 Home, 1 Saver, 2 Full)
  G->>P: MODE_STATE (cause 1 phone)
  Note over P: Yalnız cause=1 (phone) ve cause=4 (sync) MODE_SET yanıtı sayılır, bekleme 2 sn (WsModePort.setTimeout)
  G->>P: MODE_STATE (cause 2 button / 3 override)
  Note over G,P: cause: 0 boot, 1 phone, 2 button, 3 override (başlangıç ve bitiş), 4 sync (geçersiz MODE_SET yanıtı dahil)
```

## Kare, yakalama, düğme, SOS

```mermaid
sequenceDiagram
  participant G as Gözlük
  participant P as Telefon
  Note over G,P: Saver ve istek kareleri: FRAME_DONE ile onaylı. Full: onay yok
  G->>P: FRAME (seq, reason 0 saver / 1 full / 2 istek, requestId)
  P->>G: FRAME_DONE (seq)  [yalnız Saver ve istek kareleri]
  P->>G: CAPTURE_REQUEST (resolution 0 QVGA / 1 VGA / 2 SVGA, requestId >= 1)
  G->>P: FRAME (reason 2, requestId yankılanır)
  Note over P: captureFrame: yalnız aynı requestId kabul edilir, zaman aşımı 2 sn (nesne tanıma; metin okuma 4 sn)
  G->>P: BUTTON_EVENT (button, gesture 0 tek / 1 çift / 2 üçlü)
  Note over P: tek = nesne tanıma, çift = metin okuma (ButtonActionController)
  G->>P: SOS_EVENT (attempt 1)
  G-->>P: SOS_EVENT (attempt 2..10, her 1 sn, ACK gelene kadar)
  P->>G: SOS_ACK (outcome 0 arandı / 1 iOS onay bekliyor / 2 başarısız)
  Note over G: ACK gelince tekrar durur, sonuca göre titreşim
```

Not: SRS'te çerçeve aktarımı için 2 sn (UC-03 2a, P-02), uygulamada yakalama zaman aşımı 2 sn (nesne tanıma; metin okuma 4 sn)
(`recognition_controller.dart` ve `text_reading_controller.dart` `frameTimeout`); donanımda ölçülmedi
(`docs/srs_v1_1_notes.md` §3). Full mod hedefi SRS'te 20 fps, protokolde `fpsMax` varsayılan 10, üst sınır 15
(`docs/srs_v1_1_notes.md` §4). ToF iletimi protokolde her yan için 100 ms (SRS: 15 Hz).
