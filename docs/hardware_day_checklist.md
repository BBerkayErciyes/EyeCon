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
| 0.2 | **S1…S15 ürün yazılımı sahibinden yanıtlanmış** ve şartname güncellenmiş (bölüm A "ürün yazılımı v2 uygulamasını engeller") | [ ] |
| 0.3 | Telefon: Android, kamera ve bildirim izni, **Gözlük Wi-Fi bilgisi** kayıtlı (Ayarlar → *Gözlük ağ adı (SSID)* ve *Gözlük Wi-Fi parolası* → *Gözlüğü kaydet*; ya da kurulumun gözlük adımı). Ağ katılımı `WifiNetworkSpecifier` ile yapılır; ilk seferde sistem onay penceresi çıkar | [ ] |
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
| 3 | **Mod akışı** (`mode_flow`) | Düğmeyle üçlü basış; ayrıca uygulama Ayarlar → *Çalışma modu* | Ev → Tasarruf → Tam → Ev; her değişimde `MODE_STATE` (`cause=button` veya `phone`); telefon arayüzü yalnızca bu yanıtla değişir; geçersiz `MODE_SET` davranışı kaydedilir | S1, S4, S8 | [ ] | |
| 4 | **Yakalama** (`capture_no_reply`) | Tek basış (VGA), çift basış (SVGA, OCR) | `CAPTURE_REQUEST` → `FRAME reason=2`, `requestId` yankısı; tek basışta sonuç sesli okunur; Full'de istek sırasında akış kısa durur | S19, S23, S24 | [ ] | |
| 5 | **Yakalama yanıtsız** | Ürün yazılımı sahibinden kamera hatası/yanıtsızlık iste (yoksa atla) | 4 sn sonra uygulama zaman aşımı, hata anonsu | S19 | [ ] atla | |
| 6 | **Akış** (`streaming`) | Tam mod, 60 sn | `FRAME reason=1`, varsayılan 10 fps; `[FRAMES]` satırı ~5 sn'de bir; `STREAM_CONTROL` ile fps düşürme (`STREAM_STATE` yankısı) | S2, S3, S23 | [ ] | bölüm 4'teki ölçümler |
| 7 | **ToF** (`tof_stream`) | Elinizi sol/sağ sensöre 2 m → 0,3 m yaklaştırın | Her yanda `TOF`; "Solda engel, …" anonsları; 0,5 m altında Danger "Dikkat!"; sensör boşken status 1/2 + `0xFFFF`; refleks titreşimi **Wi-Fi'dan bağımsız** çalışır | S15, S17 | [ ] | Gözlük TOF oranı ve radyoya yük: S15 |
| 8 | **Pil eşikleri** | Pil %15 altı / %5 altı için güç kaynağı ya da ürün yazılımı komutu (gerçek deşarj beklemeyin) | <%15 LowBattery (Full → Saver, "Gözlük pili yüzde 14, düşük." + "Pil düşük. Tam mod yerine tasarruf modu kullanılıyor."); <%5 Critical ("…kritik. Hemen şarj edin."), AP kapanır; çıkış ≥%18 ve ≥%8 | S7, S11, S12, S13, S14, S21 | [ ] | `critical_drop` mock: bağlantı kopar |
| 9 | **Kopma ve yeniden bağlanma** (`drop_reconnect`) | Gözlüğü menzil dışına götür veya gözlüğün gücünü kes (gerçek kopma), sonra geri getir | "Gözlük bağlantısı koptu."; 0,5/1/2/5/10 sn geri çekilmeyle yeniden bağlanır; yeni HELLO; MODE_STATE `sync`/`boot`; eski yarım açık soket yeni bağlantıyla değişir | S6, S9, S11 | [ ] | **Bilinen boşluk: aşağıda** |
| 10 | **Sessiz eş** (`silent`) | Ürün yazılımı pong/mesaj göndermesin (ya da kablosuz bağı bozun) | 12 sn sonra uygulama bağlantıyı koptu sayar | S9 | [ ] | |
| 11 | **Sürüm uyuşmazlığı** (4001) | Ürün yazılımı sahibi `protoVersion/minCompatible` değiştirilmiş bir HELLO göndersin (mock'ta `helloProtocolVersion`, `helloMinCompatible` alanlarıyla yapılıyor) | `HELLO_ACK(status=1)`, kapanış kodu **4001** `protocol_mismatch`, durum "Uyumsuz gözlük", yeniden bağlanma döngüsü yok | S22 | [ ] | Gözlük tarafında bu enjeksiyonun mümkün olduğu doğrulanmadı |
| 12 | **Bozuk mesajlar** (`malformed`) | Ürün yazılımı sahibi bilinmeyen tip `0x7f`, kısa TOF, kısa FRAME, boş mesaj göndersin | Bağlantı **açık kalır**, mesajlar yok sayılır; uygulama hata vermez | S18, S22 | [ ] | Kısa bilinen tip `protocolErrors` akışına gider; akışı dinleyen yok (`mock_plan.md` D6) |
| 13 | **Tek istemci** | İkinci telefonla aynı gözlüğe bağlanmayı dene | Yeni bağlantı eskisinin yerine geçer | – | [ ] | |
| 14 | **SOS** (`sos_no_ack`) | **GERÇEK ARAMA YAPMAYIN.** Bölüm 3'e bakın | Yalnızca acil kişi kayıtlı değilken ve ürün yazılımı sahibi izin verirse: SOS_EVENT, `SOS_ACK outcome=2` | S6, S10, S12 | [ ] kısıtlı | |

## 3. Denenmemesi gerekenler

- **Gerçek SOS araması.** Gözlük modunda arama portu **gerçek** adaptördür (`AndroidCallAdapter`; yalnızca `mock` ortamında sahte). Bu yüzden
  düğmeyi 5 sn basılı tutmayın ve acil kişi olarak gerçek numara kaydetmeyin. Kayıtlı doğrulanmış kişi yoksa uygulama aramaz ve
  `SOS_ACK outcome=2` (başarısız) gönderir (`sos_controller.dart`: `no_verified_contact`). SOS zamanlaması, yeniden iletim (1 sn, en çok 10) ve
  gözlükteki titreşim desenleri için ürün yazılımı sahibiyle ayrı, aramasız bir test planlayın.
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
| **Radyo yükü** | Full akış (10 fps JPEG) + 40 TOF/sn birlikte | S15: sığıp sığmadığı doğrulanmadı |
| **Pil eşikleri** | gerçek ADC ile giriş/çıkış %15/%18, %5/%8 | S7, S21 |
| **Ping/pong** | Uygulama 5 sn'de bir ping, 12 sn sessizlik = kopuk; ürün yazılımı 2 kaçırılan pong veya 12 sn | S9 |

## 5. Bilinen boşluk: mock'taki "kopma" gerçek kopma değildir

Mock'un `drop_reconnect` senaryosu bağlantıyı bir **WebSocket kapatma çerçevesiyle** (kod 1011) bitirir; `dart:io` TCP sıfırlaması (RST)
gönderemez. Gerçek bir Wi-Fi kaybı, AP'nin kapanması veya menzil dışı kalma farklı görünür: kapatma çerçevesi yok, **yarım açık soket**.
Uygulamanın 12 sn sessizlik zaman aşımı ve ürün yazılımının "ikinci istemci eskisinin yerine geçer" davranışı bu yüzden **donanımda yeniden
test edilmelidir** (adım 9, 10, 13). Ayrıca mock Saver patlamalarını (`reason=0`, `flags`, taraf başına ToF tetikleyici, soğuma süresi)
modellemez ve FRAME başlığındaki iki ToF mesafesi hep `0xFFFF`'tir; Saver modu ve başlık alanları donanımda ilk kez sınanır.

## 6. Ürün yazılımı sahibine sorulacak sorular: hangi adımdan önce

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
