# Donanım bring-up raporu — 2026-11-26 (ESP32-S3 Sense, ToF/motor/anten YOK)

Kapsam: yalnız Adım 0 (salt okunur) ve Adım 1'in kart bilgisi + I2C tarama + kamera kısmı. **Wi-Fi hiç başlatılmadı**; anten takılı değil. Adım 2 (v2_camera_bench) ve Adım 3 (telefon testi) yapılmadı.

## Kart (hw_selftest, seri çıktı, 2 ardışık döngü)
| Alan | Değer |
|---|---|
| Port | COM5 (Espressif "USB JTAG/serial debug unit"); COM3/COM4 Bluetooth seri |
| Çip | ESP32-S3, revizyon 0 (`getChipRevision`), 2 çekirdek, 240 MHz |
| Flash | 8 388 608 bayt (8 MB) |
| PSRAM | 8 386 279 bayt (~8 MB), boş 8 386 215 |
| Boş heap (başlangıç) | 363 784 / 388 996 bayt |
| SDK | v4.4.7 (arduino-esp32 core, platform espressif32@6.9.0) |
| Çip sıcaklığı (temperatureRead) | döngü 1: 49,2 → 50,2 °C; döngü 2: 51,2 → 52,2 °C |

Sıcaklık, kart zaten çalışırken ve kamera yükü ~15 sn sürerken ölçüldü; "yükleme öncesi/sonrası" ≈ +1 °C. Oda sıcaklığındaki soğuk başlangıç ölçülmedi.

## I2C tarama
| Hat | Pinler | Bulunan |
|---|---|---|
| Wire (v1'de ToF hattı) | SDA 5 / SCL 6 | **hiçbiri** (0x29, 0x30, 0x31 yok — beklenen) |
| Wire1 (kamera SCCB), kamera init'inden ÖNCE | SDA 40 / SCL 39 | 0x3C |

0x3C, OV3660'ın SCCB adresidir (OV2640 olsaydı 0x30 beklenirdi).

## Kamera
- **Algılanan sensör: PID 0x3660 = OV3660, OV2640 DEĞİL.** Beklenen OV2640 PID'i 0x2642. Kod yorumları/dokümanlar OV2640 varsayıyorsa gözden geçirilmeli. (OV3660 tarafından JPEG çıktısı çalışıyor.)
- Init başarılı (PSRAM'de 2 tampon, `CAMERA_GRAB_LATEST`, JPEG kalite 12, v1 `camera.cpp` ile aynı pinler).
- Her boyut için 3 kare atıldı, sonra 20 kare ölçüldü. "Süre" = `esp_camera_fb_get()` dönüş süresi.

| Çözünürlük | Döngü | Süre ms min / medyan / maks | JPEG bayt min / medyan / maks | Hatalı boyut |
|---|---|---|---|---|
| QVGA 320x240 | 1 | 36,0 / 36,0 / 36,0 | 3509 / 3567 / 3600 | 0 |
| QVGA | 2 | 36,0 / 36,0 / 36,3 | 3349 / 3742 / 4101 | 0 |
| VGA 640x480 | 1 | 36,0 / 36,0 / **216,1** | 10061 / 10352 / **70290** | 0 |
| VGA | 2 | 35,9 / 36,0 / 36,2 | 11412 / 12395 / 12556 | 0 |
| SVGA 800x600 | 1 | 36,0 / 36,0 / 36,0 | 14707 / 14919 / 15075 | 0 |
| SVGA | 2 | 36,0 / 36,0 / 71,9 | 16190 / 16965 / **33750** | 0 |

Yorum (yalnız ölçülenle sınırlı):
- Süre çözünürlükten bağımsız ~36 ms (~28 kare/sn). Bu, sensörün kare hızına kilitli bekleme süresidir; yakalama + JPEG işleme gecikmesini ayrı ölçmez.
- JPEG boyutları çok küçük (VGA ~10–12 KB). Sahne büyük olasılıkla düz/karanlık olduğundan bu değerler gerçek sahne boyutunu temsil etmez; tek tek aykırılar (70 KB, 33 KB, 216 ms, 72 ms) var, nedeni (otomatik pozlama oturması vb.) doğrulanmadı.
- Tüm kareler istenen boyutta geldi, kayıp 0.

## Bellek sızıntı ipucu
Boş heap: başlangıç 363 784; kamera init sonrası 343 564; deinit sonrası 361 360 (döngü 1) ve 361 160 (döngü 2). Döngüler arası fark −200 bayt; 2 döngü sızıntı iddiası için yetersiz. PSRAM başlangıca döndü (8 386 215). Deinit sırasında `gdma_disconnect ... no peripheral is connected` hata günlüğü görüldü (ölçümü etkilemedi, nedeni incelenmedi).

## v1 / v2 fark tablosu (docs/device_protocol_v2.md §1, §6 + embedded_esp32/src okundu)
| Alan | v1 (repoda firmware VAR) | v2 (yalnız belge) |
|---|---|---|
| Wi-Fi | Telefon hotspot, ESP32 istasyon (`WiFi.mode(WIFI_STA)`, link.cpp:8) | ESP32 SoftAP, SSID `EyeCon-<MAC son 2 bayt HEX>`, WPA2, kanal sabit, 1 istemci |
| WebSocket | Telefon sunucu, ESP32 istemci | ESP32 sunucu `ws://192.168.4.1:8765/ws`, telefon istemci |
| Bulma | `WiFi.gatewayIP()` | Sabit adres |
| Handshake | HELLO (sürüm yok denecek kadar) | HELLO(+minCompatible, caps) → HELLO_ACK; uyuşmazlıkta kapanış 4001 |
| FRAME başlığı | 17 bayt | 21 bayt (+reason, flags, requestId) |
| STATUS | 3 bayt | 8 bayt |
| CAPTURE_REQUEST | requestId yok | +requestId |
| Yeni mesajlar | — | MODE_STATE, BUTTON_EVENT, SOS_EVENT, STREAM_STATE, MODE_SET, STREAM_CONTROL, SOS_ACK |
| Canlılık | iki yönlü ping | ESP32 5 sn ping, 12 sn sessizlik = 1001 |
| FRAME_DONE | Her kare | Yalnız Saver/on-demand; Full'de yok |

## v2 firmware durumu
**Yok.** `git branch -a` + `git log --all -- embedded_esp32`: yalnız v1 commit'leri. `spike/softap-wifi` dalı telefon tarafı SoftAP bağlayıcısı (Kotlin/Dart), firmware içermiyor. `grep HELLO_ACK|STREAM_CONTROL|softAP` embedded_esp32/src içinde eşleşme vermedi (yalnız `WIFI_STA`). Bu yüzden v2 firmware yazılması gerekir; bu turda kapsam dışı bırakıldı.

## Yapılamayanlar ve nedenleri
- Wi-Fi AP doğrulaması, Adım 2 (v2_camera_bench: HELLO/HELLO_ACK, CAPTURE→FRAME süreleri, 10/15 kare/sn akış, yeniden bağlanma, heap sızıntısı), Adım 3: anten takılı olmadığı için kullanıcı talimatıyla atlandı.
- v1 firmware ToF'suz kartta çalıştırılmadı (kural).
- Soğuk başlangıç sıcaklığı, gerçek sahne JPEG boyutu, yakalama-başına gerçek gecikme: ölçülemedi.
- Kartın önceki flash içeriği yedeklenmedi; hw_selftest yüklenerek üzerine yazıldı.

## Eklenen dosyalar
`embedded_esp32/hw_selftest/platformio.ini`, `embedded_esp32/hw_selftest/src/main.cpp`, bu rapor. Mevcut `embedded_esp32/platformio.ini` ve `lib/` dahil mevcut hiçbir dosya değişmedi (ayrı proje klasörü kullanıldı; env'i ana platformio.ini'ye eklemedim).

commit: 80ccb69

## Kamera yönü (ayna / ters) doğrulama planı
Firmware (`v2_softap_bench`): derleme bayrakları `-DCAM_HMIRROR=1` ve `-DCAM_VFLIP=1` (varsayılan 0 = sensöre dokunulmaz, eski davranış). Çalışma anında seri komut: `flip none|h|v|hv` (RAM'de tutulur, yeniden başlatınca bayrağa döner).
Telefon tarafında sağ/sol kuralı (kutu merkezi x, üçte bir bantları: `sensor_fusion_evaluator.dart:282-286`, `item_finder.dart:70-73`) iki kaynakta aynı; ayna/ters düzeltmesi yalnız firmware'de yapılır.
Kullanıcı doğrulaması (cihazda DENENMEDİ):
1. Gözlüğü takılı konumda tut, bir nesneyi görüntünün **sağına** koy (kendi sağında).
2. "Son kare" kartındaki kutu ve duyuru ("Sağda ...") nesneyle uyumlu mu bak.
3. Sağ/sol ters ise `flip h`; baş aşağı ise `flip v`; ikisi birden ise `flip hv` dene. Düzelten değeri `-DCAM_HMIRROR` / `-DCAM_VFLIP` olarak derlemeye yaz.



## 2026-11-27: telefonda ve gerçek kartta doğrulama (v2_softap_bench, profil APK, EYECON_ENV=device)

Ölçülenler kartın seri çıktısından (PC saati) ve telefon ekranından alındı. Profil derlemesi uygulama logu yazmadığı için telefon tarafı ekran metni ve ses odağı kayıtlarına dayanır; saat çözünürlüğü yaklaşık 1 sn. SSID, parola ve IP yazılmadı.

| Madde | Durum | Kanıt |
|---|---|---|
| a) Katılma süresi, deneme sayısı | GEÇTİ (kısmen) | Kart açılışından katılmaya 22 sn (AP hazır 3 sn); `[wifi] station joined` sonra `[ws] handshake ok after 385 ms`. Katılma olayı 1 kez, aradan `station left` yok. Başarısız denemeler kart tarafında görünmez, **deneme sayısı ölçülmedi**. İkinci katılma: handshake 104 ms. |
| b) UC-03 (tek basış) | GEÇTİ | BOOT tek basış, kart `cap=0 -> cap=1`, `capfail=0`; telefon ekranı "Son sonuç, Nesne, Görüntüde: muhtemelen insan"; konuşma basıştan yaklaşık 1,1 ve 1,9 sn sonra (±1 sn). Konuşmanın içeriğini kullanıcı "muhtemelen insan" diye bildirdi. |
| b) çift basış | YAPILAMADI | Bench firmware yalnız tek basış gönderir (çift basış metin okumadır). |
| c) STATUS 10 bayt, ısı seviyesi | GEÇTİ | Kart `lvl=` ve `temp=` basıyor; telefon aynı seviyeyi gösterdi (Normal, Isınıyor, Sıcak, Kritik). |
| d) Ana ekranda ısı satırı | GEÇTİ | "Gözlük sıcaklığı: 67 derece, Sıcak" ekran görüntüsü (repo dışında). Release derlemede derece gizlenir (yalnız seviye). |
| e) Sol/sağ, flip | ERTELENDİ | Yerleşim kararı sonrası. |
| f) Isınma ve soğuma | ÖLÇÜLDÜ (yalnız die) | Ayrıntı: `docs/thermal_calibration.md` bölüm 5. Soğuk açılış: WARMING 75 sn, HOT 160 sn, CRITICAL 272 sn. 5 dk kapalı: 27,2 C; 59 sn kapalı: 42,2 C. CRITICAL'de kamera kapandı ve 5 dk 19 sn sonra geri açıldı. Yüzey ısısı ölçülmedi. |
| g) Mesafe bantları | ERTELENDİ | Yerleşim kararı sonrası. `docs/distance_calibration.md` boş. |
| h) Kopma ve yeniden bağlanma | GEÇTİ | USB çekildi 16:40:41, telefonda "Bağlı değil" 16:40:51 (yaklaşık 10 sn). Takıldı, kart açılışı 16:41:40, telefon kendiliğinden "Bağlı" 16:42:04 (açılıştan 24 sn). İlk denemede asistan "Beklemede"ye düşmüştü (nedeni bilinmiyor, ölçülmedi). `[NET]` satırları profil derlemede yok. |
| i) Açılıştan ilk konuşmaya | ÖLÇÜLDÜ (sınırlı) | Kart açılışı 16:29:42, ilk konuşma yaklaşık 16:30:06: 24 sn. Bunun 22 sn'si kartın açılıp AP kurmasına ve Başlat'a basma anına bağlı; katılmadan konuşmaya yaklaşık 1-2 sn. |
| j) fps | KISMEN | Kart tarafında gönderilen kare: NORMAL'de 298 kare / 30 sn = 9,9 kare/sn; WARMING'de 50 kare / 10 sn = 5 kare/sn; 60 sn penceresi (16:30:10-16:31:10) 534 kare = 8,9 kare/sn. Telefonda alınan ve işlenen kare sayısı **ölçülmedi** (profil derlemesinde `[FRAMES]` yok); önceki 3,7 kare/sn ile karşılaştırılamadı. |

Bulgu: eşikler (60/66/71) bu kartta normal kullanımda 5 dk içinde CRITICAL'e varıyor; ayrıntı ve öneri çerçevesi `docs/thermal_calibration.md`.

Cihazda yapılmadı: sol/sağ (flip), mesafe bantları, çift ve üçlü basış, SOS deneme modu (bench'te SOS ve gerçek düğmeler yok), mod değişimi gözlükten, ayarlar menüsü turu, gerçek arama (kural gereği hiç denenmedi), Trello için gereken testler (`trello_checks` dosyası yok, hangi kart olduğu sorulacak).
