# Canlı demo kopya kağıdı: TELEFON modu

Kapsam: gözlük olmadan, yalnızca telefonla (`EYECON_ENV` verilmez = `phone`, varsayılan). Kaynaklar: `mobile_app/lib`,
`docs/phone_checklist.md`, `docs/vision_evaluation.md`. Kodda ya da belgelerde bulamadığım her şey "doğrulanmadı" diye işaretlidir.

## 1. Hazırlık (demodan önce)

- Release derleme önerilir: `flutter run --release` (ölçümler release ile alındı; `docs/phone_checklist.md` başı). Debug derlemede
  `[FRAMES]`/`[TTS]` günlükleri vardır ama yavaş olabilir.
- İzinler: **kamera** (zorunlu), bildirim (Android 13+, ön plan servisi için). Mikrofon izni manifestte yok; sesli komut yok.
  İlk açılışta kurulum (onboarding) kamera ve bildirim izni ister; kamerayı reddetmek kurulumu engellemez ama demo çalışmaz.
- Telefonun ses düzeyini açın; Ayarlar'da *Konuşma hızı*, *Ses düzeyi*, *Titreşim şiddeti* ve **Örnek konuş** düğmesiyle sesi deneyin.
- Dikey tutun (uygulama dikeye kilitli).

## 2. Hangi özellik nereden tetiklenir

| Özellik | Ekran / düğme | Ne zaman çalışır | Ne söyler (örnekler) |
|---|---|---|---|
| **Nesne algılama (YOLO)** | Ana ekran → **Başlat** (büyük düğme). Durdurmak için **Durdur**. Canlı kamera görüntüsü ve kutular üstte görünür (kutuda sınıf, yüzde, tahmini mesafe, örn. "kitap · 50% · 68 cm") | Başlat'tan sonra sürekli; ayrı bir "tara" düğmesi yok | "Önde sandalye, 1 metre", "Solda insan, 80 santim", belirsizse "muhtemelen sandalye", sınıfı bilinmiyorsa "engel"; çok yakınsa (Danger) "Dikkat! Önde insan, 40 santim" + telefon titreşimi |
| **Metin okuma (OCR)** | Ana ekran → **Metin Oku** (Başlat'tan sonra etkinleşir). Kamerayı yazıya tutun | Düğmeye basınca bir kare alınır (SVGA), ML Kit Latin metin tanıma | Metnin kendisi sesli okunur ve "Okunan metin" kartında görünür; yazı yoksa önce barkoda bakar; hiçbiri yoksa **"Metin bulunamadı."** |
| **Barkod / QR** | Aynı **Metin Oku** düğmesi (ayrı düğme yok): yazı bulunamazsa aynı karede barkod aranır | Yazı yoksa | Rakamlı barkod: "Barkod: 8 6 9 0 …" (rakamlar tek tek); QR: "QR kod: <içerik>" |
| **Eşya Bul** | Ana ekran → *Eşya Bul* listesi (insan, sandalye, şişe, bardak, telefon, kitap, bilgisayar, sırt çantası, televizyon, koltuk) | Asistan çalışırken; seçilince diğer engel uyarıları kapanır | "Aranan şişe sağda, 1 metre" (kritik öncelik) |
| **Son sonuç / Tekrar oku** | Ana ekran → *Son sonuç* kartı → **Tekrar oku** | Bir nesne/metin/barkod sonucu kaydedildikten sonra | Son sonucu yeniden okur |
| **Çalışma modu** | Ayarlar (sağ üst dişli) → *Çalışma modu*: Ev / Tasarruf / Tam | Modlar: Ev = kamera kapalı, yalnız mesafe sensörü; Tasarruf = yakın engelde görüntü; Tam = kamera sürekli (`mode_selector.dart`) | Telefon modunda bu modun kamerayı gerçekten kapatıp kapatmadığı: doğrulanmadı |

Okuma sırasında engel anonsları bekletilir; yalnızca Danger araya girer, okuma bitince engel anonsları sürer (`phone_checklist.md` §3).

## 3. Profil: Dengeli (Balanced) / Hızlı (Fast)

Yeri: Ana ekranın altındaki **"Geliştirici: model ve ölçüm"** kartı (genişletilir). Yalnızca telefon ve mock ortamında görünür; gözlük
ortamında yoktur. Asistan çalışırken (veya başlarken) **kilitli**; değiştirmek için önce Durdur.

| Profil | Model dosyası | Çıkarım (Redmi Note 9, p50) | Ne zaman |
|---|---|---|---|
| **Hızlı (fast)** | `variants/yolo26n_int8` (INT8, kalibre) | ~145 ms | Otomatik: Tasarruf modu ve düşük pil |
| **Dengeli (balanced)**, varsayılan | `variants/yolo26n_w8a32` | ~195 ms | Otomatik: Ev ve Tam modlar |
| Doğru (accurate) | `variants/yolo26s_w8a32` | ~400 ms | **Yalnız elle**; demoda önerilmez (kare atlar) |

- **Otomatik (güç moduna göre)** anahtarı varsayılan açıktır. Kapatınca Hızlı/Dengeli/Doğru elle seçilir. Profil Başlat'ta sabitlenir;
  çalışırken mod değişse bile model değişmez (`docs/vision_evaluation.md` §6.5, §7).
- Hangi modelin yüklendiğini görmek için günlükte `[DETECT] model: variants/yolo26n_w8a32 (profil balanced …` satırına bakın.
- Dengeli, Hızlı'dan daha yüksek güven skoru verir; bu yüzden daha çok "engel" duyulabilir (aşağıdaki sınırlar).

## 4. Çevrimdışı ne çalışır

- **YOLO modelleri pakettedir (asset)**: `assets/models/variants/` altında `yolo26n_int8`, `yolo26n_w8a32` (her biri ~2,8 MB),
  `yolo26s_int8`, `yolo26s_w8a32` (~9,8 MB), ayrıca `assets/config/detection_policy.json`. Nesne algılama internet gerektirmez.
- **Metin tanıma ve barkod**: Google ML Kit eklentileri (`google_mlkit_text_recognition`, `google_mlkit_barcode_scanning`). Modellerin
  uygulamaya gömülü mü yoksa Google Play Hizmetleri'nden indirilen mi olduğu kodda/belgede yazmıyor: **çevrimdışı çalıştığı doğrulanmadı**.
  Demodan önce uçak modunda bir kez deneyin.
- Konuşma: telefonun kendi TTS motoru (`flutter_tts`); Türkçe sesin yüklü ve çevrimdışı olduğu doğrulanmadı, "Örnek konuş" ile deneyin.

## 5. Bilinen sınırlar

- **Eşikler kalibre değil.** Güven eşikleri (kutu 0.40, orta 0.40, yüksek 0.60, genel "engel" 0.45, anında 0.60) INT8 için ayarlandı; `w8a32`
  için gözden geçirme yapıldı ama değiştirilmedi. **Yanlış pozitif davranışı ölçülmedi** (`vision_evaluation.md` §7.3, §7.4). Mikrodalga,
  fare, şişe gibi "engel olmayan" sınıflar da genel **"engel"** diye duyulabilir.
- **Mesafe tahminidir.** Telefon modunda mesafe kutudan tahmin edilir (gerçek ToF yok); sayılar (örn. "68 cm") kesin değildir. Doğruluğu doğrulanmadı.
- **Tekrar eden anonslar.** Telefon modunda uzun süre aynı nesneye bakarsanız aynı anons tekrar eder (yalnızca kuyruğun 4 sn bekleme süresiyle
  sınırlı; gözlük modundaki 10 sn tekrar politikası telefon modunda yok: `speech_providers.dart`).
- **SOS.** Telefon modunda SOS tetikleyicisi yok (düğme/SOS olayları `NoDeviceEvents`). Yine de Ayarlar'da gerçek bir kişi kayıtlıysa
  uygulama gerçek arama yapabilir (`AndroidCallAdapter`, `CALL_PHONE` izni). **Demoda SOS'u denemeyin, acil kişi olarak gerçek numara girmeyin.**
- **Gözlük modunda canlı görüntü yok**: ekranda "Canlı görüntü yalnızca telefon modunda kullanılabilir." yazar. Demo telefon modunda yapılır.
- Telefon modunda "Tanı" (tek seferlik nesne tanıma) düğmesi yok; bu yalnızca gözlük düğmesiyle tetiklenir (`recognitionControllerProvider`, `deviceEvents`).
- Türkçe sınıf adları sınırlı bir tablodan gelir; tabloda olmayan sınıf İngilizce adıyla okunur (`obstacle_announcement_formatter.dart`).
- Isınma/pil: uzun çalışmada ısınma ve pil tüketimi ölçülmedi (`vision_evaluation.md` §7.4).

## 6. Demo sırasında yapma

- SOS'u deneme, acil kişi olarak gerçek numara girme, Ayarlar'da *Kişiyi sil/Kaydet* ile uğraşma.
- Asistan çalışırken profili değiştirmeye çalışma (kilitli); değiştireceksen önce **Durdur**, sonra **Başlat**.
- "Doğru (yolo26s)" profilini seçme (~400 ms/kare, kare atlar).
- Geliştirici panelinden *Benchmark* veya *Karşılaştır* düğmelerine basma (kamera ve model meşgul olur, uzun sürer).
- Ekranı döndürme; kamerayı kapatıp açan izin ayarlarına girme; uygulamayı arka plana atıp uzun süre bekleme.
- Zayıf ışıkta OCR gösterme; metni 30-50 cm mesafeden ve dik tutarak gösterin (doğrulanmadı: en iyi mesafe ölçülmedi).
- Yeni model/eşik denemesi yapma; demodan önce son derlemeyi telefonda bir kez uçtan uca çalıştırın.
