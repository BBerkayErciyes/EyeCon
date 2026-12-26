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

## glasses_v2_bridge: tek firmware tasarımı (v2 protokol + ToF + motor + düğme)

Klasör: `embedded_esp32/hw_bench/glasses_v2_bridge/` (`v2_softap_bench` ve `tof_motor_simple` kopyalanıp birleştirildi, ikisi değiştirilmedi). Amaç: telefondaki Geliştirici ekranı gerçek ToF, düğme olayı ve HAPTIC görsün.

**Görevler (FreeRTOS, ESP32-S3 iki çekirdek).** Wi-Fi/lwIP sistem görevleri çekirdek 0'da. Uygulama görevleri çekirdek 1'de:

| Görev | Öncelik | Ne yapar |
|---|---|---|
| `safety` (ToF + refleks + düğme + motor PWM + die sıcaklığı) | 5 | I2C'nin ve motor pinlerinin TEK sahibi. Ağa HİÇ dokunmaz. ~66 ms'de bir okur, refleks duty'sini hesaplar, düğmeleri örnekler, `temperatureRead()` çağıran tek yer. |
| `guard` (bekçi) | 6 | 10 ms'de bir `safety` görevinin kalp atışına bakar. 100 ms'den uzun sessizlik (bloke I2C çağrısı) = iki motor PWM'i hemen 0. |
| `loopTask` (Arduino loop) | 1 | WebSocket, ping, kamera/akış, STATUS, TOF gönderimi, düğme olaylarını gönderme, HAPTIC/MODE_SET işleme. |

**Mesaj akışı.** `safety` → `loop`: son ToF örnekleri paylaşılan yapıda (kısa kritik bölge), düğme olayları 16 girişli kuyrukta (kilitsiz gönderim, dolarsa atılır). `loop` → `safety`: HAPTIC isteği (kısa kritik bölge). `loop` ağ gönderimini yapar: her 100 ms'de her taraf için TOF (0x02, §7.7 Q15), el sıkışma sonrası. ToF okuması ağdan bağımsız hızda (66 ms) döner, ağ yolu hiçbir zaman I2C beklemez.

**Hata davranışı.**
- İlk I2C hatasında iki motor pini hemen LOW. Motor, yalnız kendi tarafından gelen TAZE geçerli okumayla yeniden başlar (eski duty ya da histerezis durumu taşınmaz).
- I2C çağrısı bloke olursa (önceki ölçüm: tek çağrı ~1 s ve ~3 s) `guard` motorları 100 ms içinde kapatır; çağrı dönünce `safety` durumu sıfırlar. Bu, bloke süresini KISALTMAZ, yalnız motorun açık kalmasını sınırlar. Bloke süresinin kök nedeni hâlâ KANITLANMADI.
- Rayın kesilmesi ve toparlanma `tof_motor_simple` mantığıyla (1 s aralıkla yeniden adresleme).
- Die sıcaklığı ≥ 70 °C: iki motor kapanır, yeniden başlatmaya kadar kilitli. HAPTIC de bastırılır.
- Wi-Fi/WebSocket kopması refleksi etkilemez; kopunca bekleyen HAPTIC iptal.
- Refleks HAPTIC'e üstündür: bir tarafın refleks duty'si > 0 ise HAPTIC o tarafta çalmaz.

**Protokolden bilinçli sapma / eksik tanım.** Spec'te "5 sn basılı tutma" için BUTTON_EVENT gesture'ı yok (yalnız SOS_EVENT). Bu firmware 5 sn tutmayı yalnız seri log'a yazar; `SEND_SOS_EVENT=1` derleme bayrağı olmadan SOS_EVENT gönderilmez (varsayılan 0). Spec §5'teki refleks eşikleri (0,5 m / 0,6 m) bu firmware'de yok: ekran sahibinin istediği doğrusal duty formülü (40 + 60·(2,0−d)/1,8; 2,0–2,5 m histerezis) kullanılır; ikisi çelişir, spec güncellenmeli. ToF A/B, Motor A/B ve Düğme 1/2 için sağ/sol eşlemesi DOĞRULANMADI; `kSideOfTof`, `kSideOfMotor`, `kSideOfButton` sabitlerinde tek yerde durur.

### glasses_v2_bridge: bench sonuçları (2026-12-06, telefon + seri; ölçülen / gözlenen)

- Boot: iki ToF 0x30 / 0x31 adreslerinde ACK verdi, kamera pid 0x3660, AP açıldı (SSID ve parola log'a yazılmaz).
- Sağ/sol eşlemesi (elle, kullanıcı gözlemi): elini SOL sensöre tutunca ToF B cevap verdi ve Motor B titredi; yani ToF A = sağ, ToF B = sol, Motor A = sağ, Motor B = sol. Koddaki sabitlerle (`kSideOfTof`, `kSideOfMotor`) aynı. Düğme eşlemesi doğrulanmadı.
- Uygulama (profile, device): Bağlı, HELLO v2, Full modda kare fps 4,8 (termal seviye WARMING, 57 °C: 5 fps sınırı), ToF A/B gerçek mesafe, çip sıcaklığı ve termal seviye geldi.
- Button 2: tek / çift / üçlü ve 5 sn SOS uygulamada doğru ve saatli göründü. SOS: SOS_EVENT attempt 1, ~0,4 sn sonra uygulamanın SOS_ACK `failed` (2) cevabı, gözlük tekrarı durdurdu (seri log: `sosTx=1 sosAck=1`). Uygulama kuru çalıştırmada, arama yapılmadı.
- Telefon yokken SOS (seri `sos` komutu): 5,0 sn bekleyip "failed" titreşimi, bekleyen SOS kalmadı.
- Ana ağ döngüsü (loopTask) en kötü aralığı: Full akışta 134–574 ms (`loopMax`, kamera karesi gönderimi sırasında). ToF görevi döngüsü (`safetyCycleMax`) normalde 7,6–8,8 ms; I2C kurtarma çağrısı ~3,04 s bloke etti (kök neden hâlâ kanıtlanmadı), bu sırada ağ döngüsü etkilenmedi (6,5–12,1 ms).
- **Button 1 (D10 / GPIO9) ÇALIŞMIYOR, kök neden bulunamadı.** GPIO9'u XIAO GND'sine doğrudan değdirmek `L` okudu: pin ve firmware sağlam. Breadboard'daki yol (jumper → kablo → buton → GND rayı) sınanmadı; GND rayına değdirme `L` vermedi, ama ray testi tekrarlanmadı. Firmware'de iki düğme aynı koddan geçer.
- Spec'te açık: 5 sn basma için BUTTON_EVENT gesture'ı yok; SOS_ACK sonuç titreşim desenleri tanımsız (firmware seçimi: 0 sürekli 600 ms, 1 çift darbe 400 ms, 2 hızlı 1200 ms); tek/çift basışın firmware tarafında bir eylemi yok (yalnız bildirilir), üçlü basış kullanıcı modunu Home→Saver→Full döndürür; spec §5 refleks eşikleri (0,5/0,6 m) ile istenen doğrusal duty formülü çelişir.

### glasses_v2_bridge: düğmeler I2C'den ayrıldı (2026-12-08, branch `berkay/safety-availability`)

- Gözlenen (2026-12-08, seri log): I2C takılıyken (`i2cRead Error 263`, ~3,04 s'de bir stall guard, `safetyCycleMax=3037 ms`) Button 2'ye 6 basış hiç `[button]` satırı üretmedi. Neden: düğmeler I2C ile aynı görevde (safety) okunuyordu; görev ~3 s bloke olunca örnekleme ~3 s'de bire düştü, kısa basış kayboldu, SOS hold'u ancak ~6–9 s'de tetiklenebilirdi.
- Değişiklik: düğmeler kendi görevinde (`buttons`, core 1, öncelik 6 = safety'nin üstünde, guard ile eşit, 5 ms, I2C yok, aynı kuyruk). Debounce/tap/hold mantığı saf header'a taşındı (`src/button_logic.h`, davranış aynı); host testi `test_host/button_logic_test.cpp`. guardTask değişmedi.
- Tanı (varsayılan KAPALI, `-DSAFETY_DIAG=1`): `tryRecover()` içinde SDA/SCL seviyesi ve `Wire.end` / `Wire.begin` / `bringUp` süreleri (µs), `bringUp` içinde sensör başına `init` / `setAddress` / yapılandırma süreleri, `sensorsStep` içinde 5 ms'den uzun tek I2C çağrısı, seri komut `cyc` (safety döngüsü pencere/ömür maksimumu ve çağrı başına maksimumlar). Amaç: ~3 s'lik bloklamanın hangi çağrıda olduğunu ölçmek (kod okumasıyla kanıtlanamadı).
- Doğrulama: yalnız build (normal env ve `SAFETY_DIAG=1 BTN_DIAG=1` ile). Karta yüklenmedi, cihazda denenmedi.

Sonraki flash oturumu için fault-injection testleri (die < 55 °C, tüm telefonların Wi-Fi'ı kapalı):

1. **SOS hold sırasında slide switch KAPALI:** düğmeye basılı tutarken (≈1 s sonra) switch'i kapat, `kHoldMs` kadar tut (bu branch `main`'den: 5 s; `berkay/sos-timing` ile birleşince 3 s). Beklenen: `[button] ... held` ve `[sos] ... hold complete` `kHoldMs` ± 50 ms'de, I2C hataları ve stall guard sürerken; motorlar kapalı; switch açılınca `[tof] power back`.
2. **Switch KAPALI iken 10 karışık basış** (ör. 4 tek, 3 çift, 3 üçlü): 10 `[button]` satırının hepsi doğru gesture ile gelmeli; `btnTx` (telefon yoksa 0) değil seri satır sayılır.

Ertelenen: 3 (SDA kablosunu çıkarma) ve 4 (bir XSHUT'u GND'ye bağlama), sensör başına izolasyon (D) ve arıza nedeni raporlama (E) ile birlikte.

### glasses_v2_bridge: fault-injection Test 1 ve 2 sonuçları (2026-12-09, `berkay/test-build2`)

Kapsam: yukarıdaki 1. ve 2. testler. Tek kart, tek tekrar, Button 2, telefon bağlı değil (tüm telefonların Wi-Fi'ı kapalı, `btnTx=0`): sonuçlar seri log'u kanıtlar, telefona iletimi değil.

- **Firmware:** commit `a780bd8` (`berkay/test-build2` = `berkay/test-build` + `berkay/safety-availability`, SOS hold 3000 ms). Binary sha256 `a8ccfc71a6ce1854ec60ab3d30fab77bdada1ebf9cbd130fa01ef8119a278e7c` (797600 bayt). **Bu binary `SAFETY_DIAG=1` ile derlendi; demo firmware'i `SAFETY_DIAG=0` ile yeniden derlenmeli.** Kart COM5 (ESP32-S3, rev v0.2), yükleme hash'i doğrulandı.
- **Log:** `fi_20261209_212753.log` (586 satır, PC saati damgalı, USB gecikmesi dahil). SSID, parola, anahtar, IP, e-posta ve telefon numarası örüntüleri için tarandı, bulunmadı. Flash sonrası kart logger'dan önce açıldığı için boot satırları dosyada yok (kayıt `t≈9,8 s`'den başlar). Dosya repoda değil (yerel).
- **Die sıcaklığı (`[T] die=`, 10 sn'de bir):** ilk satır 33,2 °C; Test 1 başında 41,2; hold sırasında 45,2; Test 2 başında 50,2; Test 2 sonunda 51,2 °C. En yüksek 51,2 °C, 60 °C durdurma eşiğine ulaşılmadı, `tripped=0`. Switch kapalıyken I2C kurtarma döngüsü die'ı ısıtır (Test 2'de switch kapalıyken ~2 dk'da +1 °C: 50,2 → 51,2).

**Test 1: SOS hold sırasında slide switch KAPALI**

| Zaman | Log |
|---|---|
| 21:30:01.109 | `[i2c] t=135.209 A probe` / `B probe` (ilk I2C hatası) |
| 21:30:01.324 | `[tof] power loss t=135.309: sensor B stopped answering, 0.100 s after the first I2C error, motors off` |
| 21:30:01.935 | `[button] button 2 held 3000 ms -> SOS` ve `[sos] 3000 ms hold complete: SOS started` |
| 21:30:05-08 | 3 sn'lik `bringUp` blokları (`SDA=L SCL=L`), stall guard, `i2cErr=40`, `sensorsUp=0`, `loopMax=6,9-7,1 ms` |
| 21:30:08.227 | `[sos] gave up: no phone within 5 s -> failed haptic, nothing pending` |
| switch AÇIK | `[tof] power back t=206.642: both sensors re-addressed 71.333 s after the loss line`, ilk geçerli okuma 0,048 sn sonra |

- **Sonuç:** I2C çökmüşken `[button] ... held` ve `[sos] ... hold complete` satırları çıktı; motorlar kapalı kaldı. Switch sapması: plan basıştan ~1 sn sonra kapatmaktı, kapatma basıştan ~2,2 sn sonra oldu (basış zamanı hold satırından 3,0 sn geri hesaplanarak tahmin); yine hold bitmeden önceydi.
- **Hold süresinin kanıtı ve sınırı:** Log'da basış anı yok (BTN_DIAG kapalı; o yalnız GPIO seviyesi yazar). Bu yüzden **basıştan 3000 ± 50 ms ölçütü ÖLÇÜLMEDİ**; `held 3000 ms` değeri koddaki `kHoldMs` sabitidir. Ölçülen yalnız: hold satırı ilk I2C hatasından 0,83 sn sonra geldi. Mantık host testiyle kapsanıyor: `test_host/button_logic_test.cpp`, g++ 13.3 (WSL), 17/17 PASS, 3 s zamanlaması (12, 13), 3 s örneklemede kaybolan basış (15) dahil. Host testin varsayılan zamanlaması 5000 ms, firmware sabiti (3000) testlere yalnız 12-13'te girer; test `kHoldMs`'i okumaz.
- **Beklenenden farklı (anomali): `gave up` 6,29 sn sonra geldi.** SOS başlangıcı 21:30:01.935, `gave up` 21:30:08.227 = **6,29 sn**; kodda bekleme `kSosNoPhoneWaitMs = 5000` (`sosTick`, `main.cpp:798-804`). `sosTick` loop görevindedir (`main.cpp:1247`) ve `loopMax` ~7 ms idi, bu yüzden loop bloke görünmüyor. **Neden bilinmiyor**, kanıt yok. Olası açıklamalar sınanmadı (seri çıkış gecikmesi, `sosHoldAtMs`'in ne zaman atandığı). Tekrar ölçülmeli.

**Test 2: Switch KAPALI iken 10 karışık basış** (switch kapatıldı 21:32:06 `power loss`, `sensorsUp=0`, `i2cErr=77`, stall guard sürerken)

| # | Yapılan | Log (Button 2) | Saat |
|---|---|---|---|
| 1 | tek | single | 21:32:49.428 |
| 2 | çift | double | 21:33:05.428 |
| 3 | üçlü | triple | 21:33:19.835 |
| 4 | tek | single | 21:33:30.972 |
| 5 | çift | double | 21:33:40.307 |
| 6 | üçlü | triple | 21:33:53.896 |
| 7 | tek | single | 21:34:05.847 |
| 8 | çift | double | 21:34:18.420 |
| 9 | üçlü | triple | 21:34:26.465 |
| 10 | tek | single | 21:34:39.708 |

- **Sonuç:** 10/10 doğru gesture (4 tek, 3 çift, 3 üçlü), kayıp veya çift sayım yok. Önceki gözlemde (I2C takılıyken 6 basış, hiç `[button]` satırı yok) görülen sorun bu build'de görülmedi: düğmeler artık kendi görevinde.

**Açık kalanlar:** (1) **Button 1 (GPIO9) hâlâ test edilmedi**; önceki bench'te çalışmıyordu, bu testler yalnız Button 2. (2) Hold zamanlaması ±50 ms ölçülmedi (yukarıda). (3) `gave up` 6,29 sn anomalisi. (4) Telefon bağlıyken davranış (SOS_EVENT/ACK, `btnTx`) bu testlerde yok. (5) Test 3 (SDA kablosu) ve 4 (XSHUT) ertelendi.

### glasses_v2_bridge: otomatik ToF mesafe modu (2026-12-26; yalnız build + host testi)

- **Neden:** güneşte Medium ile algılama ~60 cm'ye düşüyor (saha gözlemi). Her sensör ayrı olarak Short / Medium (varsayılan) seçer; Long kullanılmaz. Zamanlama değişmedi (33 ms bütçe, 66 ms periyot). Uyarı eşikleri (`kDFar`, `kDNear`, `kDOff`) değişmedi.
- **Kurallar (`src/tof_mode.h`; eşikler KALİBRE EDİLMEDİ):** Medium → Short: ortam ışığı ≥ 40 kcps/SPAD ve 10 okuma boyunca geçerli mesafe yok. Short → Medium: 30 okuma boyunca < 20 kcps/SPAD. Short hiçbir şey görmüyorsa 2 s'de bir Medium yoklaması (2 okuma). En az kalma süresi 2 s.
- **Geçiş:** döngü başına en fazla bir sensör; yeniden başlatmadan sonraki ilk okuma atılır; motor son durumunu en fazla 200 ms tutar.
- **Sınır:** Short'un menzili ~1,3 m (datasheet, beyaz hedef): güneşte uyarı 2 m'den değil, en iyi ihtimalle ~1,3 m'den başlar. Yoklama sırasında Short menzilindeki yeni bir engel ~150 ms geç algılanabilir (tahmin).
- **Kalibrasyon:** seri hatta saniyede bir `[tofcal]` satırı (iki sensör: mod, ambient toplam ve SPAD başına, mesafe, range status, geçiş sayısı, son geçişin boşluk ve I2C süresi). İçeride, gölgede ve güneşte, boş ve 0,5 / 1 / 1,5 m'de hedefle kaydedin.

### glasses_v2_bridge: Offline-Reflex (2026-12-26; yalnız build + host testi)

- Wi-Fi'da kimse yokken 2 dk dolunca (boot'tan itibaren de) SoftAP ve kamera kapanır; ToF, refleks, motorlar ve düğmeler aynen çalışır. Light sleep YOK.
- Düğmeye basılınca (bırakmayı beklemeden) AP açılır, kamera ~1 s içinde geri gelir. O basış (ve aynı tap dizisi) gesture üretmez; 3 s hold SOS'u aynı zamanlamayla çalışır.
- Titreşim: Wi-Fi kapandı = tek darbe, açıldı = çift darbe; SOS telefon beklerken 3 s'de bir üç kısa tık. ToF anahtarı kapalıyken hiçbiri olmaz.
- Kartta doğrulanacak: AP ve WebSocket sunucusunun kapat/aç döngüsü, kameranın yeniden başlaması, telefonun (Android / iOS) yeniden bağlanma süresi, uykudan SOS. Button 1 (GPIO9) bench'te çalışmıyordu: uyandırmayı iki düğmeyle de deneyin.

### glasses_v2_bridge: backlog (2026-12-08, kod yok)

- **(a) Telefon bağlıyken loop görevi 2,4–2,6 s bloke oldu** (`loopMax=2381.6 / 2641.4 ms`, istemci RSSI −81 dBm, Full mod, `dropped` hızla arttı). Aynı anda I2C de çökmüştü; ağ gönderiminin (WebSocket, zayıf sinyal) mi yoksa başka bir şeyin mi bloke ettiği ölçülmedi. Etkisi: STATUS, SOS tekrarı ve düğme olaylarının telefona gönderimi loop görevinde.
- **(b) İstemci yokken (`client=0`) temiz boşta ısınma eğimi, kamera açık / standby karşılaştırması.** 2026-12-08'de `client=0` ve akış yokken die 44 → 60 °C yaklaşık 3,5 dk'da çıktı (~0,08 °C/s), ama ölçümün bir kısmında I2C kurtarma döngüsü ve sonra bir telefon bağlantısı vardı; temiz değil. Ayrıntı: `docs/thermal_calibration.md` "Backlog".
