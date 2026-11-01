> **Superseded by [`device_protocol_v2.md`](device_protocol_v2.md).** The phone app now speaks v2 only; the firmware in `embedded_esp32/` still implements v1 until its v2 work lands.

# EyeCon ESP32 ↔ Telefon Protokolü (v1)

- **Topoloji:** Telefon hotspot açar ve WebSocket **sunucusudur**. ESP32 istemcidir ve
  `ws://<hotspot ağ geçidi>:8765/ws` adresine bağlanır (ESP32'de `WiFi.gatewayIP()`; keşif gerekmez).
- **Taşıma:** Yalnızca binary WebSocket mesajları. Sunucu 5 sn'de bir ping gönderir.
- **Bayt sırası:** Little-endian. Her mesaj `[tür:1][yük]`.
- **Zaman:** Cihaz saati (`deviceMs`, açılıştan beri ms) yalnızca tanılama içindir. Telefon, mesajı
  aldığı anı kullanır; saat senkronizasyonu gerekmez. Bu yüzden her FRAME çekim anındaki ToF değerlerini taşır.
- **Mesafe alanı:** `0xFFFF` = okuma yok.

## ESP32 → Telefon

| Tür | Ad | Yük |
|---|---|---|
| `0x01` | HELLO | `u8 protokolSürümü`, `utf8 firmware` |
| `0x02` | TOF | `u8 taraf (0 sol, 1 sağ)`, `u8 durum (0 geçerli, 1 menzil dışı, 2 geçersiz)`, `u16 mm`, `u32 deviceMs` |
| `0x03` | FRAME | `u32 seq`, `u32 deviceMs`, `u16 tofSolMm`, `u16 tofSağMm`, `u16 genişlik`, `u16 yükseklik`, `JPEG...` |
| `0x04` | STATUS | `u8 pil % (255 = bilinmiyor)`, `i8 rssi dBm` |

## Telefon → ESP32

| Tür | Ad | Yük |
|---|---|---|
| `0x81` | HAPTIC | `u8 taraf (0 sol, 1 sağ, 2 ikisi)`, `u8 desen (0 pulse, 1 doublePulse, 2 rapid, 3 continuous)`, `u8 şiddet`, `u16 süreMs` |
| `0x82` | CAPTURE_REQUEST | `u8 çözünürlük (0 QVGA, 1 VGA, 2 SVGA)` |
| `0x83` | FRAME_DONE | `u32 seq` |

## Firmware kuralları

- **Geri basınç:** Aynı anda en fazla 1 FRAME "uçuşta". Yeni kare, önceki için `FRAME_DONE` gelene kadar
  (veya ~1 sn zaman aşımına kadar) gönderilmez.
- **Refleks:** Bir taraftaki ToF 0.5 m altına inince (bırakma eşiği 0.6 m) firmware telefonu beklemeden
  o taraftaki motoru `rapid` desenle titretir. Wi-Fi koparsa kullanıcı korumasız kalmaz.
  Referans uygulama: `embedded_esp32/` (eşikler `config.h`).
- **Bağlantı:** Kopunca sabit 2 sn aralıkla yeniden bağlan (Wi-Fi için 5 sn); bağlanınca önce HELLO gönder.
  Ping/pong ile sessiz kopmalar algılanır (ESP32 15 sn'de bir, telefon 5 sn'de bir ping atar).
- **Sürüm:** `HELLO` sürümü şimdilik yalnızca bilgi içindir; telefon uyuşmazlık kontrolü yapmaz.
