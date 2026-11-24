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
