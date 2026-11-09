# Gözlük simülatörü (protocol v2) ve entegrasyon testleri

Donanım olmadan, **gerçek WebSocket adaptörünü** (`WebSocketClientLink` + `connectDartIoWebSocket`) protocol v2'yi konuşan bir sunucuya karşı
sınamak için. Yeni bir simülatör yazılmadı: `tools/mock_esp32` (`MockServer`) zaten var; bu görevle yalnız loopback'e bağlanma seçeneği
(`bindAddress`) ve kabul edilen bağlantı sayacı (`acceptedConnections`) eklendi. Uygulama davranışı değişmedi.

## Nasıl çalıştırılır
```
# Entegrasyon testleri (uygulama tarafı, ~17 sn, yalnız 127.0.0.1, rastgele port):
cd mobile_app
flutter test test/integration_sim

# Simülatörün kendi testleri (190):
cd tools/mock_esp32
dart test

# Elle: telefondaki uygulamayı simülatöre bağlamak için (aynı Wi-Fi):
dart run bin/mock_esp32.dart --port 8765 --scenario happy_path
```
Testler `MockServer`'ı aynı süreçte başlatır (`port: 0`, `bindAddress: InternetAddress.loopbackIPv4`) ve her testin sonunda durdurur; port çakışması olmaz.
Süreleri kısaltmak için bağlantı sınıfının kendi parametreleri kullanılır (`handshakeTimeout`, `backoff`, `livenessTimeout`); gerçek uzun bekleme yoktur.

## Desteklenen mesajlar (docs/device_protocol_v2.md)
| Yön | Mesaj | Simülatörde |
|---|---|---|
| gözlük → telefon | HELLO, MODE_STATE, STATUS, TOF, FRAME (reason 0/1/2), BUTTON_EVENT, SOS_EVENT, STREAM_STATE | var |
| telefon → gözlük | HELLO_ACK (0 ve 1; 1 → close 4001), MODE_SET, CAPTURE_REQUEST (requestId yankılanır), FRAME_DONE, STREAM_CONTROL, SOS_ACK, HAPTIC | var |
| komutlar | `b`, `sos`, `burst`, `battery`, `drop`, `tof`, `malformed`, `wake`, `status` | `MockServer.runCommand` (README: "Console commands") |
| hata enjeksiyonu | yavaş HELLO, sessiz eş, yanıtsız capture, bağlantı kopması ve reddetme süresi, bozuk/kesik/bilinmeyen/metin çerçeveleri, `malformed hex <HEX>` ile keyfi bayt | senaryo JSON'u (`tools/mock_esp32/scenarios`) |

JPEG: depodaki `lib/sample_jpeg.dart` (küçük sentetik JPEG); yeni ikili dosya eklenmedi.

## Testlerin kapsadığı senaryolar (`mobile_app/test/integration_sim/`)
1. El sıkışma: HELLO verisi, boot modu senkronu, TOF akışı.
2. Uyumsuz sürüm: close 4001, durum `incompatible`, yeniden bağlanma döngüsü yok (bağlantı sayısı 1).
3. HELLO geç gelirse: el sıkışma zaman aşımı, artan geri çekilmeyle yeniden deneme; gerçek varsayılanlar 0,5 sn ... 10 sn, 3 sn.
4. Capture: istek kimliği eşleşir ve FRAME_DONE gider; başka `requestId` yok sayılır; yanıt yoksa "Kamera karesi alınamadı." ve meşgul kalınmaz.
5. Saver burst: FRAME_DONE gelmeden ikinci kare gelmez; ilk karede bit0.
6. SOS: SOS_EVENT 1, 2, 3 ... tekrarlanır, SOS_ACK'ta durur; kopmada arama yapılmaz ve yeniden bağlanınca tek arama kalır.
7. Kopma ve yeniden bağlanma: son kullanıcı modu korunur ve yeniden bağlanınca MODE_STATE ile geri gelir.
8. Bozuk girdi (tohum 42): rastgele kısa/kesik çerçeveler, bilinmeyen tip, metin çerçevesi, telefonun göndermesi gereken mesajlar (HELLO, FRAME_DONE) ters yönde, 200 KB FRAME: çökme yok, bağlantı açık, sonraki capture çalışır.

9. Yarı açık soket (`MockServer.goSilent()`): sınırın altında (0,6 sn / 1 sn) bağlantı korunur ve trafik sürer; üstünde bağlantı yaklaşık 1 sn'de kayıp sayılır, asistan "Gözlük bağlantısı koptu." der, yeniden bağlanma denemesi sessizlik sürerken askıda kalır, `resume()` sonrası "Gözlük bağlandı." ve normal akış.
10. ToF yaklaşma profili → burst → `ObstaclePipeline` → HAPTIC: tek karede bir kare, 2,0 → 2,5 m yeniden silahlanma, yan başına bekleme (burst bitiminden sayılır), sol / sağ / ikisi için HAPTIC yönü ve gücü (uyarı: `doublePulse` 140, tehlike: `rapid` 255).
11. Yaklaşma sırasında BUTTON_EVENT + capture: istenen kare boru hattınca analiz edilmez ama onaylanır, kullanıcı yakalaması (`DetectorArbiter`) sırayı alır, aynı anda tek çıkarım, burst ve engel titreşimi bozulmaz.

## Yarı açık soket ve ToF profilleri (simülatör)

**Yarı açık soket** (`MockServer.goSilent({Duration? duration})` / `resume()`, konsolda `silent [ms]` / `resume`): bağlantı açık kalır ama sunucu hiçbir şey okumaz ve göndermez: kapanış çerçevesi yok, telefonun ping'lerine pong yok, mesaj yok (gönderilmek istenenler atılır, `mutedMessages`), yeni bağlantı denemeleri yanıtsız bekler (erişim noktasına ulaşılamıyor). `resume()` ile telefonun bu arada gönderdikleri işlenir ve bekleyen bağlantılar sırayla karşılanır. Mevcut `drop` komutundan farkı: o bir close çerçevesi (1011) gönderir. Bu **gerçek Wi-Fi kaybı değildir**: radyo/TCP davranışı, yeniden iletim ve gerçek süreler donanımda ölçülür.

**ToF profilleri** (senaryo JSON'unda `tofProfiles`, konsolda `profile <ad|stop>`): yan başına (sol / sağ) anahtar kareli mesafe-zaman eğrisi, anahtarlar arası doğrusal, son değer korunur. Yaklaşma, uzaklaşma ve 2,0 → 2,5 m histerezis geçişi eğriyle tarif edilir. `saverTrigger: true` ile simülatör, **yalnız `device_protocol_v2.md` §4'te yazanı** uygular: yan başına < 2,0 m'de burst, > 2,5 m'de yeniden silahlanma, burst bitiminden 3 sn bekleme (`saverTriggerMm`, `saverRearmMm`, `saverCooldownMs`; testlerde bekleme kısaltılır). Varsayılan kapalıdır; açılmadıkça burst yalnız `burst` komutuyla başlar. Örnek: `scenarios/tof_approach.json`.

### Belirsiz Saver ayrıntıları (belgede yok; tahmin edilmedi, simülatör yalnız en az seçimi yapar)
Aşağıdakiler `device_protocol_v2.md`'de yazmıyor. Simülatörün seçimi yanında verilir; **ürün yazılımının davranışı olarak okunmamalı**, donanımda / ürün yazılımı sahibinden netleşmeli:
1. **Başlangıç silah durumu:** bir yan, > 2,5 m okumayı bir kez görmeden silahlı sayılmaz. (Sınır: profil uzaktan başlamalı.)
2. **status 1 (menzil dışı) ve 2 (hata) okumaları:** tetiklemez ve yeniden silahlamaz.
3. **Seviye mi kenar mı:** "< 2,0 m" seviye koşulu olarak değerlendirilir (silahlı + bekleme bitmiş + mesafe < 2,0 m), yalnız geçiş anı değil.
4. **Başka yanın burst'ü sürerken eşiği geçen yan:** burst sürerken hiçbir yan değerlendirilmez (tetiklenmez, silahı harcanmaz); burst bitince hâlâ silahlı ve < 2,0 m ise tetiklenir. Yeniden silahlanma burst sırasında da çalışır.
5. **Bekleme ile yeniden silahlanmanın ilişkisi:** ikisi birlikte gerekir (silahlı **ve** bekleme bitmiş); bekleme sırasında görülen > 2,5 m hatırlanır.
6. **Anormal biten burst** (mod değişimi, kopma): bekleme yine başlar.
7. **İki yan aynı okumada:** tek burst, `flags` bit1 + bit2 birlikte. (Bit1/bit2'nin yalnız ilk karede mi her karede mi olduğu zaten belirsiz: checklist 20; simülatör her karede yazar.)
8. **Tetik yalnız etkin Saver'da** değerlendirilir; Home / Full / Critical'da silah durumu da güncellenmez.
9. Kamera süresi (kareler arası) yalnız `frameDoneDelayMs` ile taklit edilir; gerçek değeri belgede yok.

## Kasten yok / doğrulanmadı
- Gerçek Wi-Fi kopması: `drop` bir WebSocket close çerçevesidir (1011); yarı açık soket `goSilent()` ile taklit edilir ama **gerçek Wi-Fi kaybı değildir** ve `dart:io` TCP reset gönderemez. Bu **donanımda doğrulanacak** (checklist bölüm 5 ve 10).
- **Gözlüğün** canlılık kuralı ("2 kaçırılan pong ya da 12 sn", protokol Q9): simülatörde yok. `dart:io` yalnız `pingInterval` sunar (tek ping yanıtsız → 1001); sessiz modda gözlüğün kendi boşta kapatması da uygulanmaz ve burst / SOS sessizliğe doğru sürer. Uygulamanın kendi kuralı (12 sn mesaj yok) testte kısaltılmış süreyle sınanır; `dart:io`'nun uygulama tarafındaki 5 sn'lik ping'i testlerde gerçek süresiyle **sınanmadı**.
- Protokol belgesi canlılık kuralını yalnız gözlük için tanımlar; telefon tarafında "mesaj gelmezse 12 sn" kuralı belgede yazmaz, yalnız kodda vardır (`WebSocketClientLink.livenessTimeout`). Belge ile kod çelişmiyor ama belge bu kuralı da anmalı.
- Yan başına ToF tetiği, 3 sn bekleme: yukarıdaki sınırlarla modellendi; ürün yazılımının gerçek davranışı **doğrulanmadı**. Düğme basışı ile burst / obstacle önceliği için protokol belgesinde kural yok; sınanan yalnızca uygulamanın `DetectorArbiter` kuralıdır (kodunda "PROPOSAL" diye işaretli).
- Ürün yazılımı v1/v2 farkı gibi belgelenmemiş davranışlar kodlanmadı. Gerçek gecikme, radyo yükü ve fps **ölçülmedi**.
- Protokol belgesinde belirsiz kalanlar (tahmin edilmedi): Saver karelerinde bit1/bit2'nin yalnız ilk karede mi her karede mi olduğu (`hardware_day_checklist` 20),
  gerçek `FRAME` başlığındaki ToF alanlarının burst dışı karelerdeki değeri (simülatör 0xFFFF yazar), aşırı büyük FRAME için üst sınır (belgede yok; telefon sınırlamıyor).
