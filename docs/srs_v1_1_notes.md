# SRS v1.1 için notlar (SRS sahibine)

Kapsam: `SRS_EYECON.pdf` (depo dışında, değiştirilmedi). Sistemin 2026-11-08 kararlarıyla (D1-D9) SRS'ten ayrıştığı ya da SRS'in açık bırakıldığı
noktalar. Kaynak belgeler: `docs/device_protocol_v2.md` §7, `docs/device_protocol_v2_open_questions.md`,
`docs/firmware_requirements_from_decisions.md`. **SRS'in tam metnini bu belgeyi yazarken okuyamadım**: SRS maddelerine yalnızca karar kayıtlarında
geçen numaralarla (UC-02 4a, UC-02 2a, UC-03 2a, P-02) atıf yapıyorum; "SRS'te şu an yazan" alanları karar kayıtlarından çıkarılmıştır ve
**doğrulanmadı**. Davranış sözleşmelerinde SRS önceliklidir; aşağıdaki öneriler SRS v1.1'e girerse sistem buna uyar.

Her not: SRS referansı, sistemin şimdiki davranışı, önerilen SRS metni.

## 1. UC-02 4a: SOS tekrarında yeniden arama (30 sn "episode" kuralının yerine)

- **SRS referansı:** UC-02 (SOS), alternatif akış 4a (aramanın ardından tekrar basış; SRS'te 5 sn, sistemde 3 sn: bkz. §10).
- **Sistem şimdi:** Gözlükten gelen SOS_EVENT, SOS_ACK'ı bu bağlantıda henüz gönderilmemişse (arama sürüyorsa dahil) ya da ACK gönderileli 3 sn dolmamışsa
  **yinelenendir**: ikinci arama yapılmaz, aynı SOS_ACK sonucu tekrar gönderilir. Başka her SOS_EVENT **yeni SOS**'tur ve yeniden arar. Yani ACK'tan en az
  3 sn sonra yapılan yeni bir 3 sn basış her zaman yeni bir arama başlatır. Deneme numarası (`attempt`) yinelenenleri bulmak için kullanılmaz.
  (Daha önce önerilen "30 sn episode" kuralı kaldırıldı.)
- **Önerilen SRS metni:** "4a. Kullanıcı aramadan sonra SOS düğmesini yeniden 3 sn basılı tutarsa sistem acil durum kişisini yeniden arar. Aynı basışın
  ağ üzerindeki tekrarları (yeniden iletim) ikinci arama başlatmaz."

## 2. UC-02 2a: Telefon bağlı değilken SOS, 5 sn bekleme ve kopma sonrası devam

- **SRS referansı:** UC-02, alternatif akış 2a (telefona bağlantı yok).
- **Sistem şimdi:**
  - 3 sn basış tamamlandığında telefon bağlı değilse gözlük **en çok 5 sn** bağlantı bekler (el sıkışma sürüyor olabilir ya da kısa bir Wi-Fi kesintisi).
    Gelmezse "başarısız" titreşimi çalar, arama yapılmaz, beklemede SOS kalmaz.
  - SOS_EVENT gönderildikten sonra ama SOS_ACK gelmeden bağlantı koparsa SOS beklemede kalır; yeniden bağlanınca (yeni HELLO_ACK) `attempt=1` ile ve yeni
    10 denemelik bütçeyle sürer. Genel üst sınır, 3 sn basışın tamamlanmasından itibaren **60 sn**; süre dolunca ya da yeni bağlantıdaki 10 deneme ACK'sız biterse "başarısız" titreşimi çalar ve gözlük bırakır. Kopma olmadan 10 deneme ACK'sız biterse de aynı: titreşim, hiçbir şey beklemede kalmaz.
  - Kritik pilde SOS penceresi açıkken telefon 2 sn'de bir, en çok 60 sn yeniden bağlanmayı dener.
  - **İstisna (ekip kararı, 2026-12-26):** SOS, gözlük Wi-Fi'ı kapatıp uyuduktan sonra ve telefon henüz dönmeden başlarsa bekleme 5 sn değil **60 sn**'dir (üst sınır 70 sn); beklerken 3 sn'de bir titreşim verilir. Bekleyen SOS'u telefon sesle duyurup arar. Gözlükte de uygulamada da SOS iptali yoktur.
- **Önerilen SRS metni:** "2a. Telefonla bağlantı yoksa gözlük 5 sn bağlantı bekler; bağlantı kurulmazsa kullanıcıya başarısızlık titreşimi verir. Bağlantı
  SOS iletildikten sonra kesilirse sistem, SOS'un ilk 3 sn basışından itibaren 60 sn boyunca iletmeyi sürdürür."

## 3. UC-03 2a / P-02: Çerçeve aktarım süresi (2 sn, nesne tanımada hizalandı; ölçülmedi)

- **SRS referansı:** UC-03 alternatif akış 2a ve performans maddesi P-02 (çerçeve aktarımı için 2 sn).
- **Sistem şimdi:** Uygulama, yakalama isteğine (CAPTURE_REQUEST) cevap beklerken zaman aşımı kullanır; nesne tanıma (UC-03) için bu süre 2 sn'ye indirildi (SRS ile hizalı, donanımda ÖLÇÜLMEDİ). Metin/barkod okuma (UC-04) 4 sn'de kaldı.
  SRS'teki 2 sn gerçek gözlükte ölçülmedi; hangisinin doğru olduğu **doğrulanmadı**.
- **Önerilen SRS metni:** "Yakalama isteğinden çerçevenin gelmesine kadar geçen süre 2 sn'yi aşarsa sistem hata bildirir. (Hedef süre donanım ölçümüyle
  belirlenecek; ölçüm sonucu P-02'ye yazılacaktır.)"

## 4. Full modda 20 fps ile `fpsMax` ≤ 15

- **SRS referansı:** Full (Tam) mod için kare hızı gereksinimi (20 fps; madde numarası karar kayıtlarında yok, **doğrulanmadı**).
- **Sistem şimdi:** Protokolde `STREAM_CONTROL.fpsMax` 1-15 aralığıyla sınırlıdır (aşan değer 15'e kırpılır) ve varsayılan 10 fps'tir. Gözlük 5 ardışık
  atılan karede hızı düşürür, 5 sn temiz akıştan sonra yükseltir. 20 fps protokolle gösterilemez.
- **Önerilen SRS metni:** "Full modda hedef kare hızı en çok 15 fps'tir (varsayılan 10 fps). Gerçek değer radyo kapasitesine göre gözlük tarafından düşürülür."

## 5. ToF 15 Hz ile telefona 100 ms

- **SRS referansı:** ToF örnekleme hızı (15 Hz; madde numarası **doğrulanmadı**).
- **Sistem şimdi:** Gözlük her yan için TOF mesajını **100 ms**'de bir telefona gönderir (toplam 20 mesaj/sn), değer değişmese de. Engel **refleksi** (titreşim)
  yerelde, gözlük üzerinde çalışır ve Wi-Fi, mod ya da el sıkışmaya bağlı değildir. Telefon yalnızca anons ve görüntü birleştirme için ToF alır.
  Radyo bütçesi (TOF 20 mesaj/sn + Full 10 fps JPEG) donanımda ölçülecek.
- **Önerilen SRS metni:** "Gözlük ToF sensörlerini en az 15 Hz örnekler ve her yan için 100 ms'de bir telefona iletir. Titreşim refleksi bu iletimden bağımsız,
  gözlük üzerinde çalışır."

## 6. Daha önceki notlar

### 6.1 Model profili Başlat'ta sabitlenir

- **SRS referansı:** Güç modlarına göre algılama (Ev/Tasarruf/Tam); madde numarası **doğrulanmadı**.
- **Sistem şimdi:** Dedektör model profili (Hızlı/Dengeli/Doğru) asistan **başlatılırken** seçilir ve çalışırken mod değişse bile değişmez; yeni profil bir sonraki Başlat'ta
  geçerli olur. Saver ve düşük pil: Hızlı; Home/Full: Dengeli; Doğru yalnızca elle.
- **Önerilen SRS metni:** "Algılama modeli, asistan her başlatıldığında güç moduna göre seçilir; çalışma sırasında mod değişikliği modeli değiştirmez."

### 6.2 Kritik pilde SOS gecikmesi

- **SRS referansı:** Kritik pil (<%5) davranışı ve SOS; madde numarası **doğrulanmadı**.
- **Sistem şimdi:** Kritik pilde gözlük bir STATUS ve MODE_STATE(`override=2`) gönderdikten sonra 300 ms içinde AP'yi kapatır; SOS yalnızca bir düğme basışının
  açtığı "yalnızca SOS" penceresinde (SOS yokken son basıştan 30 sn, etkin SOS varsa basıştan en çok 60 sn) iletilebilir. Telefon yeniden bağlanana kadar
  bir gecikme olur (2 sn'de bir deneme). Kritik başlarken etkin bir SOS varsa AP, SOS ACK'lanana, başarısız olana ya da 60 sn dolana kadar açık kalır.
- **Önerilen SRS metni:** "Pil kritik seviyedeyken SOS, düğmeye basıldıktan sonra açılan sınırlı bir pencere içinde iletilir; bu nedenle SOS çağrısı normal
  koşullara göre birkaç sn gecikebilir."

### 6.3 Uygulama "son uygulamalar"dan kapatıldıktan sonra SOS

- **SRS referansı:** SOS'un arka planda/ekran kapalıyken çalışması; madde numarası **doğrulanmadı**.
- **Sistem şimdi:** SOS ön plan servisine (`connectedDevice`) dayanır. Kullanıcı uygulamayı son uygulamalar listesinden kapatırsa servisin ve bağlantının
  sürüp sürmediği cihaz/üretici ayarına bağlıdır ve **doğrulanmadı** (`docs/manual_test_sos_background.md`). Bu durumda gözlük SOS'u 5 sn bağlantı bekleme ve 60 sn
  sınırıyla yeniden dener, ancak telefon tarafı çalışmıyorsa arama yapılmaz ve "başarısız" titreşimi çalar.
- **Önerilen SRS metni:** "SOS, uygulama kullanıcı tarafından sonlandırılmadığı sürece arka planda çalışır. Uygulama kapatılmışsa SOS desteklenmez ve gözlük
  başarısızlık titreşimi verir."

## 7. Bu kararlardan çıkan diğer davranışlar (bilgi)

| Karar | Davranış | SRS'e etkisi |
|---|---|---|
| D1 | `override=1` yalnızca Düşük pil sınırı etkin modu gerçekten düşürürse (kullanıcı Full → etkin Saver); kullanıcı Home/Saver iken `override=0`. Kritik'te her zaman `override=2`, etkin mod Home, kullanıcı modu korunur | Pil uyarı metni: "tasarruf moduna geçildi" yalnız Full'de duyulur |
| D3 | `batteryMv` süzülmüş hücre gerilimi (pin gerilimi x 2, SRS 1:2 bölücü); yüzde aynı süzülmüş gerilimden; eşikler (15/5, 18/8) süzülmüş yüzdeye uygulanır | Pil ölçümü tanımı |
| D5, D6 | SOS penceresi tek saat: SOS yokken son trafikten 30 sn; SOS etkinken 30 sn sayacı durur, en geç 60 sn. Pil ≥%8 olunca AP her zaman hemen açılır | Kritik pil çıkışı |
| D7 | Kritik pencerede gözlük yalnızca STATUS, MODE_STATE, TOF, SOS_EVENT gönderir (BUTTON_EVENT, STREAM_STATE, FRAME yok) | Yok |
| D9 | Cihaz modunda pil uyarıları gözlüğün bayraklarını izler (STATUS `lowBattery`/`critical`, MODE_STATE `override`); uygulamanın %15/%5 eşiği yalnızca yedek | Pil uyarı kaynağı |

## 8. SRS 2.1 wireframe farkları (UI-01..UI-05, bilgi)

SRS metni değiştirilmedi; aşağıdakiler uygulamanın wireframe'den bilerek ayrıldığı noktalardır (ayrıntı:
`docs/ui_gap_analysis.md`).

| Wireframe | Uygulamada | Neden / durum |
|---|---|---|
| UI-02 "SOS ends when the call ends" | SOS, arama **başlatılıp** SOS_ACK gönderilince biter; aramanın bitişi izlenmez. Ekrandaki sayaç uygulama sayacıdır ("Yaklaşık 0:12"), arama başlatma anından sayar | Arama durumunu izlemek `READ_PHONE_STATE` izni ister; **istenmiyor** (karar 2026-11-08) |
| UI-02 / UI-05 "Emergency contact (verified)" | "Acil kişi: <ad> (**onaylandı**)" | Gerçek doğrulama (deneme araması, SMS) yok; kullanıcı kaydederken onay penceresiyle onaylar. "Doğrulandı" denmez |
| UI-02 iptal düğmesi yok | İptal yok; yanlış SOS yalnız sistem arama ekranından kapatılarak durdurulur | Telefon tarafında geri sayım + iptal denendi ve ertelendi: SOS_ACK'i 5 sn geciktirir (gözlüğün 10 denemelik bütçesinin 6-7'si), iptalin protokolde karşılığı yok, kör kullanıcı için ekran iptali pratik değil. Öneri gözlük tarafında (`device_protocol_v2_open_questions.md` #31) |
| UI-02 "Speaker on" | Arama ahizede başlar | Karar bekliyor (`ui_gap_analysis.md` soru 3) |
| UI-05 "Audio output" | Uygulanmıyor | Android ses yönlendirmesini sistem yönetiyor (kulaklık/Bluetooth takılınca otomatik) |
| UI-05 "High contrast" | Henüz yok | Planlı (uygulama teması ya da sistem ayarı izlenecek; karar bekliyor) |
| Wireframe dili İngilizce | Arayüz **Türkçe** | Hedef kullanıcı Türkçe; teknik terimler belgelerde İngilizce |

## 9. Yeni gereksinim önerisi: ürün / alerjen bilgisi (öneri, SRS metni değiştirilmedi)

- **SRS referansı:** UC-04 (metin / barkod okuma) için yeni alternatif akış önerisi.
- **Sistem şimdi:** Barkod okunur ve numarası söylenir (barkod bulunursa OCR bastırılır). Ürün adı / alerjen sorgusu için altyapı vardır
  (Open Food Facts, önbellek, alerjen profili verisi) ancak arayüz yoktur ve ayar varsayılan **kapalıdır** (`docs/product_lookup_design.md`).
- **Önerilen SRS metni:** "Kullanıcı ürün bilgisi sorgusunu açtıysa ve internet varsa, sistem okunan barkodun ürün adını ve alerjen bilgisini
  sesli söyler. Sistem ürünün alerjen içermediğini ya da güvenli olduğunu hiçbir koşulda söylemez; alerjen bilgisi yoksa bunu belirtir ve
  etiketin kontrol edilmesini ister. Barkod numarası üçüncü tarafa gider; kullanıcı bunu açıkça kabul etmelidir."
- **Açık noktalar:** gözlük bağlıyken internet (süreç gözlük ağına bağlı), veri kaynağının doğruluğu ve lisans atfı, Türkiye ürün kapsamı.
- **Güncelleme (dev-next):** Barkod okunduğunda ürün adı ve alerjen bilgisi, kullanıcı "Ürün bilgisi sorgusu"nu açtıysa söylenir (Ayarlar anahtarı,
  bilgilendirme penceresi, alerjen profili, kart ve sabit uyarı metni). Proje iletişim adresi varsayılandır; `EYECON_CONTACT` derleme değişkeni isteğe bağlıdır.
  Alerjen verisi yoksa "Alerjen bilgisi bulunamadı" denir; "alerjen içermiyor" ya da "güvenli" hiçbir koşulda söylenmez. Open Food Facts alan adları ve
  gözlükteyken internet **doğrulanmadı**. Öneri SRS metni değişmedi.

## 10. SOS basılı tutma süresi: SRS 5 sn, sistem 3 sn (bilinçli değişiklik, 2026-12-08)

- **SRS referansı:** UC-02 (SOS) ve düğme uzun basma metni: SOS için 5 sn basılı tutma (ekip bildirimi; SRS metni bu belgede okunmadı).
- **Sistem şimdi:** basılı tutma süresi **3 sn** (`embedded_esp32/hw_bench/glasses_v2_bridge/src/main.cpp`, `kHoldMs = 3000`). Telefon bağlı
  değilken bağlantı bekleme süresi değişmedi: 5 sn (`kSosNoPhoneWaitMs`, §2).
- **Neden:** acil durumda kullanılabilirlik; 5 sn, panik anında kör bir kullanıcı için uzun.
- **Risk:** cepte ya da çantada yanlışlıkla tetiklenme. Kontrol: cep/çanta taşıma testi (gözlük ve telefon günlük taşımada, SOS deneme
  modunda), istenmeyen SOS_EVENT sayısı kaydedilir. **Henüz yapılmadı.**
- **U-02 ile ilişkisi yok:** U-02 basılı tutma tamamlandıktan SONRAKİ süreyi tanımlar; bu değişiklik U-02'den türetilmedi.
- **Önerilen SRS metni:** "SOS, gözlük düğmesinin 3 sn basılı tutulmasıyla başlar."
