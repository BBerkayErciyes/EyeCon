# Ürün bilgisi sorgusu (Open Food Facts) — tasarım ve temel altyapı

Durum: **altyapı var, arayüz yok, varsayılan KAPALI**. Gerçek bir yanıtla **doğrulanmadı**: alan adları kamuya açık belgeden alındı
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

## Kapsam dışı
- Arayüz (ayar anahtarı, alerjen profili ekranı, atıf metni, sorgu sonucu kartı) ve `TextReadingController`'a bağlama.
- İlaç barkodları, Türkiye'ye özel ürün kaynakları (Open Food Facts'te Türkiye kapsamı bilinmiyor, **doğrulanmadı**).
- Mobil veriye zorlama (yukarıda).
- Alan adlarının gerçek yanıtla doğrulanması ve iletişim adresinin belirlenmesi.
