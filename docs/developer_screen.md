# Geliştirici ekranı (diagnostics)

## Amaç
Donanım gününde ve ölçümlerde (W12 dahil) gözlükle telefon arasındaki durumu telefonun kendisinde görmek:
bağlantı, protokol sürümü, mod bildirimleri, sayaçlar ve olay günlüğü. **Yalnızca gözlem**: ekran hiçbir
mesaj göndermez, hiçbir denetleyicinin davranışını değiştirmez. Tek eylem "Bağlantıyı yeniden dene"dir (mevcut
`retry`, yalnız device ortamında).

## Nasıl açılır
- Debug ve profile derlemelerinde: Ayarlar'ın en altında **Geliştirici seçenekleri** satırı her zaman vardır.
- Release derlemesinde varsayılan **gizli**: Ayarlar'ın en altındaki "Sürüm 1.0.0" satırına 7 ardışık dokunun
  (son dokunuştan 2 sn sonra sayaç sıfırlanır). Mod kalıcıdır (`UserSettings.developerMode`, SQLite şema sürüm 6,
  sütun `developer_mode`). Ekranın altındaki "Geliştirici modu" anahtarı ile kapatılır.
- Gizliyken sürüm satırı ve giriş ekran okuyucuda durak eklemez.

## Hangi veri, neden
| Bölüm | Veri | Neden |
|---|---|---|
| Bağlantı | durum (listening, connected, incompatible, networkFailed), yalnız `host:port`, gözlük ağ adı, mod, pil, sinyal, SOS durumu | Bağlantı sorunlarını ve rejoin sonucunu görmek |
| Protokol | HELLO sürümü (v, min), gözlük yazılımı, son MODE_STATE (kullanıcı, etkin, geçersiz kılma, neden) | Beklenen sürüm ve `cause` değerlerini doğrulamak |
| Sayaçlar | alınan kare, gönderilen FRAME_DONE, ToF ve STATUS mesaj sayısı, bilinmeyen mesaj, son ToF sol/sağ, yakalama (tamam, zaman aşımı, son süre ms) | Akışın sürdüğünü ve Saver/FRAME_DONE oranını görmek |
| Olay günlüğü | bağlantı geçişleri, MODE_STATE, SOS geçişleri, yakalama zaman aşımı, "yeniden dene" eylemi | Olayların sırası. En çok 300 giriş (halka tamponu), ekranda son 100 |
| Model ve performans | model profili, son çıkarım süresi | Yalnız mevcut veri; yoksa "veri yok" |

Kare ve ToF akışı (sıcak yol) günlüğe **satır yazmaz**; yalnızca sayaç artırılır.

## Gizlilik kuralları
- Parola, telefon numarası, kare görüntüsü ve kişisel veri ekrana veya günlüğe yazılmaz.
- Her günlük satırı yazılırken ve dışa aktarırken `redactDiagnostics` uygulanır: telefon numarası örüntüsü
  `[numara]`, "parola/password/psk/şifre: ..." örüntüsü `[gizli]` olur.
- "Kopyala" yalnızca panoya yazar (dosya yok, paylaşma yok); kopyalanan metinde gözlük ağ adı `[ssid]` olarak maskelenir.
  Ekranda ağ adı görünür (gözlük etiketindeki ad).

## Donanım günü ve W12 ölçümünde kullanım
- **Yakalama zaman aşımı (SRS 2 sn; nesne tanıma 2 sn, metin okuma 4 sn):** "Yakalama: N tamam, M zaman aşımı, son X ms" satırı.
  `captureFrame` her isteğin süresini ve zaman aşımını gözlemler. Çift basış (metin) ve tek basış (nesne) sonrası
  "son X ms" gerçek aktarım süresini verir; Metin okumada 2 sn'yi aşan ama 4 sn'de dönen yakalamalar M'ye girmez, X'ten görülür.
  Zaman aşımı olursa günlükte "yakalama: zaman aşımı (… ms)" satırı çıkar. Birkaç ölçüm için X her yakalamada
  üzerine yazılır; bu yüzden ölçümleri tek tek not alın.
- **HELLO sürümü ve MODE_STATE nedeni:** Protokol bölümü ve günlükte `connected (HELLO v2, min 2, yazılım)` ile
  `neden=boot/phone/button/override/sync`.
- **ToF ve kare sayaçları:** Saver'da kare sayısı burst'lerle artar; FRAME_DONE sayısı kare sayısına yakın olmalı
  (Full'de FRAME_DONE artmaz).

## Sınırlamalar
- Gecikme (uçtan uca) ölçüm hattı **yok**; yalnız yakalama süresi ve son çıkarım süresi (varsa) gösterilir.
- TTS "bitti" olayı yok; konuşma süresi ölçülemez.
- Rejoin/ağ katılma olayları ayrı satır olarak yazılmaz; yalnız bağlantı durumu geçişleri (listening,
  networkFailed...) görünür.
- Mock ortamında mevcut mock komutları bu ekrana taşınmadı (ana ekrandaki geliştirici paneli kullanılır).
- Sayaçlar ve istatistikler uygulama oturumu boyunca birikir; "Sayaçları sıfırla" ile sıfırlanır (aşağıda).
- Burst başına kare: FRAME bayrakları (bit0 ilk kare) ve `reason` (Saver) `CameraFrame`e salt-okunur taşınır; bit0 yeni burst başlatır, sonraki Saver kareleri sayılır, istek ve akış kareleri sayılmaz. Açık (sürmekte olan) burst özete dahildir. Yalnız gözlem, hiçbir karar bu alana bağlı değildir. Mock/telefon kamerasında bayrak olmadığından "veri yok". **Donanımda doğrulanmadı.**
- Çıkarım süresi yalnız asistanın her görüntü raporundaki mevcut `timings.inference` değerinden beslenir (yeni ölçüm hattı yok); rapor yoksa "veri yok".
- Yakalama süresi istatistiği yalnız tamamlanan yakalamaları içerir; zaman aşımları ayrı sayılır (süreleri 2-4 sn olup dağılımı bozardı).

## İstatistikler (Sayaçlar ve Model ve performans bölümleri)
Son 200 örnek üzerinde (`RollingStats`, sınırlı bellek) min, maks, ortalama, p50, p95 (en yakın sıra yöntemi).
| Satır | Anlamı |
|---|---|
| Yakalama zaman aşımı oranı | zaman aşımı ÷ (tamam + zaman aşımı), yüzde |
| Yakalama süresi (ms) | tamamlanan yakalamalar: n, min, maks, ort, p50, p95 |
| Yakalama 2 sn üstü (SRS hedefi) | süre > `kSrsCaptureTarget` (2 sn) olan tamamlanan yakalamalar **artı** tüm zaman aşımları (kümülatif) |
| Yakalama 4 sn ve üstü (metin okuma sınırı) | zaman aşımları artı süresi `kTextCaptureTimeout` (4 sn) ve üstü olan tamamlananlar |
| FRAME_DONE/kare oranı | gönderilen FRAME_DONE ÷ alınan kare. Saver ve istek kareleri onaylanır; Full akışı onaylanmaz |
| Burst başına kare | Saver burst başına kare sayısı: n, min, maks, ort, p50, p95; "veri yok" = burst görülmedi |
| Çıkarım süresi (ms) | görüntü raporlarının çıkarım süresi; yoksa "veri yok" |

Eşik sabitleri `application/diagnostics/rolling_stats.dart` içindedir; değerler protokol belgesinden (D8: nesne tanıma 2 sn, metin okuma 4 sn, SRS 2 sn).

**Sayaçları sıfırla:** yalnız geliştirici ekranında. Sayaçları ve istatistikleri sıfırlar (gözlükteki bağlantı sayaçlarına dokunmaz; ekran
farkı gösterir). Olay günlüğü silinmez, "sayaçlar sıfırlandı" satırı eklenir. **Kopyala** çıktısı aynı redaksiyonla istatistik özetini içerir.

### W12'de capture 2 sn / 4 sn ölçümü
1. Ölçümden önce **Sayaçları sıfırla**; hep aynı çözünürlük/mod koşulunda (ör. Saver, Full ayrı turlar).
2. Her koşul için **en az 30 tamamlanmış yakalama** toplayın (p95 için anlamlı alt sınır; 200'e kadar pencere tutulur). Tur başına
   yakalama sayısı 200'ü aşarsa p50/p95 son 200'ü kapsar, eşik sayaçları tümünü.
3. Rapora yazın: koşul (mod, çözünürlük, mesafe), n (tamam), zaman aşımı oranı, min/p50/p95/maks (ms), "2 sn üstü" ve "4 sn ve üstü" sayıları,
   FRAME_DONE/kare oranı. **Kopyala** çıktısını olduğu gibi ekleyin.
4. Yorum: p95 ≤ 2000 ms ve "2 sn üstü" = 0 ise SRS hedefi tutuyor; "2 sn üstü" > 0 ama zaman aşımı oranı 0 ise 4 sn sınırı yeterli, 2 sn hedefi
   tutmuyor; zaman aşımı oranı > 0 ise sınır yetersiz (D8'in yeniden değerlendirilmesi gerekir). Bu eşikler bir öneridir, karar sahibinindir.

Sınırlamalar: TTS "bitti" olayı artık var (`TtsPort.events`, ana ekranda "Konuşuyor…" ve okuma çubuğu), ancak toplam konuşma süresi hâlâ ölçülmüyor ve bu ekranda gösterilmiyor; uçtan uca gecikme yok; çıkarım süresi yalnız asistan görüntü raporu üretiyorsa dolar.
Bu istatistik düzeni **donanımda doğrulanmadı**.

---

# Geliştirici ekranı v2 (Kullanıcı / Geliştirici modu) — tasarım

> Durum: tasarım + uygulama dalı `berkay/dev-screen` (taban `feat/hw-bench`; `mobile_app` açısından `dev-next` ile aynı).
> Bu bölüm yukarıdaki "yalnızca gözlem" ilkesini **bilerek genişletir**: v2 ekranı gözlükle konuşan **kontroller** de içerir
> (MODE_SET, STREAM_CONTROL, HAPTIC, CAPTURE_REQUEST). Eski Ayarlar > Geliştirici seçenekleri tanılama sayfası **olduğu gibi kalır**.
> Kullanıcı ekranı (Ana ekran ve sekmeler) değişmez; yeniden tasarımı ayrıca yapılacak.

## Gezinme
- `UiMode { user, developer }`, bellekte (`StateProvider`), varsayılan `user`. Şema değişmez (Drift sürüm 6 kalır).
- Geçiş denetimi (SegmentedButton "Kullanıcı | Geliştirici") yalnız `developerOptionsVisibleProvider` doğruyken görünür
  (debug/profile derlemelerinde her zaman; release'te mevcut `developerMode` ayarı). `developerMode` ayarı yeniden kullanılır.
- Ayarlar iki modda da uygulama çubuğundan açılır. `AppShell` yalnız gövdeyi seçer: `developer` iken `DeveloperPage`.

## Ekran (yukarıdan aşağı, kaydırılır, dikey)
1. **Durum bloğu:** mevcut `device_status_card.dart` ve `activity_cards.dart` widget'ları (UI-01 Durum), gerçek veriyle.
2. **Canlı kamera + YOLO:** `DetectionOverlay` + asistanın son raporu (`lastReport`: kutular, güven, `timings.inference`).
   fps ölçümü telefonda yeni `FpsMeter` ile (FRAME akışı ve FRAME_DONE gönderimi). Kare kaynağı seçici: Gözlük / Telefon kamerası / Mock
   (mevcut `FrameSourcePort` bağdaştırıcıları). `DetectionPolicy` eşikleri (overlay 0,40, yüksek 0,60) ile "geçer / duyurulur" işareti.
3. **ToF A / ToF B:** `DistanceReading` (taraf, durum, mm), yaş, 0,5 sn sonra "bayat", 2,0 / 2,5 m işaretleri,
   "beklenen duty" = telefonda **hesaplanan** `40 + 60 (2,0 − d) / 1,8` (%40 @ 2,0 m, %100 @ ≤ 0,2 m): "beklenen, ölçülmedi".
   ToF A = sağ / Motor A eşlemesi **doğrulanmadı** etiketi.
4. **Açılır bölümler:** Kontroller, Telemetri, Düğme olayları (son 30 + sayaçlar), Olay günlüğü (CSV dışa aktarma), Oturum kaydı (CSV).

## Veri akışı ve katmanlar (mimari bozulmaz)
`Widget -> provider -> controller -> port -> adapter`. Widget'lar WebSocket'e dokunmaz.
- Saf mantık (`application/dev/`, Flutter importu yok): `FpsMeter`, `ToFTracker` (+ `expectedDutyPercent`), `ButtonLog`, `CsvRedactor`/`SessionCsv`.
- Yeni port: `StreamControlPort` (STREAM_CONTROL) — `WsStreamControl` (gerçek), mock/telefon için işlevsiz uygulama.
- `WebSocketClientLink` yalnız **okuma getter'ları** kazanır: `reconnectAttempts`, `lastCloseCode`.
- Sağlayıcılar `app/providers/dev_providers.dart`: akışlar tek `DevScreenController`'da birleşir; durum **sınırlı sıklıkla** yayınlanır
  (kutular ≤ 10/sn, sayısal metin ≤ 4/sn). Kare görüntüsü yalnız bellekte tutulur, diske ya da veritabanına yazılmaz.

## Mevcut olanlar (yeniden kullanılır)
| İstenen | Durum | Yer |
|---|---|---|
| TOF (0x02) ayrıştırma | VAR | `device_protocol_v2.dart` → `DistanceReading` (`readings`) |
| BUTTON_EVENT (0x06) | VAR (taraf + tek/çift/üçlü; **süre alanı yok**) | `V2ButtonEvent` → `ButtonEvent` (`buttons`) |
| 3 sn basılı tutma | AYRI olay: SOS_EVENT (0x07) | `SosEvent`; basış süresi mesajda yok |
| HAPTIC (0x81) gönderme | VAR | `HapticPort` / `WsHapticDriver` (şiddet 0..255, süre) |
| STREAM_CONTROL (0x85) | KISMEN: `link.sendStreamControl` var, **port ve çağıran yok** | yeni `StreamControlPort` |
| CAPTURE_REQUEST (0x82) | VAR | `FrameSourcePort.requestCapture` |
| FRAME (0x03) / FRAME_DONE (0x83) | VAR | `V2Frame`, `link.frameDoneSent` |
| MODE_SET (0x84) | VAR | `ModePort.setMode` |
| Çip sıcaklığı / termal seviye | AYRIŞTIRMA VAR (STATUS uzantısı, **PROPOSAL**) | `DeviceStatus.chipTempC/thermalLevel`; gözlük göndermezse "veri yok" |
| Ping RTT | **YOK** (`dart:io` ping'i RTT vermez) | "veri yok" gösterilir |
| Son kapanış kodu / yeniden bağlanma sayısı | link içinde özel alan | getter eklenir |

## Eksikler ve dürüstlük kuralları
- Her değer gerçek mesajdan gelir ya da "hesaplanan" / "beklenen" diye etiketlenir; olmayan veri "veri yok".
- Düğme "uzun" türü ve basılı tutma süresi protokolde **yok**; SOS_EVENT ayrı satır olarak gösterilir, süre "veri yok".
- "Düğmeden başlatılan eylem" **kod eşlemesinden** (tek → tanı, çift → metin okuma, üçlü → mod döngüsü) gösterilir: "beklenen eylem".
- SOS yalnız kuru çalıştırma (DRY-RUN); gerçek arama yapılamaz. Hiçbir yerde "güvenli" gibi bir ifade kullanılmaz.
- CSV ve olay günlüğü: SSID, parola, IP yazılmaz (`CsvRedactor`). Ekranda yalnız ağ adı görünür.
- Paylaşma: `share_plus` paketi eklenmedi (yeni paket kuralı). "Dışa aktar" CSV'yi uygulamaya özel klasöre yazar ve panoya kopyalar.
- Mock: gözlük yokken açıkça "MOCK" işaretli kaynak mevcut senaryo motorundan benzetilmiş ToF, düğme ve kare üretir.

## Gözlüksüz test: telefon kamerasıyla YOLO (release dahil)
Release derlemesinde (`--dart-define=EYECON_ENV=device`) gözlük olmadan etkin model profilini (Hızlı / Dengeli / Doğru / EyeCon 89 / try6 / try7; iOS'ta üçü de kendi Core ML zip'ini ister, zip pakette yoksa baseline COCO modeli yüklenir, bkz. `docs/ios_build.md`)
telefon kamerasıyla denemek için:
1. Ayarlar → **Sürüm** satırına 7 kez dokun (`developerMode` açılır), sonra **Geliştirici** yüzüne geç.
2. "Canlı kamera + YOLO" kartında kaynağı **Telefon** yap. İlk kullanımda sistem kamera iznini sorar.
3. Profili aynı karttaki "Model profili" düğmeleriyle değiştir; yeni model kamera kapanmadan yüklenir.

Davranış (`DevPhoneVisionController`, `devPhoneDetectorProvider`, `devPhoneCameraProvider`):
- Asistanın modeliyle aynı yapılandırma (`visionConfigProvider`, `activePolicyProvider`, güven ölçeği), ama **ayrı bir örnek**;
  asistanın dedektörü ve durumu kullanılmaz, değiştirilmez.
- En çok 4 çıkarım/sn (`kDevPhoneMinInferenceGap` 250 ms); aynı anda tek çıkarım, araya gelen kare onaylanıp atılır (kuyruk yok).
- Kutular, sınıf, güven % ve `verdictFor` kararı karenin altında; çıkarım ms ve tespit fps bu kaynak için de gösterilir.
- Anons, titreşim, SOS ve ToF füzyonu **yok**. Asistan çalışırken kamera açılmaz ("önce asistanı durdurun"); asistan başlarsa
  kamera hemen bırakılır. Asistanın telefon kamerası açıksa ikinci oturum açılmaz.
- Kaynak değişince, geliştirici ekranından çıkınca ya da uygulama arka plana geçince kamera kapanır ve kare bırakılır.

Gözlük kaynağı: release'te kare önizlemesi ve kutular yalnız `developerMode` açık **ve** geliştirici ekranı açıkken görünür
(`framePreviewEnabledProvider`); kullanıcı yüzündeki "Son kare" kartı release'te kapalı kalır. Kareler yalnız bellekte tutulur,
diske ya da günlüğe yazılmaz; ekrandan çıkınca bırakılır.

## Gözlüksüz test: telefon kamerasıyla barkod
Ayarlar → **Geliştirici seçenekleri** → **Barkod testi (telefon kamerası)** (`DevBarcodeScanController`). Her ortamda, `device` dahil,
telefon kamerasıyla barkod okur, ürün sorgusunu çalıştırır ve sonucu seslendirir. Gözlük kamerasını **sınamaz**.
- Barkod okuyucu ve ürün sorgusu üretimdekiyle aynıdır; ürün sorgusu ayarı kapalıysa numara gönderilmez.
- Kamera ilk barkodda, 30 sn sonunda, "durdur" ile, asistan başlayınca, ekrandan çıkınca ya da arka planda kapanır.
- Asistanın durumuna ve geçmişe yazmaz; kare yalnız bellekte tutulur.

## Akış hızı ve ısı (yalnız `device` ortamı, geliştirici modu)
"Canlı kamera + YOLO" kartında **Akış hızı: 5 / 10 / 15 fps** seçici (`DevStreamRatePanel`). Varsayılan 15 fps.
- Telefon STREAM_CONTROL'ü bağlanınca bir kez ve seçim değişince bir kez gönderir (karar D10b, `device_protocol_v2.md` §7.8);
  JPEG kalitesi gözlüğün STREAM_STATE'te bildirdiği değerdir. Kritik SOS penceresinde gönderilmez, döngü yoktur.
- "İstenen: X fps / Gözlüğün kullandığı: Y fps": Y, STREAM_STATE'teki gerçek değer (ısınmada 5 fps görünür).
- "Isı seviyesi: … , çip N °C": STATUS uzantısından; telefon seviye hesaplamaz. Eşikler ve davranış: `thermal_calibration.md` §1.
- Seçim yalnız bellekte; uygulama yeniden başlayınca 15 fps'e döner.

## Veri seti kaydı (Record dataset; yalnız `device` ortamı, geliştirici ekranı)
Model eğitimi için gözlük karelerini telefona yazar. **Kareyi diske yazan tek yer burasıdır**; varsayılan kapalı, açık durumu
yeniden başlatmada hatırlanmaz. Kod: `DatasetRecorder`, `DatasetFileStorage`, `DatasetRecordPanel`.
- Yaklaşık 0,5 sn'de bir kare (5 fps akışta aralık 0,4-0,6 sn, ortalama 0,5), gelen JPEG baytları aynen. Yalnız akış kareleri; metin/barkod
  çekimleri ve Saver kareleri karışmaz.
- Yer: `Android/data/com.example.mobile_app/files/eyecon_dataset/<yyyymmdd_hhmmss>/`, her kayıt yeni klasör. Uygulama silinince silinir.
  Android yedeğinin dışındadır (`res/xml/backup_rules.xml`, `data_extraction_rules.xml`); uygulama hiçbir yere göndermez.
- Başlayınca Tam moda geçer ve 5 fps ister; bitince önceki mod ve hız geri gelir. Asistan çalışmalı (ön plan servisi ekran kilitliyken sürdürür).
- Kendiliğinden durur ve söyler: çip ≥ 68 °C, boş yer < 500 MB, yazma hatası, Tam moddan çıkış. Bağlantı koparsa bekler, dönünce sürer.
- Görüntülerde insanlar olabilir: repoya eklenmez.

## Son çekim (geliştirici modu)
OCR / barkod / nesne tanımaya **gerçekten verilen** son kare. Tek giriş noktası `captureFrame()` (`capture_frame.dart`):
analizi adlandıran çağrılar (`CaptureMode.text`, `.barcode`, `.object`) kareyi `capturedFrameObserver` kancasına verir;
kancayı yalnız `developerMode` açıkken `LastCaptureController` kurar. Gözlük CAPTURE karesi ve telefon kamerası kaynağı aynı yoldan geçer.
- Her mod için yalnız son kare (JPEG baytları, zaman, mod, çözünürlük, bayt boyutu), **yalnız bellekte**; diske ve günlüğe yazılmaz.
  Geliştirici modu kapanınca kareler silinir ve kanca kaldırılır.
- Geliştirici ekranında "Son çekim" kartı (mod, kaynak gözlük/telefon, çözünürlük, bayt, "3 sn önce"); Metin ve barkod ekranında
  küçük önizleme. Geliştirici modu kapalıyken hiçbiri görünmez.
- Erişilebilirlik: kart tek etiket ("Son çekim önizlemesi, geliştirici modu"), görüntü ve ayrıntılar `ExcludeSemantics`; canlı bölge yok.
- Elle "Tek kare çek" düğmesi analize gitmez, bu yüzden burada görünmez.
