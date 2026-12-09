# Ürün bilgisi sorgusu (Open Food Facts) — tasarım ve temel altyapı

Durum: **altyapı, akış bağlantısı, mock ve Ayarlar arayüzü var; varsayılan KAPALI; canlı API ile doğrulanmadı**. Gerçek bir yanıtla **doğrulanmadı**: alan adları kamuya açık belgeden alındı
(`product_name`, `brands`, `allergens_tags`, `traces_tags`, `ingredients_text`, `status`), testler elle yazılmış küçük örneklerle ve sahte HTTP
istemcisiyle çalışır; hiçbir test ağa çıkmaz.

## Amaç
Taranan barkodun ürün adını ve alerjen bilgisini sesli söylemek. Veri **gönüllü katkılıdır ve doğruluk garantisi yoktur**; sistem hiçbir zaman
"alerjen içermiyor" ya da "güvenli" demez.

## Barkod / metin akışı (bu görevle birlikte)
`TextReadingController` aynı karede **önce barkod** arar. Barkod varsa yalnız o okunur ve OCR hiç çalıştırılmaz (çevredeki yazı okunmaz). Barkod
yoksa OCR çalışır. Ayrı bir "barkod modu / metin modu" yoktur; tek "Metin Oku" düğmesi vardır, barkod önceliklidir. Barkod okuyucu hata verirse
OCR'a düşülür. Önceki davranışta (önce OCR) yazılı bir ürün ambalajında barkoda hiç bakılmıyordu.

## Mimari
| Katman | Parça | Görev |
|---|---|---|
| Domain | `ProductInfoPort`, `ProductInfoResult` (`ProductFound`, `ProductNotFound`, `ProductNetworkUnavailable`, `ProductLookupFailure`) | Tipli sonuç; port hata fırlatmaz |
| Domain | `allergen_labels.dart` | Etiket → Türkçe harita; bilinmeyen etiket "diğer: <ham>" |
| Domain | `product_speech.dart` | Saf konuşma metni üretici |
| Data | `OpenFoodFactsAdapter` | `https://world.openfoodfacts.org/api/v2/product/<barkod>?fields=...`, 5 sn zaman aşımı, istemci tarafı 10 sorgu/dk |
| Data | `CachedProductInfo` + `SqliteProductCache` | Önce önbellek; bulundu 30 gün, bulunamadı 1 gün; hata ve "ağ yok" önbelleğe yazılmaz |
| Application | `ProductLookupController` | Ayar kapalıysa `null` döner, port hiç çağrılmaz |
| Ayar | `UserSettings.productLookupEnabled` (varsayılan kapalı), `allergenProfile` | Şema v7 sütunları `product_lookup`, `allergen_profile` |

Şema v7: `UserSettings.product_lookup`, `UserSettings.allergen_profile` ve `ProductCache(barcode PK, json, found, stored_at)`. HTTP için ek
bağımlılık yok (`dart:io` `HttpClient`, sahte istemciyle değiştirilebilir arka yüz).

## Open Food Facts koşulları
- API anahtarsızdır; **özel bir User-Agent zorunludur**: `EyeCon/<sürüm> (<iletişim>)`. İletişim şu an **yer tutucu**
  (`kProductLookupContact = contact-placeholder@example.invalid`); yayından önce proje adresiyle değiştirilmeli.
- Ürün okuma sınırı **dakikada 15 sorgu** (IP/kullanıcı başına); istemci kendini **10/dk** ile sınırlar. 429 ve 503 tipli sonuçlara çevrilir.
- Veri ODbL / CC BY-SA ile lisanslıdır; **atıf gerekir** (arayüz geldiğinde "Veri: Open Food Facts" gösterilmeli; şimdilik arayüz yok).
- Veri gönüllü katkılıdır; eksik, eski ya da yanlış olabilir.

## Güvenlik kuralları (konuşma metinleri)
1. Alerjen alanı boşsa: "Alerjen bilgisi bulunamadı. Etiketi kontrol edin." Boş alan **bilgi yok** demektir, **alerjen yok** demek değildir; kodda ayrı
   temsil edilir (`hasAllergenInfo`).
2. Hiçbir çıktı "içermiyor", "güvenli", "güvende", "alerjensiz" demez. Test, tüm sonuç ve profil kombinasyonlarını tarar.
3. Kullanıcı profiliyle eşleşme "Dikkat: süt var." ile **öne alınır**; iz eşleşmesi "izi olabilir" diye söylenir.
4. Eşleşme yoksa ve ürünün alerjen verisi varsa: "Seçtiğiniz alerjenler görünmüyor, ancak bu bir garanti değildir." Ürünün alerjen verisi
   yoksa bu cümle **söylenmez** (yanlış güven verir).
5. Her bulundu çıktısı "etiketi kontrol edin" uyarısını taşır.

## Gizlilik
Barkod numarası **üçüncü tarafa** (Open Food Facts) gider. Bu yüzden "Ürün bilgisi sorgusu" ayarı **varsayılan kapalıdır**; kapalıyken ağ çağrısı
yapılmaz. Önbellek yalnız telefonda tutulur. Kullanıcıya açma sırasında açıklama gösterilmeli (arayüz kapsam dışı).

## Sesli komut gizliliği
Sesli komut telefonun kendi konuşma hizmetini açar (`RecognizerIntent`, `MainActivity.kt`). Bu hizmet (ör. Google) sesi **buluta gönderebilir**;
EyeCon sesi kaydetmez, yalnız dönen metni komut olarak ayrıştırır. Uygulamada Yardım > Gizlilik bölümünde (`voicePrivacyNote`) TR/EN olarak
yazılıdır. Çevrimdışı konuşma paketi olmayan telefonda komut internet gerektirir. Cihazda doğrulanmadı.

## Device modunda internet sınırlaması
Gözlüğe bağlıyken `NetworkJoiner` süreci gözlüğün internetsiz SoftAP ağına bağlar (`NetworkJoiner.kt:92` `bindProcessToNetwork(network)`; ağ
`NET_CAPABILITY_INTERNET` olmadan istenir, `NetworkJoiner.kt:15-22`). Süreç içindeki tüm soketler, `dart:io` dahil, o ağdan çıkar; dolayısıyla
**gözlükteyken ürün sorgusu internete ulaşamaz** ve `ProductNetworkUnavailable` ("İnternet yok, ürün bilgisi alınamadı.") döner. Mobil veriye zorlama bu
görevde **yok**. Olası çözüm: ürün sorgusu için ağ seçmeli soket (`Network.openConnection` / `network.socketFactory`) ile mobil veri ağını kullanan
küçük bir Kotlin köprüsü, ya da sorgu sırasında bağı kısa süre bırakmak (SOS/akışı bozabileceği için önerilmez). Bu **doğrulanmadı**.
Phone ve mock ortamında sorgu normal internetle çalışır.

## İletişim yapılandırması ve derleme
User-Agent iletişim değeri koda gömülmez; derlemede verilir:

```
flutter run --dart-define=EYECON_CONTACT=<proje iletişim adresi>
flutter build apk --release --dart-define=EYECON_CONTACT=<proje iletişim adresi>
```

Verilmezse yer tutucu (`contact-placeholder@example.invalid`) kalır ve özellik **yapılandırılmamış** sayılır: Ayarlar'daki anahtar devre dışıdır
("İletişim adresi yapılandırılmadı"), port hiç çağrılmaz. Mock ortamında (`EYECON_ENV=mock`) ağ kullanılmadığı için özellik her zaman yapılandırılmış sayılır.

## Akışa bağlama, mock ve ayarlar (bu görevle birlikte)
- **Bağlama:** `TextReadingController` barkodu okuyunca, "Ürün bilgisi sorgusu" **açık** ve özellik **yapılandırılmış** ise ve değer yalnız rakamsa
  (6-14 hane, QR değil): önce "Barkod okundu, ürün aranıyor." söylenir, sorgu en çok 5 sn sürer, sonuç **tek anons** olarak söylenir. Zaman aşımında
  "Ürün bilgisi alınamadı." Anonslar `ocr:` anahtar önekini ve `exclusive` kuralını korur. Ayar kapalı/yapılandırılmamışsa önceki barkod davranışı aynıdır
  (rakamlar tek tek okunur) ve port hiç çağrılmaz. QR kodlar ve rakam olmayan değerler **hiçbir zaman** gönderilmez.
- **Kart:** okunan metin kartının altında ürün adı, marka, alerjenler, iz ve **her zaman** "Veri topluluk kaynaklıdır; etiketi kontrol edin." satırı;
  profil eşleşirse en üstte "Dikkat". Kart tek ekran okuyucu durağıdır (etiket tüm satırları taşır, görünen satırlar semantics dışıdır).
- **Mock:** `EYECON_ENV=mock` gerçek HTTP yerine `MockProductInfoPort` kullanır: `8690000000011` alerjenli (süt, gluten; iz kuruyemiş), `8690000000028`
  alerjen alanı boş, `8690000000035` bulunamaz, `8690000000042` ağ yok, diğerleri bulunamaz. Mock'ta özellik her zaman yapılandırılmış sayılır. Phone
  ortamı gerçek adaptörü kullanır (yapılandırma gerekir).
- **Ayarlar:** "Ürün bilgisi" bölümü: (1) "Ürün bilgisi sorgusu" anahtarı (varsayılan kapalı; açarken bilgilendirme penceresi, ilk odak "Vazgeç", "Aç"
  yalnız onaylayınca açar; yapılandırılmamışsa anahtar devre dışı ve "İletişim adresi yapılandırılmadı" yazar), (2) "Alerjenlerim" (14 onay kutusu,
  Türkçe ad), (3) Open Food Facts atfı (ODbL / CC BY-SA). Ayarlar ekran okuyucu durak sınırı 20 → 24 (ölçülen 22).
- **Gözlem:** Geliştirici ekranında barkod tarama süresi (RollingStats) ve ürün sorgusu sayaçları (bulundu, bulunamadı, ağ yok, zaman aşımı, diğer hata,
  önbellek isabeti). Barkod numarası kaydedilmez.

## Barkod numarası nerede saklanır
Barkod numarası **yalnız `RecognitionRecord`** içindedir ("Son sonuç / Tekrar oku" kullanır; `text_reading_controller.dart:149`). **EventLog'da yoktur**: tam, kısaltılmış ya da özet olarak yazılmaz; yalnız tür (`barcode`), biçim, uzunluk ve ürün sorgusu sonuç sınıfı (`disabled`, `found`, `notFound`, `networkUnavailable`, `timeout`, `otherFailure`) yazılır (`text_reading_controller.dart:225`; test: `test/application/event_log_barcode_test.dart`). Metrics günlüğünde, geliştirici ekranı günlüğünde ve dışa aktarımda da yoktur. Önbellekte (`ProductCache`) barkod, ürün kaydının anahtarı olarak telefonda tutulur ve dışarı aktarılmaz.

## Yönlendirmeli barkod taraması (eklendi 2026-11-10)
Barkod hâlâ OCR'dan önce aranır; fark, aramanın tek kare yerine **15 sn bütçeli bir oturum** olmasıdır (`BarcodeScanPolicy.guidedScan`, uygulama varsayılanı; testlerde `flutter_test_config` `single` kullanır, eski `maxFrames/budget` ilkesi değişmedi). Parçalar:
- `domain/services/frame_quality.dart` — `analyzeLuma`: Laplacian varyansı (küçültülmüş luma), ortalama parlaklık, doygun piksel oranı → `ok/blurry/dark/glare`. Eşikler adlı sabit, **başlangıç değeri, telefonda kalibre edilecek**. JPEG çözme ve ölçüm `data/vision/isolate_frame_quality.dart` içinde arka plan izolatında yapılır, süre ölçülür.
- `domain/services/scan_guidance.dart` — `ScanGuidance`: saf durum makinesi; son iki kare aynı sorunu gösterirse ipucu (karanlık > bulanık > parlama), 6. sn "Ürünü yavaşça çevirin.", 10. sn "Barkod genelde alt veya arka yüzdedir."; aynı ipucu 6 sn, herhangi iki ipucu 4 sn içinde tekrarlanmaz. Metinler aynı dosyada (projede ayrı strings dosyası yok).
- `application/text/scan_session.dart` — `ScanSession`: bir anda tek kare, kare başına barkod + kalite birlikte, ilk barkodda durur, süre dolunca ya da `cancel()` ile biter (tek zamanlayıcısı kareler arası bekleme, iptalde kapanır). Karanlıkta `TorchPort` varsa meşale açılır, oturum sonunda kapanır; hata sessizce yutulur (gözlük kaynağı `TorchPort` değildir).
- `TextReadingController` — ipuçları `AnnouncementQueue`'ya normal öncelik ve kesilebilir olarak girer (sonucu kesmez, sonuç bulununca bekleyenler atılır, ekranda canlı bölge yoktur, TalkBack çift okumaz). Süre dolarsa "Barkod bulunamadı." söylenir ve mevcut OCR akışı son kareyle çalışır. Ekrandan çıkınca (`ScanLeaveGuard`) ya da `cancelScan()` ile oturum sessizce biter.
- Günlük: `[SCAN]` satırları yalnız sayısal kalite, ms, sonuç sınıfı ve ipucu kodu içerir; barkod değeri, görüntü, OCR metni yoktur. `[BARCODE]` kuralları değişmedi. Geliştirici ekranında son oturumun kare tablosu vardır.
Telefonda ve gözlükte denenmedi: bkz. `docs/hardware_day_checklist.md` bölüm 14.

## Kapsam dışı
- Sorgu sonucu için ayrı tam ekran, geçmiş listesi ve önbellek temizleme düğmesi.
- İlaç barkodları, Türkiye'ye özel ürün kaynakları (Open Food Facts'te Türkiye kapsamı bilinmiyor, **doğrulanmadı**).
- Mobil veriye zorlama (yukarıda).
- Alan adlarının gerçek yanıtla doğrulanması ve iletişim adresinin belirlenmesi.
