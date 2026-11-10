# UI wireframe gap analizi (SRS 2.1, UI-01..UI-05)

Tarih: 2026-11-08, dal `dev-next` (`b0aa8e2`). Yalnız okuma: uygulama kodu değiştirilmedi.
Kaynak: SRS 2.1 wireframe'lerinin metin açıklaması (SRS PDF repoda yok; metin görev tanımından alındı).
Wireframe'ler **device mode** için çizilmiş; demo uygulaması **phone mode**'da çalışır (eylemler telefondan başlar).

Okuma kolaylığı için: "TTS" = uygulamanın kendi sesli anonsu (`AnnouncementQueue`), "TalkBack" = ekran okuyucu.
Durum: **var** / **kısmen** / **yok**. TalkBack sütunu `accessibility_test.dart` ve anlam ağacı ölçümüne
dayanır (telefonda denenmedi, bkz. `docs/accessibility_audit.md`).

## 1. Ekran ekran karşılaştırma

### UI-01 Home / Status

Uygulamada tek bir uzun ana ekran var (`lib/presentation/pages/home_page.dart`); wireframe'deki kartlar ayrı
widget'lar olarak bulunuyor.

| Wireframe öğesi | Uygulamada karşılığı | Durum | Phone mode | Device mode | TalkBack |
|---|---|---|---|---|---|
| "Glasses connected" kartı | `DeviceStatusCard` (`device_status_card.dart:12`): "Bağlı · Pil %72 · Sinyal iyi" | kısmen | Gizli (gözlük yok) | Görünür | "Gözlük durumu. Bağlı. Pil yüzde 72. Sinyal iyi" (tek düğüm, canlı bölge değil) |
| Pil %76 | Aynı kart, STATUS `batteryPercent` | var | – | Görünür; düşükse "(düşük)" | Kartla birlikte okunur |
| "Saver mode" | `DeviceModeIndicator` (`device_extras.dart:31`): "Mod: Tasarruf" (ayrı kart) | var | Gizli | Görünür, MODE_STATE'ten | "Mod: Tasarruf" (canlı bölge) |
| Wi-Fi: EyeCon-01A4 | Kartta "Wi-Fi: <SSID>" satırı ve anlam metninde "Gözlük ağı: <SSID>" (parola yok), 2026-11-09 | **var** | – | – | Tek durak |
| Onay işareti | Bağlantı ikonu Wi-Fi / Wi-Fi kapalı (`Icons.wifi`, `Icons.wifi_off`; `device_status_card.dart:107-109`), 2026-11-09 | **var** | – | – | İkon okunmaz (doğru) |
| "Recent activity" listesi | `RecentActivityCard` (`activity_cards.dart:82`), olay günlüğünün son 5 satırı | var | Görünür | Görünür | Tek düğüm: "Son etkinlikler. 14:05 Gözlük bağlandı. …" |
| "Obstacle left 1.4 m" | `describeEvent` obstacle (`activity_text.dart:40`): "Engel: solda chair". Mesafe kayıtta var (`obstacle_reporter.dart:404` `distanceMm`) ama yazılmıyor; sınıf adı İngilizce | kısmen | Engel olayları da yazılır | Aynı | "Engel: solda chair" |
| "Text read (label)" | Metin/nesne tanıma olay günlüğüne yazılmıyor (`EventType`, `persistence.dart:128`, metin/nesne türü yok) | yok | – | – | – |
| "Objects: chair, table" | Aynı neden | yok | – | – | – |
| Saatler | `clockText` "14:05" (`activity_text.dart`) | var | Var | Var | Saatler okunur |
| "All actions start from the glasses" | Yok | yok | Yanlış olurdu (Başlat, Metin Oku telefonda) | Doğru olurdu | – |
| "Last result" kartı ("Chair, left, 1.5 m", "2 min ago") | `LastResultCard` (`activity_cards.dart:13`): "Son sonuç · Nesne · 14:05" + özet; "2 dk önce" gibi göreli zaman yok | kısmen | Yalnız metin/barkod sonucu (aşağıda f) | Nesne, metin, barkod | "Son sonuç · Nesne · 14:05. …" + "Tekrar oku" düğmesi |

Wireframe'de olmayıp uygulamada olanlar: canlı kamera paneli, ana durum kartı, Başlat/Durdur, Metin Oku, Eşya Bul,
"Son analiz" kartı (`home_page.dart:407`), phone/mock modunda **geliştirici araçları** (`home_page.dart:139`; demo
kullanıcısı da görür ve TalkBack'te "Geliştirici: model ve ölçüm" durağı ekler).

### UI-02 SOS Mode

| Wireframe öğesi | Uygulamada karşılığı | Durum | Phone mode | Device mode | TalkBack |
|---|---|---|---|---|---|
| Büyük dairesel "SOS calling…" göstergesi | Yok. `SosController` durumunu dışarı vermiyor (yalnız özel alanlar `_inProgress`, `_episodeOutcome`, `sos_controller.dart:55-58`) | yok | SOS hiç tetiklenmez (aşağıda b) | Ekranda hiçbir şey değişmez | – |
| "Started from the glasses" | Yok | yok | – | – | – |
| "Calling your emergency contact (verified)" | Yalnız TTS: "Acil durum araması başlatılıyor." / "Arama başlatıldı." (`sos_controller.dart:182-193`) | kısmen (yalnız ses) | – | TTS söyler | TalkBack'te öğe yok; TTS duyulur |
| "Mobile call in progress 0:12" | Yok. Uygulama arama durumunu izlemiyor (manifestte `READ_PHONE_STATE` yok) | yok | – | Sistem arama ekranı gösterir | Sistem arama ekranı okunur |
| "Speaker on" | Yok. `TelecomManager.placeCall(uri, Bundle())` boş Bundle (`EmergencyCaller.kt:43`); hoparlör açılmıyor | yok | – | Kulaklık/ahize | – |
| "SOS ends when the call ends" | Uygulamada SOS, arama başlatılıp SOS_ACK gönderilince biter (`sos_controller.dart:136-138`); arama sonu izlenmez | yok (çelişki, bölüm 4) | – | – | – |
| İptal düğmesi yok | Uygulamada SOS iptal yolu yok (wireframe ile uyumlu) | var | – | – | – |

Wireframe'de olmayan iz: SOS sonucu olay günlüğüne yazılır ve "Son etkinlikler"de "SOS: arama başlatıldı" olarak
görünür (`activity_text.dart`, `EventType.sos`). Bu, ekrandaki tek SOS izidir ve SOS bittikten sonra çıkar.

### UI-03 Object Recognition

| Wireframe öğesi | Uygulamada karşılığı | Durum | Phone mode | Device mode | TalkBack |
|---|---|---|---|---|---|
| "Started from the glasses" etiketi | Tetikleyici kayıtta var (`RecognitionTrigger`, `persistence.dart:164`; tek basış `recognition_controller.dart:63`) ama hiçbir ekranda gösterilmiyor | yok | – | – | – |
| Kamera önizlemesinde kutular | `LiveVisionPanel` + `DetectionOverlay` (`live_vision_panel.dart`, `detection_overlay.dart:77-80`: ad, %, mesafe) | kısmen | Canlı önizleme ve kutular var | Canlı önizleme yok (yalnız debug önizleme) | "Canlı kamera görüntüsü." (kutular okunmaz; tespitleri TTS söyler) |
| "Speaking result…" | Yok. `AnnouncementQueue.started` akışı var (`announcement_queue.dart:62`), ekranda kullanılmıyor | yok | – | – | – |
| Sonuç listesi (Chair · left · 1.5 m · 92%) | "Son analiz" kartı, engel başına anons cümlesi (`home_page.dart:407`, `ObstacleAnnouncementFormatter`); "Son sonuç" kartında özet; yüzde ve ayrı satırlı liste yok | kısmen | Sürekli engel analizi | Tek basış sonucu "Son sonuç"ta | "Son analiz. …" tek düğüm |
| "REPEAT LAST RESULT" | "Tekrar oku" (`activity_cards.dart:62`, 96 dp) | var | Yalnız metin/barkod sonucu için (f) | Nesne/metin/barkod | "Son sonucu tekrar sesli oku., düğme" |

### UI-04 Text and Barcode

| Wireframe öğesi | Uygulamada karşılığı | Durum | Phone mode | Device mode | TalkBack |
|---|---|---|---|---|---|
| "Started from the glasses" | Tetikleyici kayıtta (`ui` / `buttonDouble`, `text_reading_controller.dart:72`, `mode_providers.dart:164`), gösterilmiyor | yok | "Metin Oku" düğmesi (`read_text_section.dart:24`) | Çift basış | – |
| "Printed text found" | Sonuç kartı başlığı "Okunan metin" (`read_text_section.dart:62`) | kısmen | Var | Var | Canlı bölge: başlık + metin |
| Metin kutusu | `SelectableText` sonuç kartında | var | Var | Var | Metnin tamamı okunur (TTS ile çift okuma olabilir, a11y D4) |
| "Reading aloud 0:04/0:09" | Yok; veri kaynağı yok (aşağıda e) | yok | – | – | – |
| "No barcode in view" | Barkod yedeği var (`text_reading_controller.dart:162-173`); ikisi de yoksa yalnız "Metin bulunamadı." (`:132`) | kısmen | Var | Var | Canlı bölge |

### UI-05 Settings

| Wireframe öğesi | Uygulamada karşılığı | Durum | Altyapı | TalkBack |
|---|---|---|---|---|
| Speech rate | `_SliderTile` "Konuşma hızı" (`settings_page.dart:112`) | var | `UserSettings.ttsRate` | Kaydırıcı, değer "%65"; ses tuşuyla değişir ve kaydedilir |
| Volume | "Ses düzeyi" (`:125`) | var | `ttsVolume` | Aynı |
| Vibration | "Titreşim şiddeti" (`:138`) | var | `hapticIntensity` | Aynı |
| Audio output | Yok | yok | Yok: TTS varsayılan ses akışını kullanır; yönlendirme ayarı ve `UserSettings` alanı yok | – |
| High contrast (anahtar) | Yok | yok | Yok: yalnız açık/koyu tema (`app.dart:16-17`); `UserSettings` alanı yok. Flutter `MediaQuery.highContrast` sistem ayarını okuyabilir | – |
| Operating mode | `ModeSelector` (`settings_page.dart:109`) | var | `ModePort` (device: MODE_SET) | 3 ayrı düğme, seçili işaretli (a11y O1/O2 düzeltildi) |
| Glasses Wi-Fi | SSID + parola + "Bağlantıyı dene" + kaydet (`:216-290`) | var | `PairedDeviceStore` (SSID SQLite, parola Keystore) | Etiketli alanlar |
| Emergency contact (verified) | Ad, numara, "Kaydet ve doğrula", durum metni, "Kişiyi sil" (`:158-212`) | var | Aşağıda (c) | Durum metni canlı bölge |
| Not: "Set once, by the user with a screen reader or by a helper" | Kurulum akışı (onboarding) + Ayarlar; ayrı "yardımcı" modu yok | kısmen | – | – |

## 2. Özel sorular

**a) "Started from the glasses" kaynağı.** `RecognitionRecord.trigger` (`persistence.dart:164`:
`buttonSingle, buttonDouble, saver, full, ui`). Gözlük tek basış → `recognise()` varsayılanı `buttonSingle`
(`recognition_controller.dart:63`, `mode_providers.dart:161`); çift basış → `buttonDouble` (`mode_providers.dart:164`);
telefondaki "Metin Oku" → `ui` (`text_reading_controller.dart:73`). Kayıtta ve SQLite'ta tutuluyor, **hiçbir ekranda
gösterilmiyor**. Öneri: `ui` → "Telefondan başlatıldı", `buttonSingle/buttonDouble` → "Gözlükten başlatıldı",
`saver/full` → "Otomatik (Tasarruf/Tam mod)". Phone mode'da sabit "All actions start from the glasses" notu
**gösterilmemeli** (yanlış olur).

**b) SOS iptal ve görünürlük.** Kodda iptal/durdurma yolu **yok**: `SosController` olay gelir gelmez arar
(`sos_controller.dart:182-184`), geri sayım yok, dışarıya durum ya da iptal metodu vermez. Yanlış SOS'u durdurmanın
tek yolu, Android'in **sistem arama ekranında aramayı kapatmak**tır (uygulama aramayı `TelecomManager` ile başlatır,
`EmergencyCaller.kt:43`; sonrası sistemin). SOS durumu **ekranda görünmüyor** (bulgu doğrulandı); yalnız TTS ve
sonradan "Son etkinlikler"de bir satır. Phone mode'da SOS **hiç tetiklenemez**: SOS olay kaynağı boş akış
(`no_device_events.dart:13`); mock'ta senaryo motoru üretir (`scenario_engine.dart:186`).

**c) "Emergency contact (verified)".** Var ama "doğrulama" = **kullanıcı onayı + numara biçimi**: "Kaydet ve doğrula"
onay penceresi açar (`settings_page.dart:336-361`), numara normalleştirilir, geçersizse reddedilir; kaydedilince
`emergencyVerifiedAt = DateTime.now()` (`user_settings_controller.dart:81-99`). `hasVerifiedContact` = numara var ve
zaman damgası var (`persistence.dart:56`). Deneme araması, SMS ya da kişinin onayı **yok**. Doğrulanmış kişi yoksa SOS
aramaz ve "onaylanmış acil durum kişisi yok" der (`sos_controller.dart:172-179`).

**d) Navigasyon.** Sekme yok: tek uzun ana ekran (`HomePage`), AppBar'daki ikonla açılan `SettingsPage`
(`home_page.dart:157-161`) ve ilk açılışta kurulum (`app.dart:39-45`). Anlam ağacı ölçümü (360 dp, boşta; tooltip'li
ikon düğmeleri hariç, onlarla +1): ana ekran device **13**, phone **12** durak (phone'da geliştirici araçları dahil);
Ayarlar **29** durak (kaydırıcı başına ad ve değer ayrı görünüyor, telefonda doğrulanmalı). Çalışırken ve sonuç
oluştukça "Yeniden dene", "Son sonuç", "Tekrar oku", uyarı bantları eklenir.

**e) Okuma ilerlemesi (0:04/0:09).** Veri kaynağı **yok**: `TtsPort` yalnız `speak/stop` sunar
(`tts_port.dart:14-26`), motor yalnız tamamlanmayı dinler (`flutter_tts_engine.dart:68`). `flutter_tts 4.2.5`'te
karakter aralığı veren `setProgressHandler` var (`flutter_tts.dart:592`, kullanılmıyor); toplam süre TTS'ten
gelmez, ancak metin uzunluğundan tahmin edilebilir. İlerleme **canlı bölge ya da `announce` ile sürekli
duyurulmamalı**: TalkBack konuşması uygulamanın TTS'iyle aynı anda çalar ve okunan metni bastırır/keser. Öneri:
ilerleme yalnız görsel olsun (`ExcludeSemantics`), TalkBack'e yalnız başlangıç ve bitiş ("Okuma bitti") verilsin;
"0:04/0:09" yerine "%45" gibi karakter tabanlı oran daha dürüst olur.

**f) "Repeat last result".** Var: "Tekrar oku" (`activity_cards.dart:61-73`) son kaydın `summary`'sini yüksek
öncelikle yeniden okutur. Son sonuç `RecentActivityController.lastResult` (`recent_activity_controller.dart:13`),
kaynağı `RecognitionFeed` → `RecognitionRepository` (üretimde SQLite, `bootstrap.dart:61`; açılışta son kayıt
yüklenir). Phone mode'da yalnız **metin/barkod** sonuçları kayda girer (nesne tanıma kaydı yalnız gözlük tek basışıyla,
`recognise()` başka yerden çağrılmıyor); sürekli engel analizi "Son analiz" kartındadır ve tekrar okunamaz. Device
mode'da nesne, metin, barkod.

**g) Ayarlar (8 öğe).** Var: Speech rate, Volume, Vibration, Operating mode, Glasses Wi-Fi, Emergency contact
(6/8). Yok: **Audio output** (altyapı yok) ve **High contrast** (ayar ve alan yok; tema yalnız açık/koyu, sistem
yüksek karşıtlığı `MediaQuery.highContrast` ile okunabilir).

## 3. Sonuçlar

### (i) Farklar özeti

| Ekran | var | kısmen | yok | En önemli eksik |
|---|---|---|---|---|
| UI-01 Home | 4 | 4 | 4 | SSID, tanıma olayları listede yok, "gözlükten başladı" notu |
| UI-02 SOS | 1 | 1 | 5 | Ekranda SOS durumu yok; arama süresi/hoparlör yok |
| UI-03 Object | 2 | 2 | 1 | Kaynak etiketi ("konuşuyor" göstergesi kapandı) |
| UI-04 Text | 2 | 2 | 1 | Kaynak etiketi (ilerleme kapandı) |
| UI-05 Settings | 6 | 1 (not) | 2 | Audio output, High contrast |

Genel: veri çoğunlukla **var ama gösterilmiyor** (tetikleyici, mesafe, SSID, TTS başladı olayı). En büyük gerçek
eksik SOS'un ekranda hiç görünmemesi ve arama durumunun izlenmemesi.

### (ii) Uygulama sırası önerisi

1. **SOS durum kartı (L)**: `SosController`'a durum akışı (alındı → aranıyor → başlatıldı / başarısız / doğrulanmış kişi
   yok, başlangıç zamanı, kaynak). Ana ekranda en üstte büyük kart, canlı bölge. Arama süresi ancak arama durumu
   izlenirse (izin, bölüm 4 soru 2).
2. **Yanlış SOS'u durdurma yolu (S belge / M kod)**: wireframe iptal düğmesi istemiyor; en azından kartta "Aramayı
   telefonun arama ekranından kapatabilirsiniz" ipucu. Uygulama içinden kapatma (`TelecomManager.endCall`, ek izin)
   ya da geri sayım SRS kararı (soru 4).
3. **SOS aramasını hoparlörde başlat (S)**: `EmergencyCaller.kt:43` Bundle'ına
   `TelecomManager.EXTRA_START_CALL_WITH_SPEAKERPHONE`. Telefonda doğrulanmalı.
4. **Kaynak etiketi (S)**: `RecognitionTrigger`'ı "Son sonuç" kartında ve TalkBack etiketinde göster (a).
5. **Son etkinlikler (S)**: metin/nesne tanıma olaylarını ekle; engelde mesafeyi ve Türkçe sınıf adını yaz.
6. **Durum kartı (S)**: SSID ve "Bağlı" onayı; Bluetooth ikonu yerine Wi-Fi (görsel karar).
7. **Son sonuç göreli zaman (S)**: "2 dk önce".
8. **Nesne sonuç listesi (M)**: yön, mesafe (ve istenirse %) ile satır satır liste; "Konuşuyor…" göstergesi
   (`AnnouncementQueue.started`).
9. **Metin okuma ilerlemesi (M)**: yalnız görsel, karakter tabanlı (e).
10. **High contrast (M)**, **Audio output (L)**: önce ne istendiği netleşmeli (soru 7).
11. **Geliştirici araçlarını release'de gizle (S)**: phone mode demo kullanıcısına görünüyor.

### (iii) Zeynep ve ekibe sorulacaklar (SRS metni değiştirilmedi)

1. Wireframe'ler device mode'a göre. Demo phone mode'da eylemler telefondan başlıyor. UI-01'deki "All actions start
   from the glasses" ve "Started from the glasses" etiketleri phone mode'da ne demeli? (Önerimiz: kaynağa göre
   "Telefondan / Gözlükten / Otomatik".)
2. UI-02 "SOS ends when the call ends": protokolde ve uygulamada SOS, arama **başlatılınca** (SOS_ACK) biter; aramanın
   bitişi izlenmiyor. Arama süresi (0:12) ve "call in progress" için arama durumunu izlemek
   `READ_PHONE_STATE` izni ister. İsteniyor mu?
3. UI-02 "Speaker on": SOS araması varsayılan olarak hoparlörde mi başlamalı? (Mahremiyet / gürültülü ortam.)
4. UI-02'de iptal yok. Yanlış (kazara) SOS nasıl durdurulmalı: yalnız sistem arama ekranından kapatma mı, kısa bir
   geri sayım mı, gözlükte bir hareket mi? SRS UC-02'de bu akış var mı?
5. UI-03 sonuçlarda güven yüzdesi (92%) kullanıcıya gösterilecek/okunacak mı? Uygulama politikası yüzde yerine
   "muhtemelen X" der (`detection_policy.json` mediumStyle).
6. UI-03 "1.5 m" phone mode'da kaba bir tahmindir (ToF yok). Phone mode'da mesafe gösterilsin mi?
7. UI-05 "Audio output" seçenekleri neler (hoparlör, kulaklık, Bluetooth, kemik iletimli)? "High contrast" uygulamaya
   özel tema mı, sistem ayarını izlemek mi?
8. Wireframe metinleri İngilizce, uygulama Türkçe. Son ürün dili Türkçe mi, iki dil mi?
9. UI-01 "Glasses connected" kartı phone mode'da (gözlük yok) gizli mi kalsın, "Telefon modu" mu yazsın?
10. UI-01 "Recent activity" hangi olayları göstermeli? Engel olayları listeyi doldurabilir (şu an tümü, 4 sn aralıkla).
11. UI-04 "0:04/0:09" süre mi olmalı? TTS toplam süre vermez; oran ("%45") kabul edilir mi?

### (iv) İş büyüklüğü ve doğrulama

| Ekran | Büyüklük | Doğrulama |
|---|---|---|
| UI-01 Home | M | Widget testleri: kaynak etiketi, SSID, göreli zaman, olay metinleri (mesafe, Türkçe ad); `accessibility_test` (2.0x, hedefler) |
| UI-02 SOS | L | `SosController` birim testleri (durum akışı, kopma, yinelenen SOS); ana ekran widget testi (kart, canlı bölge, TalkBack etiketi); SOS deneme modunda telefonda manuel (`docs/hardware_day_checklist.md` §8); hoparlör ve arama durumu yalnız telefonda |
| UI-03 Object | M | Widget testleri (liste, "konuşuyor" göstergesi, tekrar oku); `obstacle_announcement_formatter` testleri |
| UI-04 Text | M | `TtsPort` ilerleme sahtesiyle birim testi; canlı bölgenin ilerlemeyi duyurmadığını anlam ağacı testiyle; telefonda TalkBack + TTS dinleme |
| UI-05 Settings | M (Audio output ile L) | `user_settings_controller` testleri (yeni alanlar, kalıcılık); Ayarlar widget testleri; yüksek karşıtlık için gözle kontrol |

## Güncelleme: kapanan ve kalan farklar (dev-next)

- UI-01: Wi-Fi adı, kaynak etiketi ("Gözlükten/Telefondan başlatıldı"), engel satırında mesafe, başlıklar eklendi.
  Mod ayrı kartta kaldı. Durak sayısı device 13 → 11, phone 12 → 11.
- UI-02: SOS kartı süresi 60 sn; sayaç 1:00'da durur.
- UI-03: Güven yüzdesi yalnız ekranda. **"Konuşuyor…" göstergesi eklendi** (metin + ikon, yalnız görsel, `TtsPort.events`). Kalan: kaynak etiketi.
- UI-04: "Barkod görünmüyor." metni eklendi. **Okuma ilerleme çubuğu eklendi** (karakter oranı, yalnız görsel, süre yok). Kalan: kaynak etiketi.
  Çubuk yalnız metin/barkod okuması (`ocr:` anons anahtarı) konuşulurken görünür; başka anonslarda görünmez ve ilerlemez.
- Geliştirici ekranı: burst başına kare dağılımı eklendi (FRAME bayrakları `CameraFrame`'e salt-okunur taşındı).
- UI-05: Kaydırıcılar "yüzde" okur; "Onaylandı"; yüksek karşıtlık anahtarı. Durak 29 → 25 (hedef 14 tutmadı).
- UI-01 (2026-11-09): durum kartı, ana ekran bağlantı hatası bandı ve Ayarlar'daki "Gözlüğü kaydet" düğmesi Bluetooth yerine Wi-Fi ikonu kullanır; ikon satırı "var".


## 5. Güncelleme 2026-11-09 (Prompt 51): 5 ekranlı yapı

`NavigationCoordinator` (`lib/app/navigation/`) mevcut durumu dinleyip hangi ekranın görüneceğini üretir; `NavigationHost`
bunu Navigator'a çevirir. Öncelik: SOS > metin/barkod > nesne > ana ekran. SOS ekranı geri tuşuyla kapanmaz.
Gözlük "mod"u diye ayrı bir sinyal olmadığından tetikleyiciler: nesne tanıma çalışırken (`RecognitionController.busyChanges`,
yeni, yalnız gözlem), metin/barkod okunurken (`TextReadingState.isBusy`), SOS durumu (`sosStatusProvider`).

| Ekran | Durum | Veri kaynağı | Eksik / veri yok |
|---|---|---|---|
| UI-01 Ana ekran | kısmen | `DeviceStatusCard`, `RecentActivityCard`, `LastResultCard` (+ "2 dk önce") | "Pil %76 · Tasarruf" tek satır değil, iki kart; EventLog'da metin/nesne türü yok. Device ortamında Nesne/Metin/Eşya düğmeleri gizli, "Tüm işlemler gözlükten başlar" yazılı; **Başlat/Durdur kaldı** (oturumu açar; gizlemek gözlük akışını bozardı) |
| UI-02 SOS | kısmen | `sosStatusProvider` | "Telefon görüşmesi sürüyor 0:12" ve "Hoparlör açık" **yok** (arama durumu/hoparlör erişimi yok; yaklaşık sayaç var). "SOS, görüşme bitince sona erer" yerine doğru metin: "Bu ekran bir dakika sonra kapanır…" (uygulama arama sonunu göremez). İptal düğmesi yok (firmware #31). Animasyon yok |
| UI-03 Nesne tanıma | kısmen | son tanıma kaydı, `isSpeakingProvider`, `LiveVisionPanel`/`DeviceFramePreview` | Sonuç satırında **yön yok** (kayıtta yok; solda/sağda mesafe ToF'tan gösterilir). Gözlük ortamında kare görüntüsü yalnız önizleme açıksa |
| UI-04 Metin ve barkod | kısmen | `TextReadingState`, `readingProgressProvider` | "0:04 / 0:09" **yok** (süre verisi yok); yalnız "Sesli okunuyor · %N" (görsel). Barkod numarası ekranda görünür, log'a yazılmaz |
| UI-05 Ayarlar | kısmen | `SettingsPage` | Sıra wireframe'e getirildi, altbilgi eklendi. "Ses çıkışı" **yok** (veri/ayar alanı yok) |

Telefonda doğrulanmadı: ekran geçişleri, TalkBack'te çift okuma, SOS ekranının geri tuşu davranışı.

## 5 ekranlı yapı (Prompt 55, 2026-11-10)

Home yalnız UI-01'dir (durum kartı + Başlat/Durdur, uyarılar, Son etkinlikler, Son sonuç; device'ta "Tüm işlemler
gözlükten başlar"). Diğer ekranlar ayrıdır:

| Ortam | Yapı |
|---|---|
| device | Alt çubuk yok. Ayarlar app bar simgesiyle. UI-02/03/04 gözlük işlemiyle kendiliğinden açılır (push). |
| phone / mock | Alt çubuk, 5 sekme: Ana ekran, Nesne tanıma, Metin ve barkod, SOS, Ayarlar (`AppShell`, durum korunur). |

* Nesne / metin olayı phone/mock'ta ilgili sekmeyi seçer (push yok), işlem bitince sekmede kalır. SOS her ortamda
  tam ekran UI-02'dir ve sekmelerin üstüne açılır (geri engeli geçerli).
* SOS sekmesi her zaman önizlemedir ("ÖNİZLEME · gerçek arama yapılmaz"); gerçek arama, SOS_ACK, wake lock ve olay
  günlüğü yan etkisi yoktur.
* Ayarlar sekmesi uzun, kaydırılan bir liste olduğundan 14 durak sınırı ona uygulanmaz; diğer sekmeler ≤ 14 (çubuk dahil).
