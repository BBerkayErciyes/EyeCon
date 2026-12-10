# EyeCon Gözlük Firmware'i (ESP32-S3)

Seeed XIAO ESP32-S3 Sense üzerinde çalışır (PlatformIO, Arduino çatısı).
Telefon uygulaması (`mobile_app`, `EYECON_ENV=device`) ile konuşma kuralları
[`docs/device_protocol.md`](../docs/device_protocol.md) dosyasındadır.

## Ne yapar?

- İki VL53L1X (sol/sağ) ile ~20 Hz mesafe ölçer ve her ölçümü telefona yollar.
- En yakın mesafe **2 m** altına inince VGA JPEG kare gönderir. Aynı anda tek kare
  uçuştadır; telefon `FRAME_DONE` gönderince (veya 1 sn zaman aşımında) sıradaki gider.
- Mesafe **50 cm** altına inince telefonu beklemeden o taraftaki motoru titretir
  (refleks). Wi-Fi koparsa da çalışır.
- Telefondan gelen `HAPTIC`, `CAPTURE_REQUEST` ve `FRAME_DONE` mesajlarını işler.
- Wi-Fi veya WebSocket koparsa kendiliğinden yeniden bağlanır.

## Kurulum

1. `src/secrets.example.h` dosyasını `src/secrets.h` olarak kopyalayıp telefonun
   **hotspot adı ve parolasını** yazın (`secrets.h` git'te izlenmez).
2. Telefonda hotspot'u açın; uygulamada Başlat'a basarak (device ortamı)
   WebSocket sunucusunu açın.
3. Derleme ve yükleme:
   ```
   pio run -t upload
   pio device monitor
   ```

ESP32 sunucu adresini kendisi bulur: hotspot ağ geçidi IP'si (`WiFi.gatewayIP()`),
port `8765`, yol `/ws`.

## Pin haritası (`src/config.h`)

Kamera, PDM mikrofon ve SD pinlerine dokunulmaz. Kablolamanız farklıysa yalnızca
`config.h` içindeki "Pinler" bölümünü değiştirin.

| İşlev | XIAO pini | GPIO |
|---|---|---|
| I2C SDA (iki VL53L1X) | D4 | 5 |
| I2C SCL (iki VL53L1X) | D5 | 6 |
| Sol VL53L1X XSHUT | D0 | 1 |
| Sağ VL53L1X XSHUT | D1 | 2 |
| DRV8833 AIN1 (sol motor, PWM) | D2 | 3 |
| DRV8833 AIN2 (sol motor, LOW) | D3 | 4 |
| DRV8833 BIN1 (sağ motor, PWM) | D8 | 7 |
| DRV8833 BIN2 (sağ motor, LOW) | D9 | 8 |
| DRV8833 nSLEEP | D10 | 9 |

İki VL53L1X aynı hatta olduğundan açılışta XSHUT ile sırayla uyandırılıp
farklı adreslere taşınır (sol `0x30`, sağ `0x31`). Kamera SCCB'si I2C1'e
alınmıştır; ToF sensörleri I2C0'dadır.

## Görevler

| Görev | Çekirdek / öncelik | İş |
|---|---|---|
| `safety` | CPU1 / 3, 10 ms periyot | İki VL53L1X, yakın engel refleksi, motorlar. Task WDT'ye kayıtlı (1 sn). |
| `loop()` | CPU1 / 1 | Wi-Fi, WebSocket, kamera. Bloklayabilir; güvenlik görevini etkilemez. |

İki görev yalnızca spinlock korumalı son ölçümleri (`latest`) ve telefon
titreşim komutları kuyruğunu (`hapticQueue`) paylaşır. ToF sensörleri ve
motorlar yalnızca güvenlik görevine aittir.

## Dosyalar

| Dosya | Sorumluluk |
|---|---|
| `main.cpp` | Güvenlik görevi (ToF + refleks + motorlar, WDT) ve `loop()` (ağ, kamera, tetikleme, durum) |
| `protocol.*` | Mesaj kodlama/çözme (Arduino'ya bağımlı değil) |
| `tof_sensors.*` | İki VL53L1X başlatma ve okuma |
| `haptics.*` | DRV8833 motorları, engellemeyen desen durum makinesi |
| `camera.*` | OV3660 JPEG yakalama, çözünürlük değiştirme |
| `link.*` | Wi-Fi + WebSocket istemcisi, yeniden bağlanma |
| `config.h` | Pinler, eşikler, zamanlamalar |

## Durum

- **Derleniyor (`pio run`), kartta henüz denenmedi.** Kart gelince pin haritası,
  güvenlik görevinin zamanlaması ve WDT davranışı donanımda doğrulanmalıdır.

## Henüz yapılmayanlar

- Pil seviyesi okunmuyor (`STATUS` içinde `255` = bilinmiyor).
- Mikrofon kullanılmıyor.
- Protokol için masaüstü birim testi yok (`native` ortamı için derleyici gerekir).

## v2 SoftAP: DHCP ağ geçidi kapalı (2026-12-11)

`v2_softap_bench` ve `hw_bench/glasses_v2_bridge` (protokol v2, gözlük SoftAP + WebSocket sunucu) açılışta
`WiFi.softAP()` sonrası DHCP sunucusunu durdurur, ağ geçidi önerisini kapatır (`OFFER_ROUTER` = 0) ve yeniden başlatır.
Neden: AP'nin interneti yok; ağ geçidi önerilince iPhone ağa bağlıyken mobil veri kullanmıyordu. Seri günlük:
`[boot] dhcp: router offer off` (hata: `[boot] dhcp: ... FAILED err=0x..`). DNS seçeneği bu IDF sürümünde (4.4,
Arduino-ESP32 2.0.17) kapatılamıyor; `192.168.4.1` bildirilir. Derleniyor (`pio run`), **kartta ve telefonda denenmedi**.
Elle test listesi: `docs/hardware_day_checklist.md` §17.
