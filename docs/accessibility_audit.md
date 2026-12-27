# Erişilebilirlik denetimi (2026-11-08, `dev-next`)

Kapsam: ana ekran (phone / mock / device), Ayarlar, Kurulum (5 adım), gözlük ekleri (mod göstergesi,
gözlük durum kartı, "Yeniden dene"), "Bağlantıyı dene", SOS akışı, hata/uyarı kartları. Hata ayıklama
önizlemesi ve geliştirici araçları (yalnız phone/mock) kapsam dışı.

Yöntem: kod okuma + widget testleri (`mobile_app/test/presentation/accessibility_test.dart`):
360 dp genişlikte **2.0x metin ölçeği** (taşma yok), Flutter'ın **Android dokunma hedefi (48 dp)** ve
**etiketli dokunma hedefi** yönergeleri, kritik düğmeler için **56 dp**, anlam ağacı (etiket, seçili
durumu, canlı bölge). Telefonda TalkBack ile **denenmedi**; kulakla/gözle bakılacaklar bölüm 4'te.

Önemli tasarım notu: uygulama durum değişikliklerini (bağlandı, koptu, mod, pil, SOS) **kendi sesli
anonslarıyla** (TTS) söyler; bu, ekran kapalıyken de çalışır. TalkBack canlı bölgeleri bunun üstüne
ek bir kanaldır. İkisinin aynı anda konuşması telefonda ölçülmeli (K2).

## 1. Ekran tablosu

✓ = uygun, ✗ = sorun (bölüm 2), ~ = telefonda bakılmalı (bölüm 4).

| Ekran | (a) Anlam etiketi | (b) Hedef ≥48 / kritik ≥56 | (c) Okuma sırası | (d) Durum duyurusu | (e) Yalnız renk | (f) 2.0x ölçek | (g) Tutarlı Türkçe | (h) Yalnız görsel bilgi |
|---|---|---|---|---|---|---|---|---|
| Ana ekran | ✓ | ✓ / ✓ (Başlat, Durdur 96 dp; Yeniden dene 56 dp) | ~ (O7) | ✓ durum kartı canlı bölge + TTS; ~ (K2) | ✓ | ✓ | ✓ (D1 düzeltildi) | ✗→✓ kamera paneli (O5) |
| Gözlük ekleri | ✓ | ✓ | ✓ | ✗→✓ durum kartı gürültüsü (K3); mod göstergesi canlı bölge ✓ | ✗→✓ düşük pil (O4) | ✓ | ✗→✓ mod adları (O3) | ~ ikonlar (D2) |
| Ayarlar | ✗→✓ mod seçici (O1, O2) | ✓ / ✓ (Kaydet ve doğrula, Gözlüğü kaydet 96 dp; Bağlantıyı dene 64 dp) | ✓ | ✓ (kişi durumu canlı bölge) | ✓ | ✓ | ✓ | ✓ |
| Kurulum (5 adım) | ✓ | ✓ / ✓ (96 dp) | ✓ | ✓ (açıklama ve sonuç canlı bölge + TTS) | ✓ | ✓ | ✓ | ✓ |
| Bağlantıyı dene | ✓ | ✓ / ✓ | ✓ | ✓ (sonuç ayrı canlı bölge) | ✓ (hata metni de yazar) | ✓ | ✓ | ✓ |
| SOS akışı | – (ekranda öğe yok) | – | – | ✗ yalnız TTS + gözlük titreşimi (K1) | – | – | ✓ | – |
| Metin Oku / Eşya Bul | ✓ | ✓ / ✓ (Metin Oku 96 dp) | ✓ | ✓ canlı bölge; ~ (D3, D4) | ✓ | ✓ | ✓ | ✓ |

Ayrıca doğrulandı (sorun yok): Ayarlar'daki kaydırıcılar TalkBack'in artır/azalt hareketiyle de kaydedilir
(Flutter 3.41 `Slider` bu eylemlerde `onChangeEnd` çağırır).

## 2. Bulgular (önem sırasıyla)

Kritik = SOS ve bağlantı durumu. "Test" = widget testiyle doğrulanabilir mi.

| # | Önem | Yer | Sorun | Öneri / yapılan | Test | Durum |
|---|---|---|---|---|---|---|
| K1 | Kritik | SOS akışı (ekranda öğe yok) | SOS'un durumu (gönderildi, aranıyor, sonuç) ekranda ve anlam ağacında yok; yalnız TTS ve gözlük titreşimi. TTS çalışmıyorsa (ses paketi yok) telefonda geri bildirim yok. | Ana ekrana SOS durum kartı (canlı bölge). Yeni ekran öğesi = tasarım kararı. | evet | **Bırakıldı** (tasarım) |
| K2 | Kritik | `home_page.dart` `_StatusCard` + `assistant_controller.dart` anonsları | TalkBack açıkken "Gözlük bağlantısı koptu." (TTS) ile durum kartının canlı bölgesi aynı anda konuşabilir. | Telefonda dinlenmeli; gerekirse TalkBack açıkken TTS durum anonsu ya da canlı bölge kısılır. | hayır | **Telefonda bakılacak** |
| K3 | Kritik | `device_status_card.dart` | Gözlük durum kartı canlı bölgeydi; pil yüzdesi ve sinyal her STATUS'ta (5 sn) değişebildiği için TalkBack sürekli konuşur ve önemli duyuruları bölebilir. | Canlı bölge kaldırıldı; bağlantı değişimini ana durum kartı ve TTS bildirir. | evet | **Düzeltildi** |
| O1 | Orta (öncelik 1) | `mode_selector.dart:41-66` (eski) | Mod seçici `ExcludeSemantics` içindeydi: TalkBack yalnız bir etiket okuyordu, **mod değiştirilemiyordu** (telefon modunda tek yol bu ekran). | Her mod ayrı, dokunulabilir düğme. | evet | **Düzeltildi** |
| O2 | Orta | `mode_selector.dart` | `SegmentedButton` seçili bölümü yalnız görsel gösterir; ekran okuyucu hangi modun seçili olduğunu söylemiyordu. | Bölüm etiketine `Semantics(selected, hint: açıklama)`. | evet | **Düzeltildi** |
| O3 | Orta | `device_extras.dart:11-15` (eski) | Mod göstergesi "Home/Saver/Full" diyordu; seçici ve sesli anonslar "Ev/Tasarruf/Tam". | Seçicinin adları kullanıldı: "Mod: Tam → Tasarruf (düşük pil)". | evet | **Düzeltildi** |
| O4 | Orta | `device_status_card.dart` | Düşük pil yalnız kırmızı kartla belli oluyordu. | Metne "(düşük)" eklendi ("Pil %14 (düşük)"); renk aynı. | evet | **Düzeltildi** |
| O5 | Orta | `live_vision_panel.dart` | Gözlük/mock modunda ve kamera kapalıyken ekran okuyucu "Canlı kamera görüntüsü." diyordu; ekranda "Canlı görüntü yalnızca telefon modunda…" yazıyordu. | Yer tutucu metni okunur; etiket yalnız önizleme varken. | evet | **Düzeltildi** |
| O6 | Orta | `settings_page.dart` "Kişiyi sil", "Gözlüğü sil" | Onay sorulmadan siliniyor. Acil kişi yanlışlıkla silinirse SOS arama yapamaz (TalkBack'te yanlış çift dokunuş kolay). | Kaydetmedeki gibi onay penceresi. Davranış değişikliği = karar. | evet | **Bırakıldı** (karar) |
| O7 | Orta | `home_page.dart` dikey yerleşim | Ekran okuyucu ilk olarak kamera panelini okuyor, durum kartı ikinci. | Durum kartını önce okutmak (anlam sıralaması ya da yerleşim). Yerleşim değişikliği = tasarım. | evet | **Bırakıldı** (tasarım) |
| D1 | Düşük | `live_vision_panel.dart` | "Görüntü için Asistanı Başlatın." büyük harf tutarsız. | "asistanı başlatın". | evet | **Düzeltildi** |
| D2 | Düşük | `device_status_card.dart`, `home_page.dart` | Bağlantı ikonları Bluetooth; bağlantı Wi-Fi. | İkon değişikliği = görsel. | hayır | **Telefonda bakılacak** |
| D3 | Düşük | `search_selector.dart` | Açılır listenin üstündeki etiket ile listenin kendi metni art arda iki kez okunabilir. | Telefonda dinlenmeli. | kısmen | **Telefonda bakılacak** |
| D4 | Düşük | `read_text_section.dart` | Okunan metin hem TTS ile hem canlı bölge olarak okunabilir (uzun metinde çift okuma). | Telefonda dinlenmeli. | hayır | **Telefonda bakılacak** |
| D5 | Düşük | `settings_page.dart` kaydırıcılar | Değer "%80" olarak verilir; TalkBack'in Türkçe sesi "yüzde seksen" diyor mu? | Telefonda dinlenmeli. | hayır | **Telefonda bakılacak** |
| D6 | Düşük | `developer_tools.dart` | Geliştirici araçlarında "Home/Full" İngilizce (yalnız phone/mock, geliştirici). | Gerekirse sonra. | evet | **Bırakıldı** (geliştirici) |
| D7 | Düşük | `device_extras.dart` önizleme | Hata ayıklama önizlemesi yalnız görsel. | Kapsam dışı (yalnız debug). | – | Kapsam dışı |

Toplam: **3 kritik** (1 düzeltildi), **7 orta** (5 düzeltildi), **7 düşük** (1 düzeltildi, 1 kapsam dışı).

## 3. Düzeltilenler ve testleri

Hepsi `mobile_app/test/presentation/accessibility_test.dart` (ve güncellenen `device_extras_test.dart`):

- Tüm ekranlarda 2.0x ölçekte taşma yok; Android dokunma hedefi ve etiket yönergeleri (phone/mock/device ana
  ekran, Ayarlar, Kurulum'un 5 adımı, bağlantı hatası kartı).
- Kritik düğmeler ≥56 dp: Başlat, Durdur, Yeniden dene, Kaydet ve doğrula, Gözlüğü kaydet, Bağlantıyı dene.
- Mod seçici: her mod ayrı düğme, seçili olan işaretli, açıklama ipucu; ekran okuyucu dokunuşu modu seçer (O1, O2).
- Gözlük durum kartı canlı bölge değil, ana durum kartı canlı bölge (K3); düşük pil metinde (O4).
- Kamera paneli yer tutucu metnini okur (O5); mod göstergesi Türkçe (O3).

Not: Flutter'ın dokunma hedefi yönergeleri yalnız anlam ağacında görünen öğeleri denetler. O1'deki gizli
mod seçici bu yüzden yönergeden "geçiyordu"; ayrı test eklendi.

## 4. Telefonda gözle / kulakla bakılacaklar (Berkay, hafta sonu)

1. **K2**: TalkBack açık, gözlük modu: bağlantı kopunca TTS ile TalkBack aynı anda konuşuyor mu, anlaşılıyor mu?
2. **K1**: SOS deneme modunda (`EYECON_SOS_DRY_RUN=true`) TalkBack açıkken ekranda SOS'a dair bir şey olmaması
   sorun mu? Kart gerekli mi?
3. **O7**: Ana ekranda okuma sırası (kamera paneli önce) rahatsız ediyor mu?
4. **O6**: "Kişiyi sil" TalkBack'le yanlışlıkla tetiklenebiliyor mu?
5. **D2**: Bağlantı ikonları (Bluetooth) yanıltıcı mı?
6. **D3, D4, D5**: Eşya Bul etiketi, okunan metin, kaydırıcı yüzdesi nasıl okunuyor?
7. Renk karşıtlığı (koyu tema, hata kartları, uyarı bandı) gün ışığında okunuyor mu? (Testte otomatik karşıtlık
   denetimi çalıştırılmadı.)
8. Telefonun yazı boyutu en büyükteyken (Ayarlar > Ekran > Yazı tipi boyutu) gerçek cihazda kırpılma var mı
   (testte 360 dp, 2.0x denendi).

## 5. TalkBack ile kısa manuel test

1. Telefon: Ayarlar > Erişilebilirlik > TalkBack açık. Uygulamayı aç (debug, `EYECON_ENV=device`,
   `EYECON_SOS_DRY_RUN=true`).
2. Ana ekranda sağa kaydırarak tüm öğeleri gez: her öğe anlamlı okunmalı; "düğme" dediği her şeye çift
   dokunulabilmeli.
3. Başlat'a çift dokun: "Asistan hazır." ve durum kartı okunmalı.
4. Gözlüğü kapat: "Gözlük bağlantısı koptu." ve "Bağlantı hatası" (K2 için dinle). "Yeniden dene"yi bul ve çalıştır.
5. Ayarlar > Çalışma modu: "Ev / Tasarruf / Tam" ayrı düğmeler, seçili olan "seçili" denmeli; birini seçince
   gözlük modu değişmeli.
6. Ayarlar > kaydırıcılar: ses tuşlarıyla değiştir, sayfadan çıkıp gir: değer kalmalı.
7. Kurulumu yeniden çalıştır: her adım okunmalı, "Atla" ile ilerlenmeli.
8. Bulduğun her sorunu bu belgenin 2. bölümüne yeni satır olarak ekle.

## 6. Güncelleme: sunum katmanı düzenlemeleri (dev-next)

**Kapanan:** O6 (silme onayı: acil kişi ve gözlük, odak "Vazgeç"), D5 (kaydırıcı "yüzde 65" diye okunur;
telefonda dinlenmeli), yüksek karşıtlık (Ayarlar > Görünüm, varsayılan kapalı, sistem bayrağını izler, kullanıcı
seçimi ezer; WCAG AA renk çiftleri testli), güven yüzdesi yalnız ekranda, okunan metin kartı ekran okuyucuya
yalnız kısa başlığı duyurur, acil kişi "Onaylandı"; "Kaydet ve doğrula" düğmesi "Kaydet ve onayla" oldu (SOS'un sesli
"doğrulanmış kişi yok" anonsu davranış olduğu için değişmedi).

**TalkBack durak sayısı (360 dp, boşta):** Home device 13 → 11, Home phone 12 → 11, Ayarlar 29 → 20 (başlık/durum
metinleri kendi denetimleriyle birleştirildi, mod açıklaması ipucuyla tekrarlandığı için çıkarıldı; görünüm
değişmedi). Home hedefi (10) tutmadı: canlı panel yer tutucusu O5 gereği okunur kalıyor; 11 kabul edildi.

**Kapanan (dev-next):** "Konuşuyor…" göstergesi ve okuma ilerleme çubuğu. `TtsPort.events` (başladı/ilerleme/bitti) ile beslenir;
ikisi de yalnız görseldir (`ExcludeSemantics`, canlı bölge yok), durak sayısı artmadı, ekran okuyucu yalnız mevcut başlangıç/bitiş
anonslarını duyar. İlerleme karakter oranıdır, süre yok. **Telefonda TalkBack + TTS ile doğrulanmadı.**
**Kapsam dışı:** "Kurulumu yeniden çalıştır" onayı.

**Telefonda gözle bakılacaklar:** (1) yüksek karşıtlık açıkken tüm ekranlar ve SOS kartı okunuyor mu; (2) "yüzde
65" okunuşu; (3) silme penceresinde TalkBack odağı "Vazgeç"te mi; (4) okunan metin sonrası TalkBack yalnız
"Okunan metin" diyor mu, TTS ile çakışma var mı; (5) gözlük kartında Wi-Fi adı satırı sığıyor mu.

## 7. Güncelleme: ürün bilgisi arayüzü (dev-next)

- **Ayarlar > Ürün bilgisi ve alerjenler:** başlık (header), "Ürün bilgisi sorgusu" anahtarı ve açıklaması tek durak, "Alerjenlerim" satırı ve Open Food Facts atfı.
  Durak üst sınırı 20 → 24 (ölçülen 22): bölüm +2 durak ekledi; gerekçe: anahtar+açıklama gruplandı, atıf ayrı okunur.
- **Bilgilendirme penceresi:** ilk odak "Vazgeç"; "Aç" yalnız onayla açar. **Telefonda TalkBack ile doğrulanmadı.**
- **Alerjen onay kutuları:** Türkçe adlı `CheckboxListTile` (>= 48 dp); "süt, seçili" okunuşu **doğrulanmadı**.
- **Ürün kartı:** tek durak; görünen satırlar semantics dışı; uyarı satırı her zaman var. 2.0x ölçekte taşma testi var; telefonda **doğrulanmadı**.
- **Doğrulanacaklar:** bilgilendirme penceresi odağı, onay kutusu okunuşu, kart okunuşu ve TTS ile çakışma (hardware_day_checklist 21-24).

## 8. Güncelleme: UI sağlamlaştırma (dev-next)

### Eklenen testler
| Dosya | Kapsam |
|---|---|
| `test/presentation/device_status_card_wifi_test.dart` | Durum kartı Wi-Fi / Wi-Fi kapalı ikonu (Bluetooth yok), SSID satırı, kart tek durak, parola yok |
| `test/presentation/ui_robustness_test.dart` | Yerleşim matrisi (aşağıda): taşma yok, anahtar eylemlere kaydırarak ulaşılıyor, metin üç nokta ile kesilmiyor |
| `test/presentation/ui_guidelines_test.dart` | `androidTapTargetGuideline` (48 dp), `labeledTapTargetGuideline`, `textContrastGuideline` (dört ekran x üç tema); diyalog sonrası odak; hareket azaltma; yatay yön |

### Taranan kombinasyonlar
- Yazı ölçeği 1.0 / 1.5 / 2.0 / 3.0; ekran 320x568 ve 411x891; tema açık / koyu / yüksek karşıtlık.
- Tam matris: Home (device), Ayarlar, Alerjen sayfası, Geliştirici ekranı. SOS durum kartı (en uzun metin: "Başarısız: onaylanmış acil kişi yok") tüm ölçek ve boyutlarda; Home (phone, mock) 320x568 x3.0 üç temada; barkod ürün kartı ve "Dikkat" satırı 2.0 / 3.0 ölçekte iki boyutta.
- Yatay yön 891x411 (ölçek 1.0 ve 2.0): dört ekran (Home SOS kartıyla birlikte) ve SOS kartı tek başına, koyu tema, 2.0x.
- Sonuç: yerleşim değişikliği gerektiren taşma, erişilemeyen düğme ya da kılavuz ihlali **bulunmadı**; bu görevde yerleşim kodu değişmedi.

### Bulgular
- **AppBar başlığı kesilebilir:** "Geliştirici seçenekleri" tek satır AppBar başlığıdır; 320 dp genişlikte ve yazı ölçeği yaklaşık 1.3 ve üstünde üç nokta ile kesilmesi beklenir (yalnız geliştirici ekranı). Test fontu (Ahem) gerçek fonttan çok geniştir; bu yüzden testler AppBar başlıklarını dışarıda bırakır. Gerçek cihazda **doğrulanmadı**. Düzeltilmedi.
- **Diyalog odak varsayılanı (ÇÖZÜLDÜ, karar: varsayılan odak = "Vazgeç"):** Üç onay diyaloğunun üçünde de "Vazgeç" varsayılan odakta: ürün bilgisi onayı (`settings_page.dart:467`), silme onayı (`confirm_delete_dialog.dart:23`) ve "Kişi kaydedilsin mi?" (`settings_page.dart`, `autofocus: true`). Gerekçe: kişi kaydetmek kalıcı ve gizlilik açısından hassas bir eylemdir; kazara çift dokunuş ya da ekran okuyucu odak kayması onaylamamalı. Düğme sırası, etiketler ve sonuç değerleri değişmedi. Diyalog yolu `semanticLabel` ile başlıkla adlandırıldı (açılışta başlık duyurulur; varsayılan genel "Alert" idi); başlık ve soru metni birer kez bulunur (`test/presentation/save_contact_dialog_test.dart`). Gerçek cihazda (TalkBack / VoiceOver) **doğrulanmadı**.
- **Odak dönüşü:** üç diyalogda (ürün bilgisi onayı, silme onayı ve iki kapanış yolu, kişi kaydı; kişi kaydı için ayrıca `save_contact_dialog_test.dart`) kapanınca odak diyaloğu açan öğeye dönüyor (Flutter varsayılanı; testle doğrulandı). SOS veya alarm diyaloğu yok. TalkBack erişilebilirlik odağının dönüşü **telefonda doğrulanmadı**.
- **Hareket azaltma:** `MediaQuery.disableAnimations = true` iken okuma ilerleme çubuğu değerini hemen gösterir (belirli oranlı çubuk, geçiş animasyonu yok), bilgi kaybolmaz ve çalışan animasyon kalmaz (testle doğrulandı). Flutter'ın kendi sayfa geçişleri, anahtar / onay kutusu ve dokunma dalgası bu ayarı izlemez (çerçeve davranışı; test edilmedi). Uygulamanın kendi animasyonu yalnız geliştirici panelindeki belirsiz ilerleme çubukları (`developer_tools.dart:232,269`) ve açılış dönen göstergesidir (`app.dart:48`); ikisi de hareket azaltmayı izlemez. Gerçek cihaz ayarı **doğrulanmadı**.

### Çift konuşma denetimi (yalnız denetim; davranış değiştirilmedi, düzeltme önerilmedi, karar kullanıcıda)
Uygulama kendi TTS'iyle konuşur; TalkBack ise canlı bölgeleri (`liveRegion: true`) değişince okur. Aşağıdaki tabloda aynı bilginin iki yoldan da verildiği yerler "çift" işaretlidir. **Hepsi telefonda doğrulanmadı** (gerçek TalkBack + TTS çakışması duyulmadı; kodla çıkarıldı).

| Ekran / olay | Canlı bölge (TalkBack) | Uygulama TTS'i | Çift okunuyor mu |
|---|---|---|---|
| Ana ekran, bağlantı durumu değişimi (bağlandı / koptu / uyumsuz) | `home_page.dart:272` durum kartı, etiket "<başlık>. <alt metin>" | `assistant_controller.dart:325-345` "Gözlük bağlandı." / "Gözlük bağlantısı koptu." / uyumsuz | **Evet** (aynı bilgi, farklı cümle) |
| Mod değişimi, pil geçersiz kılması, SOS penceresi | `device_extras.dart:49` mod göstergesi, etiket `describeModeState` | `mode_observer.dart:145-175` ("Acil durum penceresi açık...", mod metni) | **Evet** |
| Kurulum adımı açıklaması | `onboarding_page.dart:73` (etiket = adım açıklaması) | `onboarding_controller.dart:210-221` aynı açıklama metni | **Evet, birebir aynı metin** |
| Kurulum mesajı (hata / bilgi) | `onboarding_page.dart:90` | ilgili TTS **doğrulanmadı** (tek tek izlenmedi) | Belirsiz |
| Eşya arama hedefi seçimi | `search_selector.dart:66` (seçili hedef kutusu) | `search_mode_controller.dart:25-34` "Arama modu: ... aranıyor..." | **Evet** |
| Ana ekran uyarı bandı (`Uyarı. ...`) | `home_page.dart:417` | Bazı uyarılar ayrıca söylenir (ör. `assistant_controller.dart:306-311` "Arka plan servisi başlatılamadı...") | **Kısmen** (yalnız TTS'i olan uyarılarda) |
| Metin / barkod okuma sonucu | `read_text_section.dart:81` yalnız kısa başlık ("Okunan metin") | `text_reading_controller.dart:374-395` metnin kendisi | Hayır (tasarım gereği: başlık kısa, metin yalnız TTS'te; başlık + TTS art arda duyulur) |
| Metin okuma hatası ("Kamera karesi alınamadı." vb.) | aynı başlık ("Metin okuma") | aynı hata metni TTS'te | Kısmen (genel başlık + hata metni) |
| SOS durum kartı | **Canlı bölge değil** (`sos_status_card.dart`, `container` + etiket) | `sos_controller.dart:340` anonslar | Hayır |
| Gözlük durum kartı (pil, sinyal) | **Canlı bölge değil** (kodda gerekçesi yazılı) | pil uyarıları `device_status_controller.dart:210` | Hayır |
| Ayarlar: acil kişi durumu | `settings_page.dart:273` | kaydetmede TTS **yok** (`user_settings_controller.dart:131` yalnız hız örneği) | Hayır |
| Ayarlar: gözlük kayıt durumu | `settings_page.dart:354` | TTS yok | Hayır |
| Ayarlar: bağlantıyı dene sonucu | `connection_test_button.dart:121` | TTS yok (`connection_test_controller.dart` konuşmaz) | Hayır |

### Bilinçli YOK listesi
- **Arama süresi göstergesi:** arama durumunu izlemek `READ_PHONE_STATE` izni gerektirir ve yanıltıcı olabilir (karar 2026-11-08, `docs/srs_v1_1_notes.md`). Kartta yalnız uygulama sayacı ("Yaklaşık 0:12") vardır.
- **Audio output seçimi:** Android ses yönlendirmesini sistem yönetir; platform kanalı gerekir ve telefonda doğrulanamadı.
- **SOS iptali:** protokol kararı bekliyor (`docs/device_protocol_v2_open_questions.md` #31).

### Telefonda doğrulanmadı
Gerçek TalkBack ses deneyimi (yukarıdaki çift konuşmalar dahil), gerçek cihaz yazı ölçeği (azami değer cihaza göre değişir), Flutter geçişlerinin sistem "animasyonları kaldır" ayarına tepkisi, TalkBack odak dönüşü.
