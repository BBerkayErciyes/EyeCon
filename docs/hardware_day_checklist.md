# Donanım günü kontrol listesi (ESP32 gözlük, protokol v2)

Kaynaklar: `docs/device_protocol_v2.md` (şartname), `docs/device_mode_mock_plan.md` (mock ve test planı),
`docs/device_protocol_v2_open_questions.md` (ürün yazılımı sahibine sorular, **S1…S24** diye anılır), `tools/mock_esp32/README.md`.
"doğrulanmadı" = kodda veya belgede bulamadım, donanımda ölçülecek.

> Not: Gerçek ürün yazılımı (`embedded_esp32/`) bu belgelerin yazıldığı anda hâlâ **v1** idi (`mock_plan.md` §2, D2). Aşağıdaki liste,
> v2 ürün yazılımının hazır olduğu varsayımıyla yazıldı; v2 hazır değilse 1. adımda durun.

## 0. Ön koşullar

| # | Koşul | Tamam |
|---|---|---|
| 0.1 | Ürün yazılımı v2: ESP32 **SoftAP** + WebSocket **sunucu** (`ws://192.168.4.1:8765/ws`), `protoVersion=2`, `minCompatible=2`. SSID `EyeCon-<MAC'in son 2 baytı hex>`, WPA2-PSK, sabit kanal, `max_connection = 1` | [ ] |
| 0.2 | **S1…S24 kararları verildi (2026-11-08)** ve şartnameye yazıldı (`device_protocol_v2.md` §7). Ürün yazılımı sahibinin itiraz süresi **2026-11-13 Cuma** doldu mu, itiraz varsa çözüldü mü? Ürün yazılımı `firmware_requirements_from_decisions.md` listesini karşılıyor mu? | [ ] |
| 0.3 | Telefon: Android, kamera ve bildirim izni, **Gözlük Wi-Fi bilgisi** kayıtlı (Ayarlar ya da kurulumun gözlük adımı: *Gözlük ağ adı (SSID)* ve *Gözlük Wi-Fi parolası* → *Gözlüğü kaydet*). Telefon **Android 10 (API 29) veya üstü** olmalı: daha eskisinde katılma "desteklenmiyor" hatası verir. **Kotlin değişiklikleri telefonda doğrulanmadı** (2026-11-08, `NetworkJoiner.kt`: eski API<29 yolu kaldırıldı, parola uzunluğu kontrolü, bekleyen isteğe `cancelled` yanıtı, ilk yanıttan önce ağ kaybı hata sayılır; `MainActivity` yok edilince ağ isteği bırakılır). Kaydetmeden önce **Bağlantıyı dene** (yalnızca Android ve `EYECON_ENV=device`; asistan durdurulmuşken; `EYECON_NET=none` iken devre dışı): tek katılma denemesi, sonra ağdan ayrılır; sistem onay penceresi çıkabilir; beklenen "Gözlük ağına bağlanıldı." (en çok 20 sn). **Telefonda doğrulanmadı.** SSID'yi gözlükteki gibi **büyük harf hex** ile girin (`EyeCon-A1B2`, bkz. `device_protocol_v2.md` §1). Ağ katılımı `WifiNetworkSpecifier` ile yapılır; ilk seferde sistem onay penceresi çıkar | [ ] |
| 0.4 | Telefonda **acil kişi kayıtlı DEĞİL** (bkz. bölüm 3, SOS) | [ ] |
| 0.5 | Gözlük şarjlı (>= %50), ToF sensörleri takılı, titreşim motorları bağlı | [ ] |
| 0.6 | Telefon USB ile PC'de (günlük için), `adb` çalışıyor. SoftAP'a katılınca telefonun mobil verisi bağlı kalır mı: doğrulanmadı (S1 ağ deneyi hiç çalıştırılmadı: `mock_plan.md` §2, §10) | [ ] |
| 0.7 | **Debug** derleme (günlükler için): `[FRAMES]`, `[TTS]`, `[POLICY]` satırları yalnızca debug'ta yazılır. Release derlemede aynı testi ayrıca tekrarlayın (özellikle düz `ws://` trafiği, `mock_plan.md` Q4) | [ ] |

## 1. Derleme ve çalıştırma komutları

```bash
cd mobile_app

# Donanım günü: gerçek gözlük (varsayılan URI ws://192.168.4.1:8765/ws ve gerçek Wi-Fi katılımı)
flutter run -d <telefon-id> --dart-define=EYECON_ENV=device

# Aynı testi PC'deki mock'a karşı denemek için (telefon USB ile, adb reverse gerekli):
adb reverse tcp:8765 tcp:8765
flutter run -d <telefon-id> --dart-define=EYECON_ENV=device --dart-define=EYECON_NET=none \
  --dart-define=EYECON_DEVICE_URI=ws://127.0.0.1:8765/ws
```

- `EYECON_NET=none` ve `EYECON_DEVICE_URI` **yalnızca mock içindir**; donanımda **vermeyin** (ikisi de release'de yok sayılır).
- Günlük: `adb logcat -v time > hw_logcat.txt` ve `flutter run` çıktısını dosyaya alın. Telefonun saati PC'den farklı olabilir; bir referans
  olayı (örn. bağlantı) not edin.
- Gözlük modunda canlı görüntü yoktur (ekranda yazı çıkar); test günlüklerle yapılır.

## 2. Test sırası (mock senaryolarını izler)

Her adımın başındaki **S-numaraları**, o adıma geçmeden ürün yazılımı sahibinden alınması gereken yanıtlardır.

| # | Adım (mock senaryosu) | Nasıl | Beklenen | Başlamadan yanıtlanacak | Sonuç | Not |
|---|---|---|---|---|---|---|
| 1 | **El sıkışma** (`happy_path`) | Gözlüğü aç, uygulamada **Başlat** | Telefon SoftAP'a katılır; HELLO → HELLO_ACK; "Gözlük bağlandı."; durum kartı pil % ve sinyali gösterir; `MODE_STATE` + `STATUS` + `STREAM_STATE` gelir; HELLO 3 sn içinde | S8 (açılış modu), S9 (boşta zaman aşımı, ping), S22 | [ ] | |
| 2 | **Yavaş el sıkışma** (`slow_handshake`) | Donanımda zorla yapılamaz (ürün yazılımı HELLO'yu geciktirmeli); atla ya da ürün yazılımı sahibinden hata enjeksiyonu iste | HELLO > 3 sn ise telefon kapatıp geri çekilmeli yeniden dener | S22 | [ ] atla | |
| 3 | **Mod akışı** (`mode_flow`) | Düğmeyle üçlü basış; ayrıca uygulama Ayarlar → *Çalışma modu* | Ev → Tasarruf → Tam → Ev; her değişimde `MODE_STATE` (`cause=button` veya `phone`); telefon arayüzü yalnızca bu yanıtla değişir; geçersiz `MODE_SET`: mod değişmez, mevcut `MODE_STATE` `cause=sync` gelir (S1) | S1, S4, S8 | [ ] | |
| 4 | **Yakalama** (`capture_no_reply`) | Tek basış (VGA), çift basış (SVGA, OCR) | `CAPTURE_REQUEST` → `FRAME reason=2`, `requestId` yankısı; tek basışta sonuç sesli okunur; Full'de istek sırasında akış kısa durur | S19, S23, S24 | [ ] | Cevap bekliyor: `questions_for_firmware.md` #3 (düğme / burst önceliği). |
| 5 | **Yakalama yanıtsız** | Ürün yazılımı sahibinden kamera hatası/yanıtsızlık iste (yoksa atla) | 2 sn sonra (nesne tanıma; metin okumada 4 sn) uygulama zaman aşımı, hata anonsu | S19 | [ ] atla | |
| 6 | **Akış** (`streaming`) | Tam mod, 60 sn | `FRAME reason=1`, varsayılan 10 fps; `[FRAMES]` satırı ~5 sn'de bir; `STREAM_CONTROL` ile fps düşürme (`STREAM_STATE` yankısı) | S2, S3, S23 | [ ] | bölüm 4'teki ölçümler |
| 7 | **ToF** (`tof_stream`) | Elinizi sol/sağ sensöre 2 m → 0,3 m yaklaştırın | Her yanda **100 ms'de bir** `TOF` (toplam 20 mesaj/sn), değer değişmese de gelir (S15); "Solda engel, …" anonsları; 0,5 m altında Danger "Dikkat!"; sensör boşken status 1/2 + `0xFFFF`, status 0 hiç `0xFFFF` taşımaz (S17); sensör hatasında status 2; refleks titreşimi **Wi-Fi'dan bağımsız** çalışır | S15, S17 | [ ] | Radyo yükü bölüm 4'te ölçülür (S15) |
| 8 | **Pil eşikleri** | Pil %15 altı / %5 altı için güç kaynağı ya da ürün yazılımı komutu (gerçek deşarj beklemeyin) | <%15 LowBattery (Full → Saver, "Gözlük pili yüzde 14, düşük." + "Pil düşük. Tam mod yerine tasarruf modu kullanılıyor."); <%5 Critical ("…kritik. Hemen şarj edin."): önce bir `STATUS` ve `MODE_STATE(override=2)` gelir, AP en geç **300 ms** sonra kapanır (S11); çıkış ≥%18 ve ≥%8 (Critical → Low, S21). `STATUS` 5 sn'de bir ve yalnızca `flags` değişince gelir: yüzdenin tek başına değişmesi anında `STATUS` göndermez, ekrandaki % 5 sn'ye kadar geç güncellenebilir (S16) | S7, S11, S12, S13, S14, S16, S21 | [ ] | `critical_drop` mock: bağlantı kopar |
| 9 | **Kopma ve yeniden bağlanma** (`drop_reconnect`) | Gözlüğü menzil dışına götür veya gözlüğün gücünü kes (gerçek kopma), sonra geri getir | "Gözlük bağlantısı koptu."; 0,5/1/2/5/10 sn geri çekilmeyle yeniden bağlanır; yeni HELLO; MODE_STATE `sync`/`boot`; eski yarım açık soket yeni bağlantıyla değişir | S6, S9, S11 | [ ] | **Bilinen boşluk: aşağıda** Cevap bekliyor: `questions_for_firmware.md` #4 (gerçek Wi-Fi kaybı). |
| 10 | **Sessiz eş** (`silent`) | Ürün yazılımı pong/mesaj göndermesin (ya da kablosuz bağı bozun) | 12 sn sonra uygulama bağlantıyı koptu sayar | S9 | [ ] | Cevap bekliyor: `questions_for_firmware.md` #1 (sessiz dönem mesaj aralığı, telefon 12 sn kuralı) ve #4. |
| 11 | **Sürüm uyuşmazlığı** (4001) | Ürün yazılımı sahibi `protoVersion/minCompatible` değiştirilmiş bir HELLO göndersin (mock'ta `helloProtocolVersion`, `helloMinCompatible` alanlarıyla yapılıyor) | `HELLO_ACK(status=1)`, kapanış kodu **4001** `protocol_mismatch`, durum "Uyumsuz gözlük", yeniden bağlanma döngüsü yok | S22 | [ ] | Gözlük tarafında bu enjeksiyonun mümkün olduğu doğrulanmadı |
| 12 | **Bozuk mesajlar** (`malformed`) | Ürün yazılımı sahibi bilinmeyen tip `0x7f`, kısa TOF, kısa FRAME, boş mesaj göndersin | Bağlantı **açık kalır**, mesajlar yok sayılır; uygulama hata vermez | S18, S22 | [ ] | Kısa bilinen tip `protocolErrors` akışına gider; akışı dinleyen yok (`mock_plan.md` D6) Cevap bekliyor: `questions_for_firmware.md` #5 (aşırı büyük FRAME). |
| 13 | **Tek istemci** | İkinci telefonla aynı gözlüğe bağlanmayı dene | Yeni bağlantı eskisinin yerine geçer | – | [ ] | |
| 14 | **SOS** (`sos_no_ack`) | **GERÇEK ARAMA YAPMAYIN.** Bölüm 3'e bakın | Yalnızca acil kişi kayıtlı değilken ve ürün yazılımı sahibi izin verirse: SOS_EVENT, `SOS_ACK outcome=2`. Aynı olay (SOS_ACK'ten sonra 3 sn içinde gelen tekrarlar, kural D2) **ikinci arama başlatmaz** ve aynı `SOS_ACK` sonucunu yeniden alır; telefon tekrarı `attempt` numarasından anlamaz (S6). Kopma sonrası bekleyen SOS yeni HELLO_ACK'ten sonra `attempt=1`'den yeniden başlar (en çok 60 sn) (S6) | S6, S10, S12 | [ ] kısıtlı | Cevap bekliyor: `questions_for_firmware.md` #6 (SOS iptali). |
| 15 | **SOS kartı** (deneme modunda, bölüm 8) | `EYECON_SOS_DRY_RUN=true`, gözlükte 5 sn basılı tut; ayrıca acil kişi silinmişken bir kez | Ana ekranın en üstünde "SOS" kartı: "SOS alındı" → "Deneme modu: aranmıyor" → "Deneme modu: arama yapılmadı" (gerçek aramada "Aranıyor" → "Arandı" ve "Acil kişi: <ad> (onaylandı)", "Yaklaşık 0:SS" sayacı); kişi yokken "Başarısız: onaylanmış acil kişi yok"; kart sonuçtan 60 sn sonra kalkar (sayaç 1:00'da durur); tekrar gelen SOS_EVENT kartı değiştirmez; TalkBack kartı ilk öğe olarak tek parça okur, kendiliğinden okumaz. **Doğrulanmadı** | S6 | [ ] | Geri sayım/iptal yok (open_questions #31) |
| 16 | **Geliştirici ekranı** (`docs/developer_screen.md`) | Ayarlar > Geliştirici seçenekleri; gözlüğe bağlanın, bir tek ve bir çift basış yapın | Geliştirici ekranında HELLO sürümü, MODE_STATE nedeni, ToF ve kare sayaçları beklenen gibi; yakalama süresi ve zaman aşımı sayısı not edilir (SRS 2 sn / nesne 2 sn, metin 4 sn) | W12 | [ ] doğrulanmadı | |
| 17 | **Ölçüm istatistikleri** (`docs/developer_screen.md`, "İstatistikler") | Geliştirici ekranında **Sayaçları sıfırla**; en az 30 yakalama (tek/çift basış) yapın; "Kopyala" ile çıktıyı alın | İstatistik bölümü yakalama sayısı, zaman aşımı oranı, min/p50/p95/maks, "2 sn üstü" ve "4 sn ve üstü" sayılarını gösterir; sıfırla düğmesi sayaçları temizler, günlükte "sayaçlar sıfırlandı" kalır, günlük silinmez | W12 | [ ] doğrulanmadı | |
| 18 | **Konuşuyor göstergesi ve ilerleme çubuğu** | Ana ekranda nesne anonsu sırasında ve "Metin Oku" ile uzun bir yazı okurken ekrana bakın; TalkBack açıkken de deneyin | Anons sürerken "Konuşuyor…" görünür, bitince kaybolur; okuma çubuğu metin ilerledikçe dolar ve biter; TalkBack ek anons yapmaz, TTS ile çakışmaz; çubuk/gösterge TTS ile uyumlu | W12 | [ ] doğrulanmadı | |
| 19 | **Burst başına kare dağılımı** | Saver modunda gözlüğü bir engele 2 m içinde birkaç kez yaklaştırın; Geliştirici ekranı > "Burst başına kare" | n burst sayısını, min/p50/p95/maks kare sayısını gösterir (~1 sn burst, FRAME_DONE hızına bağlı); Full'de ve mock'ta "veri yok" | W12 | [ ] doğrulanmadı | Cevap bekliyor: `questions_for_firmware.md` #2 (Saver ayrıntıları). |
| 20 | **Taraf bayrakları (bit1/bit2) hangi karelerde** | Saver modunda önce yalnız sol, sonra yalnız sağ sensörü tetikleyin; mümkünse günlükte/ürün yazılımı çıktısında FRAME `flags` değerlerini yan yana okuyun | Bit1/bit2 yalnız burst'ün ilk karesinde mi yoksa her karesinde mi var not edilir (uygulamadaki burst sayacı yalnız bit0'a baktığı için etkilenmez) | W12 | [ ] doğrulanmadı | Protokol belgesi bunu açıkça söylemiyor Cevap bekliyor: `questions_for_firmware.md` #2 (bit1 / bit2). |
| 21 | **Bilgilendirme penceresi odağı** | Ayarlar > Ürün bilgisi > anahtarı açmayı deneyin (TalkBack açık) | Pencere "Barkod numarası Open Food Facts'e gönderilir..." metnini okur; ilk odak "Vazgeç" düğmesinde; "Aç"a basılmadan anahtar açılmaz | W12 | [ ] doğrulanmadı | |
| 22 | **Alerjen onay kutuları TalkBack okuması** | Ayarlar > Alerjenlerim; birkaç alerjen seçin (TalkBack açık) | Her satır "süt, seçili" / "süt, seçili değil" gibi okunur; satırlar rahat dokunulur (>= 48 dp); seçim uygulama yeniden açılınca korunur | W12 | [ ] doğrulanmadı | |
| 23 | **Ürün kartı okunuşu** | Bir ürün barkodunu "Metin Oku" ile tarayın (sorgu açık, `EYECON_CONTACT` tanımlı derleme veya mock) | Önce "Barkod okundu, ürün aranıyor.", sonra tek ürün anonsu; kart tek TalkBack durağı olarak adı, markayı, alerjenleri ve "Veri topluluk kaynaklıdır; etiketi kontrol edin." uyarısını okur; konuşmayla çakışmaz | W12 | [ ] doğrulanmadı | |
| 24 | **Ürün sorgusu canlı test** | Gerçek bir gıda barkoduyla (phone ortamı, internet açık); sonra uçak modunda aynı barkod; sonra gözlüğe bağlıyken | Bulunursa ad ve alerjen söylenir; ikinci okumada önbellekten gelir (Geliştirici ekranı "önbellek isabeti" artar); uçak modunda "İnternet yok, ürün bilgisi alınamadı."; gözlüğe bağlıyken internet yok (bilinen sınırlama); alan adları gerçek yanıtla doğrulanır | W12 | [ ] doğrulanmadı | Open Food Facts alan adları canlı doğrulanmadı |

## 3. Denenmemesi gerekenler

- **Gerçek SOS araması.** Gözlük modunda arama portu **gerçek** adaptördür (`AndroidCallAdapter`; yalnızca `mock` ortamında sahte). Bu yüzden
  düğmeyi 5 sn basılı tutmayın ve acil kişi olarak gerçek numara kaydetmeyin. Kayıtlı doğrulanmış kişi yoksa uygulama aramaz ve
  `SOS_ACK outcome=2` (başarısız) gönderir (`sos_controller.dart`: `no_verified_contact`). SOS zamanlaması, yeniden iletim (1 sn, bağlantı
  başına en çok 10; kopmada bekleyen SOS korunur, 5 sn basılı tutmadan itibaren en çok 60 sn; 10 denemeden sonra "başarısız" titreşimi, S6/S10)
  ve gözlükteki titreşim desenleri için ürün yazılımı sahibiyle ayrı, aramasız bir test planlayın. Aramalı bir denemede yinelenen-SOS kuralı
  geçerlidir (D2): SOS_ACK'ı bu bağlantıda henüz gönderilmemişse ya da gönderileli 3 sn dolmamışsa gelen SOS_EVENT yinelenendir (ikinci arama
  yok, aynı ACK tekrar gider); aksi halde yeni SOS'tur ve **yeniden arar** (SRS UC-02 4a: yeni 5 sn basış = yeni arama).
- Kritik pilde (<%5) AP'nin kapanmasını gerçek deşarjla zorlamayın; güç kaynağı/komut kullanın.
- Test sırasında telefona gerçek yolcu/trafik güvenliği görevi vermeyin: refleks yalnızca bilinen bir yürüyüş alanında denenir.
- `EYECON_NET=none` / `EYECON_DEVICE_URI` kullanmayın (donanımda anlamsız; release'de yok sayılır).

## 4. Ölçülecekler

Hepsi debug derlemede `flutter run` / logcat çıktısından alınır. `[FRAMES] 5.0s: received=… analyzed=… dropped=… (overwritten=… stale=… detectorBusy=…) failed=… onDemandSkipped=…`
satırı her ~5 sn yazılır (`obstacle_pipeline.dart`).

| Ölçü | Nasıl | Hedef / not |
|---|---|---|
| **fps (alınan)** | `received` ÷ süre (5 sn penceresi) | Tam modda 10 fps (`fpsMax` varsayılan); şartnamede gerçek değer yok: doğrulanmadı |
| **Analiz edilen** | `analyzed` ÷ süre | Telefon modeli ~145-195 ms/kare; dengeli profilde ~5 fps'i aşması beklenmez |
| **Atılan kare** | `dropped`, `overwritten`, `stale`, `detectorBusy` | Telefon tarafı en yeni kareyi tutar (`LatestFrameSlot`). Gözlük tarafı kayıp: STATUS içindeki `framesDropped` (kümülatif) |
| **Gecikme (komut→duyulan)** | PC saati ve telefon logcat saatiyle; `tof`/engel → `[TTS]` satırı; düğme → `CAPTURE_REQUEST` → FRAME → sonuç | Hedef şartnamede yok: doğrulanmadı. Telefon ile PC saat farkını bir referans olayından hesaplayın |
| **Çerçeve boyutu** | FRAME uzunluğu | ~40 KB bekleniyor (`mock_plan.md` §10) |
| **Yeniden bağlanma süresi** | kopma → "Gözlük bağlandı." | geri çekilme 0,5/1/2/5/10 sn |
| **Radyo yükü** | Full akış (10 fps JPEG) + 20 TOF/sn (her yan 100 ms) birlikte; alınan fps, `framesDropped` | S15: ürün yazılımı sahibi ölçer, sığıp sığmadığı doğrulanmadı |
| **Pil eşikleri ve eğrisi** | gerçek ADC ile giriş/çıkış %15/%18, %5/%8; `batteryMv` ile `batteryPct` başlangıç tablosuna uyuyor mu (dinlenmede ve Full yükünde) | S7 (eğri ürün yazılımı sahibi tarafından ölçülür), S21 |
| **Kritik'te AP kapanışı** | Critical girişinden AP'nin kapanmasına kadar geçen süre | S11: en çok 300 ms |
| **SOS penceresi** | Kritik'te düğmeye basıştan pencerenin kapanmasına kadar; telefon 2 sn'de bir yeniden bağlanmayı dener | S12: SOS yokken son basış/trafikten 30 sn sonra kapanır; etkin SOS varken 30 sn sayacı durur, basıştan en geç 60 sn sonra kapanır |
| **Yakalamada akış duraklaması** | Full'de `CAPTURE_REQUEST` sırasında iki akış karesi arasındaki en uzun boşluk | S24: en çok bir kare süresi (10 fps'de 100 ms); gerçek değeri ürün yazılımı sahibi bildirir |
| **Ping/pong** | Uygulama 5 sn'de bir ping, 12 sn sessizlik = kopuk; gözlük de 5 sn'de bir ping gönderir, telefondan gelen her çerçeve (ping/pong dahil) 12 sn sayacını sıfırlar; 2 kaçırılan pong veya 12 sn → kapanış kodu 1001 | S9 |

## 5. Bilinen boşluk: mock'taki "kopma" gerçek kopma değildir

Mock'un `drop_reconnect` senaryosu bağlantıyı bir **WebSocket kapatma çerçevesiyle** (kod 1011) bitirir; `dart:io` TCP sıfırlaması (RST)
gönderemez. Gerçek bir Wi-Fi kaybı, AP'nin kapanması veya menzil dışı kalma farklı görünür: kapatma çerçevesi yok, **yarım açık soket**.
Uygulamanın 12 sn sessizlik zaman aşımı ve ürün yazılımının "ikinci istemci eskisinin yerine geçer" davranışı bu yüzden **donanımda yeniden
test edilmelidir** (adım 9, 10, 13). Ayrıca mock Saver patlamalarını (`reason=0`, `flags`, taraf başına ToF tetikleyici, soğuma süresi)
modellemez ve FRAME başlığındaki iki ToF mesafesi hep `0xFFFF`'tir; Saver modu ve başlık alanları donanımda ilk kez sınanır.

## 6. Ürün yazılımı sahibine sorulacak sorular: hangi adımdan önce

> 2026-11-08: S1…S24 için kararlar verildi (`open_questions.md` "Decision" sütunu, şartname §7). Aşağıdaki tablo artık "hangi kararı
> o adımda doğrulayın" anlamına gelir. Donanımda ölçülecek değerler: S7 (pil eğrisi), S12 (SOS penceresi), S15 (radyo yükü), S24 (duraklama).

| Adım | Önce yanıtlanmalı |
|---|---|
| 1 El sıkışma | **S8** açılışta hangi mod (`cause=boot`), **S9** ping/pong ve 12 sn zaman aşımı sayımı (kapatma kodu 1001), **S22** beklenmeyen mesajlar / `4001` |
| 3 Mod akışı | **S1** geçersiz `MODE_SET`, **S4** üçlü basış sırası (LowBattery/Critical'da ne olur), **S8** |
| 4 Yakalama | **S19** hatalı argüman ve kamera hatası, **S23** Full'de FRAME_DONE, **S24** akış sırasında yakalama (araya girme, duraklama süresi) |
| 6 Akış | **S2** STREAM_CONTROL sınır dışı değerler, **S3** Full dışında STREAM_CONTROL, **S23** |
| 7 ToF | **S15** hız ve yerleşim (yeni okuma yokken gönderilir mi), **S17** durum alanı ve `0xFFFF` |
| 8 Pil | **S7** % ↔ mV eğrisi, **S11** Kritik'te AP ne zaman kapanır, **S12** SOS penceresi süresi, **S13** AP'nin geri gelişi, **S14** Kritik'te hangi mesajlar yanıtlanır, **S21** %18/%8 onayı; ayrıca **S16** pil yüzdesi tek başına STATUS tetiklemez, **S20** `cause` değeri |
| 9-10 Kopma / sessiz eş | **S6** SOS yeniden bağlanmada, **S9**, **S11** |
| 11 Sürüm | **S22** |
| 12 Bozuk mesajlar | **S18** boş ve metin çerçeveleri, **S22** |
| 14 SOS | **S6**, **S10** (10 denemeden sonra), **S12** |

S5 (Kritik'te `effectiveMode`) ve S20 uygulamayı etkilemez ama günlükleri yorumlamak için gerekir. Bölüm B (S16-S24) yazılım yazılırken
çözülebilir, yine de şartnameye bir satır girmelidir (`open_questions.md` sonu).

## 7. Sonuç tablosu (doldurun)

| Tarih / kişi | Gözlük yazılım sürümü (HELLO `firmware`) | Telefon / Android | Derleme (debug/release) |
|---|---|---|---|
| | | | |

| Adım | PASS / FAIL / ATLANDI | Gözlem (günlük satırı, ölçüm, dosya) | Açık sorun |
|---|---|---|---|
| 1 El sıkışma | | | |
| 2 Yavaş el sıkışma | | | |
| 3 Mod akışı | | | |
| 4 Yakalama | | | |
| 5 Yakalama yanıtsız | | | |
| 6 Akış (fps, `[FRAMES]`) | | | |
| 7 ToF | | | |
| 8 Pil eşikleri | | | |
| 9 Kopma ve yeniden bağlanma | | | |
| 10 Sessiz eş | | | |
| 11 Sürüm uyuşmazlığı (4001) | | | |
| 12 Bozuk mesajlar | | | |
| 13 Tek istemci | | | |
| 14 SOS (aramasız) | | | |
| 15 SOS kartı | | | |
| 16 Geliştirici ekranı | | | |
| 17 Ölçüm istatistikleri | | | |
| 18 Konuşuyor göstergesi / ilerleme çubuğu | | | |
| 19 Burst başına kare | | | |
| 20 Taraf bayrakları (bit1/bit2) | | | |
| 21 Bilgilendirme penceresi odağı | | | |
| 22 Alerjen onay kutuları | | | |
| 23 Ürün kartı okunuşu | | | |
| 24 Ürün sorgusu canlı test | | | |

## 8. SOS deneme modu (eklendi 2026-11-08)

Gerçek arama yapmadan SOS akışını donanımda sınamak için:

```bash
flutter run -d <telefon-id> --dart-define=EYECON_ENV=device --dart-define=EYECON_SOS_DRY_RUN=true
```

- Yalnızca **debug/profile** derlemede çalışır; **release'de yok sayılır** (diğer geliştirme ayarları gibi). Varsayılan kapalı.
- Açıkken arama portu kayıt tutan sahte porttur: kimse aranmaz, günlüğe `[SOS] DRY RUN: no call placed ...` yazılır, gözlüğe
  `SOS_ACK outcome=0` (callPlaced) gider ve telefon **"SOS deneme modu, arama yapılmadı"** der. Acil kişi kontrolü atlanır; kişi kayıtlı olmasa da
  akış sonuna kadar çalışır. Başlangıçta günlükte `UYARI: SOS deneme modu açık` satırı görünür; görünmüyorsa **SOS denemeyin**.
- Bu modda adım 14 (SOS) şöyle denenir: düğmeyi 5 sn basılı tutun; beklenen: tek "deneme" anonsu, gözlükte "arama yapıldı" titreşim deseni,
  gözlük yeniden göndermeyi bırakır. ACK'tan sonra 3 sn içinde tekrar SOS_EVENT gelirse ikinci anons/arama yoktur, aynı ACK tekrar gider; 3 sn'den sonra (yeni 5 sn basış) yeni SOS sayılır:
  tekrar "deneme" anonsu ve yeni ACK gelir. 5 sn basış anında telefon bağlı değilse gözlük 5 sn bağlantı bekler, gelmezse "başarısız" titreşimi çalar
  ve hiçbir şey beklemede kalmaz (SRS UC-02 2a); SOS_EVENT gönderildikten sonra ACK'tan önce bağlantı koparsa yeniden bağlanınca `attempt=1` ile
  sürer (her bağlantıda yeni 10 denemelik bütçe), 5 sn basıştan itibaren en çok 60 sn. Kopma olmadan 10 deneme ACK'sız biterse gözlük
  "başarısız" titreşimini çalar, hiçbir şey beklemede kalmaz ve sonradan yeniden bağlanınca SOS gönderilmez (Q10). Yeni bütçe de
  yeni bağlantıda ACK'sız biterse ya da 60 sn dolarsa aynı "başarısız" titreşimi çalar.
- Bağlantıyı SOS sırasında kesin (gözlüğü menzil dışına götürün): yeniden bağlanınca gözlük `attempt=1` ile tekrar başlar; telefon yine
  aramaz, yalnızca aynı ACK'yı gönderir.
- Kritik pil (<%5) SOS penceresinde telefon 60 sn boyunca 2 sn'de bir yeniden bağlanmayı dener (`open_questions.md` C-26).

## 9. Kararlar D1-D9 sonrası ek beklentiler (2026-11-08)

- **Pil uyarıları gözlüğün bayraklarını izler (D9):** "Gözlük pili yüzde N, düşük." STATUS `lowBattery` bayrağı gelince, "…kritik. Hemen şarj edin." `critical`
  bayrağı ya da MODE_STATE `override=2` gelince söylenir; uygulamanın %15/%5 eşiği yalnızca bayrak yoksa yedektir. Düşük pil Home/Saver'dayken de söylenir
  (bayrak pili izler, modu değil). Adım 8'de yüzde ile bayrağın aynı anda döndüğünü günlükten doğrulayın.
- **"Pil düşük. Tam mod yerine tasarruf modu…" yalnızca Full'de (D1):** `override=1` ancak Düşük pil sınırı Full'ü gerçekten Saver'a indirirse gelir.
  Home/Saver'da pil %14: yalnızca yüzde uyarısı, MODE_STATE değişmez.
- **SOS yinelenen kuralı (D2):** SOS_ACK'tan sonra 3 sn içindeki SOS_EVENT yinelenendir (arama yok, aynı ACK); 3 sn'den sonraki yeni 5 sn basış yeniden arar.
  Bağlantı kopup gelince gözlüğün `attempt=1` olayı da yinelenendir. Gerçek arama olmaması için SOS deneme modunu (bölüm 8) kullanın.
- **Kritik pencere (D4-D7):** SOS etkinken Kritik başlarsa AP, SOS ACK'lanana/başarısız olana/60 sn dolana kadar açık kalır; pencerede yalnızca STATUS, MODE_STATE,
  TOF ve SOS_EVENT gelir (BUTTON_EVENT, STREAM_STATE, FRAME yok); pil ≥%8 olunca AP hemen açılır.

## 10. Simülatörle önceden doğrulandı / donanımda doğrulanacak (eklendi, madde numaraları değişmedi)

Gerçek WebSocket adaptörü, `tools/mock_esp32` simülatörüne karşı loopback'te sınandı (`docs/glasses_simulator.md`,
`mobile_app/test/integration_sim/`). Bu, protokol mantığının uygulama tarafında çalıştığını gösterir; **donanım davranışını göstermez**.

| Madde | Simülatörle önceden doğrulandı | Donanımda doğrulanacak |
|---|---|---|
| 1 El sıkışma | HELLO verisi, boot modu, TOF akışı | Gerçek SoftAP, süreler, SSID/parola |
| 2 Yavaş el sıkışma | 3 sn zaman aşımı ve geri çekilme (kısaltılmış sürelerle); varsayılanlar 0,5-10 sn | Gerçek gecikme |
| 4 / 5 Yakalama | requestId eşleşmesi, yanıtsızlıkta "Kamera karesi alınamadı." | Gerçek aktarım süresi (nesne 2 sn / metin 4 sn), kamera hatası |
| 7 ToF | Simüle edilmiş yaklaşma profili (sol / sağ / iki yan) → `ObstaclePipeline` → telefondan gözlüğe giden HAPTIC'in yönü (sol / sağ / ikisi) ve gücü; tek karede bir kare; 2,0 → 2,5 m yeniden silahlanma (`tof_trigger_test`, `glasses_sim_liveness_tof_test`) | Gerçek sensör değerleri, refleks titreşimi (Wi-Fi'dan bağımsız), anonslar, 20 mesaj/sn radyo yükü (S15) |
| 9 Kopma ve yeniden bağlanma | Kopma sonrası yeniden bağlanma, son kullanıcı modunun geri gelmesi; **yarı açık soket** (kapanış çerçevesi yok, pong yok, mesaj yok): kısaltılmış sınırın altında bağlantı korunur, üstünde "Gözlük bağlantısı koptu." ve sessizlik bitince yeniden bağlanma | **Gerçek Wi-Fi kaybı.** Simülatördeki sessizlik gerçek kopma değildir: TCP/radyo davranışı, gerçek sürelerle (12 sn) yeniden bağlanma ve eski yarı açık soketin yenisiyle değişmesi donanımda ölçülür |
| 10 Sessiz eş | Uygulamanın kendi kuralı: sessizlikten sonra (testte 1 sn, üretimde 12 sn) kayıp | Gerçek 12 sn; dart:io'nun 5 sn'lik WebSocket ping'i; **gözlüğün** "2 kaçırılan pong ya da 12 sn" kuralı (simülatörde yok) |
| 11 Sürüm uyuşmazlığı | close 4001, `incompatible`, döngü yok | Gözlükte sürüm enjeksiyonu mümkün mü |
| 12 Bozuk mesajlar | Rastgele/kesik/bilinmeyen/büyük girdide çökme yok | Gerçek bozulma biçimleri |
| 14 SOS | SOS_EVENT tekrarı, SOS_ACK ile durma, kopmada tek arama | Gerçek 5 sn basış, titreşim desenleri, gerçek arama |
| 19 Burst | Bir kare uçuşta, bit0 ilk karede; belgelenen yan başına tetik (< 2,0 m, > 2,5 m yeniden silahlanma, kurtarma süresi) simülatörün uyguladığı haliyle; burst sırasında düğme / capture araya girerse burst bozulmaz ve `DetectorArbiter` kullanıcı önceliği | Gerçek burst kare sayısı ve süre dağılımı; **ürün yazılımının** tetik / bekleme davranışı (simülatör belgeyi uygular, ürün yazılımını değil; belirsiz alanlar `glasses_simulator.md`'de) |
| 3, 6, 8, 13, 15-18, 20-24 | **Simülatörle doğrulanmadı** (testlerde yok) | Donanımda / telefonda |

Hepsi **donanımda doğrulanmadı** olarak kalır; tablo yalnız "önceden elendi" demektir.

## 11. Firmware sahibinden cevap bekleyen sorular

Telefon tarafının tahmin etmediği noktalar tek belgede: [`docs/questions_for_firmware.md`](questions_for_firmware.md) (6 soru). Etkilenen adımlar: 4, 9, 10, 12, 14, 19, 20
(satırlarında "Cevap bekliyor" notu var). Telefon tarafı canlılık kuralı: `docs/device_protocol_v2.md` §7.10.

## 12. Arka planda çalışma (eklendi 2026-11-09, **telefonda doğrulanmadı**)

`EyeconForegroundService.kt` değişti: Wi-Fi kilidi, 30 dk zaman sınırlı (25 dk'da yenilenen) kısmi wake lock, hata/görev kaldırılınca bırakma. Hiçbiri telefonda denenmedi.

| # | Madde | Beklenen | Sonuç |
|---|---|---|---|
| 12.1 | Başlat, ekranı kapat, cebe koy, **10 dk** bekle | Bağlantı kopmaz; gözlük düğmesi/SOS ve engel uyarısı (ses + titreşim) çalışır | [ ] |
| 12.2 | Ekran kapalı, telefonu 30+ dk hareketsiz bırak (Doze) | Koparsa mevcut yeniden bağlanma devreye girer ve "Gözlük bağlandı." söylenir; wake lock yenilemesi sonrası da sürer (`adb shell dumpsys power \| findstr eyecon:link`) | [ ] |
| 12.3 | Android 13+: bildirim iznini **reddet**, Başlat | Çökme yok; TTS bir kez bilgi verir; servis yine başlamayı dener, asistan çalışır | [ ] |
| 12.4 | Ayarlar > Arka planda çalışma: pil kısıtlaması **açıkken** 12.1'i tekrarla | Davranışı kaydedin (kopma süresi); düğme sistem pil penceresini açar, dönüşte durum yenilenir | [ ] |
| 12.5 | Pil kısıtlaması **kapalıyken** 12.1 ve 12.2'yi tekrarla | 12.4 ile karşılaştırın | [ ] |
| 12.6 | TalkBack açık, servis çalışırken | "EyeCon çalışıyor" bildirimi sesli gürültü yapmaz (sessiz kanal, bir kez okunur); dokununca uygulama açılır | [ ] |
| 12.7 | Durdur, sonra uygulamayı son uygulamalardan kaydır | Bildirim kalkar; `dumpsys power` ve `dumpsys wifi` içinde `eyecon:link` kilidi kalmaz | [ ] |
| 12.8 | Ekran kapalıyken Wi-Fi kilidinin etkisi | Android 10+ `FULL_LOW_LATENCY` modu ekran kapalıyken sistem tarafından yok sayılabilir; bu durumda 12.1 kopuyorsa kaydedin | [ ] |

## 13. Ürün sorgusu mobil veriyle (eklendi 2026-11-10, **telefonda ve SIM'li cihazda doğrulanmadı**)

Gözlüğün SoftAP'ına bağlıyken süreç o ağa bağlıdır ve ağda internet yoktur; ürün sorgusu bu yüzden Android'de mobil veri ağından (`ProductHttp.kt`, `requestNetwork`) çıkar. Test telefonunda SIM olmadığı için bu yol hiç ölçülmedi.

- [ ] (a) SIM'li telefonla, gözlüğün SoftAP'ındayken Geliştirici seçenekleri → "Ürün sorgusu testi" **bulundu** dönmeli (HTTP durumu 200, kullanılan ağ "mobil", ürün adı ve ham `allergens_tags` / `traces_tags` görünmeli).
- [ ] (b) Mobil veri kapalıyken aynı test ve gerçek barkod sorgusu **ağ yok** demeli (hemen, 5 sn beklemeden) ve metin okumasında alerjen OCR taraması çalışmaya devam etmeli.
- [ ] (c) Sorgu sırasında gözlük bağlantısı kopmamalı: STATUS / liveness sürekliliği sorgu öncesi, sırası ve sonrasında kesintisiz olmalı; "Ağ durumu" satırlarında süreç gözlük ağına bağlı kalmalı.

## 14. Yönlendirmeli barkod taraması (eklendi 2026-11-10, **telefonda ve gözlükte hiç denenmedi**)

Metin Oku artık 15 sn bütçeli, sesle yönlendirmeli bir tarama yapar (`ScanSession`, `ScanGuidance`, `FrameQualityAnalyzer`). Aşağıdaki sayılar BAŞLANGIÇ değerleridir; yalnız `test/fixtures/barcodes` ve onların sentetik bulanık/karanlık/parlak türevleriyle denendi. Dosya: `lib/domain/services/frame_quality.dart`.

- [ ] (a) **Eşik kalibrasyonu.** Geliştirici ekranı → Barkod bölümündeki kare tablosundan (kare no, bulanıklık, parlaklık, parlama, sınıf) gerçek karelerle `kBlurScoreMin` (250), `kDarkMeanMax` (60), `kGlareRatioMax` (0.35) değerlerini ayarlayın: keskin ve okunan karelerin hepsi `ok`, kasıtlı bulanık/karanlık/yansımalı karelerin hepsi ilgili sınıfta çıkmalı. Normal ışıkta, parlak etikette ve dokulu arka planda ayrı ayrı bakın (düz beyaz fixture'lara göre skorlar farklı çıkar).
- [ ] (b) **İzolat süresi.** Kare tablosundaki "analiz ms" sütunu: arka plan izolatında ölçüm, kare başına barkod taramasından (tarama ms) belirgin biçimde kısa olmalı ve arayüzü takmamalı. Kayıt: ______ ms (telefon modeli: ______).
- [ ] (c) **İpucu tonu ve zamanlaması.** Metinler (karanlık / biraz uzaklaştırın / ışık yansıyor / çevirin / alt veya arka yüz) kulağa yönlendirici mi, rahatsız edici mi? 4 sn aralık ve aynı ipucunun 6 sn tekrar engeli (`ScanGuidance`) yeterli mi? TalkBack açıkken ipuçları çift okunmamalı. Sonuç konuşması ipucuyla kesilmemeli.
- [ ] (d) **Meşale.** Karanlık odada iki kare sonra meşale yanmalı, oturum bitince (bulununca, süre dolunca, ekrandan çıkınca) sönmeli. Meşalesiz telefonda sessizce devam etmeli. Gözlük ortamında hiç denenmemeli.
- [ ] (e) **Gözlük kamerası.** Odak mesafesi (en yakın keskin mesafe, cm) ve çözünürlük: kare tablosunda aynı barkodu 10, 20, 30 cm'den deneyin; hangi mesafede `ok` ve hangisinde okunuyor? Gözlükte meşale yok; "karanlık" ipucu yeterli mi?
- [ ] (f) **Süre bütçesi.** 15 sn gerçek kullanımda çok uzun mu kısa mı (`kScanBudget`, `scan_session.dart`)? Barkodsuz bir yüzeyde "Barkod bulunamadı. Ürünü ters çevirin veya sağa sola döndürün." söylenmeli ve oturum BİTMELİ (OCR yok; yeniden denemek için çift basış). Ayrıntı: §17.

## 15. Release APK ile gözlük ağı (eklendi 2026-11-13, **telefonda denenmedi**)

Release APK'da ağ izinleri `aapt dump permissions` ile doğrulandı (INTERNET, ACCESS/CHANGE_NETWORK_STATE, ACCESS/CHANGE_WIFI_STATE, NEARBY_WIFI_DEVICES). Manifest'te cleartext ayarı yok ve gerekmiyor: Android gömme katmanı `dart:io` için düz `ws://` bağlantısını kısıtlamaz (`mock_plan.md` Q4, kaynak incelemesiyle; cihazda kanıt bu madde). Derleme: `flutter build apk --release --dart-define=EYECON_ENV=device`.

- [ ] (a) **Bağlanma.** Release APK ile **Başlat**: telefon SoftAP'a katılır, `ws://192.168.4.1:8765/ws` açılır, "Gözlük bağlandı." söylenir. `Non-https connection ... is not supported by the platform` hatası görülürse kaydedin (Q4 yanlışlanmış olur).
- [ ] (b) **Kopma / dönüş.** Gözlüğün gücünü kesip geri verin (ya da menzil dışına çıkıp dönün): "Gözlük bağlantısı koptu.", sonra kendiliğinden yeniden bağlanma ve "Gözlük bağlandı." (adım 9 ile aynı beklenti, release derlemede). Süre: ______ sn.

## 16. Hotspot provası (eklendi 2026-11-18, **telefonda hiç denenmedi**)

Gözlük olmadan, `dev-next`'in `NetworkJoiner` yoluyla ağa katılma ve WebSocket bağlantısı denenir (`EYECON_NET=wifi`, varsayılan; "Ayarlar > Gözlük > Bağlantıyı dene" ve **Başlat**). Spike dalının (`SoftApConnector`) adımları bu yola uyarlandı; spike dalı birleştirilmedi.

**Topoloji (düzeltilmiş):**
- **Telefon B** = hotspot. WPA2, parola 8-63 karakter. Ağ adı ve parola yalnız elle girilir; repoya, günlüğe, ekran görüntüsüne girmez.
- **Laptop** hotspot'a bağlı; `tools/mock_esp32` laptop'ta çalışır (`dart run bin/mock_esp32.dart --port 8765 --scenario happy_path`). Sunucu tüm arayüzleri dinlemelidir (loopback değil).
- **Test telefonu** (uygulama) hotspot'a uygulamanın kendisi katılır (sistem penceresi çıkar).
- Adres: `EYECON_DEVICE_URI=ws://<laptop'un hotspot IP'si>:8765/ws` (`ipconfig`'te hotspot'a bağlı bağdaştırıcının IPv4'ü). **Hamachi IP'si kullanılmaz** (Hamachi adresi telefona hotspot üzerinden ulaşmaz).
- Windows güvenlik duvarında **TCP 8765** gelen bağlantıya açık olmalı (Özel ağ profili; hotspot ağı "Genel" görünürse kural o profile de uygulanmalı).
- **Derleme release olmamalı:** `EYECON_DEVICE_URI` ve `EYECON_NET` release'de yok sayılır (`device_connection_config.dart`). Debug ya da profile derleme kullanın: `--dart-define=EYECON_ENV=device --dart-define=EYECON_NET=wifi --dart-define=EYECON_DEVICE_URI=ws://<ip>:8765/ws`.
- Süreler elle ölçülmez: **`[NET] sonuç=<sınıf> süre=<ms> ms`** satırlarından okunur (`joined`, `userDenied`, `timeout`, `invalid`, `failed`, `lost`). Android reddedilen pencereyi, bulunamayan ağı, yanlış parolayı ve zaman aşımını ayırt etmez; hepsi `failed` görünür. `userDenied` yalnız `denied` (ağ izni yok) kodudur. Hangisi olduğunu **ayırmak için süreyi** kaydedin, ama sezgiyle sınıflandırmayın.

| # | Adım | Beklenen / not |
|---|---|---|
| 1 | Hotspot açık, doğru ağ adı/parola ile **Bağlantıyı dene** ya da **Başlat** | Sistem penceresi çıkar; onaylanınca `[NET] sonuç=joined süre=...` ve "Gözlük bağlandı." |
| 2 | Bağlıyken mock sunucuyla el sıkışma | İnternetsiz ağda HELLO/ToF/kare akar; sunucu günlüğünde bağlantı görünür |
| 3 | Bağlıyken tarayıcı / uygulamanın interneti | Süreç hotspot ağına bağlıdır; ağın internet çıkışı yoktur. Uygulamanın interneti **yok değildir**: ürün sorgusu `ProductHttp` ile hücresel ağdan gider. **SIM'siz telefonda bu test edilemez** (yalnız "mobil veri yok" yolu görülür). Sistemin "internet yok" uyarısı gösterip göstermediğini not edin |
| 4 | Bağlıyken yeniden katılma (**Yeniden dene**) | Önceki istek yenisiyle değişir; yine `joined` |
| 5 | Sistem penceresini **reddet** | `[NET]` sınıfı büyük olasılıkla `failed`; süreyi kaydedin |
| 6 | **Yanlış parola** | `failed`, gecikmeli; ek sistem mesajı çıkıp çıkmadığını not edin |
| 7 | Ağ menzilde değil / hotspot kapalı | `failed`; süre bekleme süresine (varsayılan 30 sn) yakın mı not edin. Asistan 3 denemeden sonra "ağ" hatasını bir kez söyler |
| 8 | Bağlıyken hotspot'u kapat | `[NET] sonuç=lost süre=...` (katılımdan beri geçen süre); süreç ağdan çözülür |
| 9 | Hotspot'u geri aç | Android ağı kendisi getirir; bağlantı yeniden kurulur ("Gözlük bağlandı.") |
| 10 | **Durdur** | `idle`; Wi-Fi olağan ağa döner |
| 11 | **ATLANIR:** Android 9 ve altı cihaz | Prova telefonu API 29+; `unsupported` yolu cihaz gerektirir, birim testle kapsanır |
| 12 | Düz `ws://` (cleartext) engeli var mı | Release `EYECON_DEVICE_URI` kabul etmediği için hotspot'ta **profile** derleme (`flutter build apk --profile`, aynı ana manifest) kullanın; engel varsa **Çarşamba sonrası** cleartext ayarı eklenir. Gerçek gözlükle release doğrulaması §15 (a) |
| 13 | **ATLANIR:** SOS araması sürerken ağ | Hücresel arama SIM ister; test telefonunda SIM yok. Gerçek arama zaten `EYECON_REAL_CALL` ve SIM'li cihaz ister |
| 14 | **Elle:** günlük incelemesi | `adb logcat` ve uygulama günlüğünde ağ adı ve parola **aranarak** bulunmadığı kontrol edilir (otomatik değil) |


## 17. Barkod + içindekiler akışı (eklendi 2026-12-09, **telefonda ve gözlükte hiç denenmedi**)

Gözlükte çift basış → barkod taraması (15 sn). Barkod okununca Open Food Facts sorgusu (5 sn). Alerjen verisi yoksa ya da sorgu yapılamadıysa içindekiler taraması (en çok 20 sn). Tüm oturumun taraması + sorgusu 40 sn ile sınırlıdır. Her cümle hem söylenir hem ekranda görünür; ekran okuyucu ikinci kez okumaz (canlı bölge yok). Alerjen profili boş olmayan bir hesapla deneyin (örn. süt, fındık).

| # | Senaryo | Beklenen (cümleler birebir) |
|---|---|---|
| 1 | Barkodlu, OFF'ta alerjen verisi olan ürün | "Barkod okundu, ürün aranıyor." sonra ürün adı + alerjenler; profille eşleşme varsa "Dikkat: ... var." önce. İçindekiler taraması başlamaz |
| 2 | OFF'ta olmayan barkod | "Ürün Open Food Facts'te bulunamadı. Şimdi içindekiler kısmına bakacağız. Ürünün içindekiler yazısını kameraya gösterin." sonra içindekiler taraması |
| 3 | OFF'ta var ama alerjen alanı boş / internet yok / zaman aşımı / sorgu kapalı | "Ürün bilgisi alınamadı. Şimdi içindekiler kısmına bakacağız. ..." ("bulunamadı" ASLA denmemeli) |
| 4 | Barkodsuz yüzey (karanlık sahne dahil) | 15 sn sonra "Barkod bulunamadı. Ürünü ters çevirin veya sağa sola döndürün." bir kez, oturum biter. Karanlıkta "Ortam karanlık." ipucu 4 sn'den sık değil |
| 5 | İçindekiler yazısını göster | "İçindekiler" başlığı ya da 40 harf görülünce durur. Eşleşmede "Dikkat: metinde süt, ... geçiyor. Okuma hatası olabilir; etiketi kontrol edin."; yalnız iz için "Dikkat: süt izi içerebilir." |
| 6 | İçindekilerde eşleşme yok, başlık okundu | "Seçtiğiniz alerjenler okunan metinde bulunamadı. Okuma eksik olabilir, bu bir garanti değildir; etiketi kontrol edin." |
| 7 | Başlık okunamadı / metin kısa | "İçindekiler tam okunamadı; alerjenler hakkında bir şey söyleyemiyorum. Etiketi kontrol edin." (karşılaştırma sonucu söylenmez) |
| 8 | İçindekilerde hiç yazı yok | "Yazı bulunamadı. Ürünü çevirin veya sağa sola döndürün." bir kez, oturum biter |
| 9 | Tarama sürerken ikinci çift basış | Sessiz iptal (yeni cümle yok), engel anonsları serbest. Hemen ardından yeni çift basış yeni oturum açar |
| 10 | Tarama sürerken gözlüğü kapat / bağlantıyı kes | "Gözlük bağlantısı koptu, tarama durduruldu." Son kareye OCR yapılmaz |
| 11 | Oturum sürerken engel | Engel anonsları bekler (Danger hariç); oturum bitince serbest. Toplam 40 sn'yi aşmamalı: süreyi kaydedin |
| 12 | Her ekran | Yeni mesajlar ekranda var, TalkBack'te çift okunmuyor, alerjen sonucu ayrı satırda |

Doğrulanmadı / ölçülecek: gerçek OCR'ın başlık okuma oranı, `ingredients_text_tr` alanının gerçek OFF yanıtındaki adı ve doluluğu (kayıtlı fixture'larda yok), ~1 kare/sn hızı ve 20 sn önerisi, gözlük kopmasında `WsModePort`'un Grace durumuna düşmesinin gerçek kopmada zamanlaması.
