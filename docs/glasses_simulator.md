# Gözlük simülatörü (protocol v2) ve entegrasyon testleri

Donanım olmadan, **gerçek WebSocket adaptörünü** (`WebSocketClientLink` + `connectDartIoWebSocket`) protocol v2'yi konuşan bir sunucuya karşı
sınamak için. Yeni bir simülatör yazılmadı: `tools/mock_esp32` (`MockServer`) zaten var; bu görevle yalnız loopback'e bağlanma seçeneği
(`bindAddress`) ve kabul edilen bağlantı sayacı (`acceptedConnections`) eklendi. Uygulama davranışı değişmedi.

## Nasıl çalıştırılır
```
# Entegrasyon testleri (uygulama tarafı, ~6 sn, yalnız 127.0.0.1, rastgele port):
cd mobile_app
flutter test test/integration_sim/glasses_sim_integration_test.dart

# Simülatörün kendi testleri (161):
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

## Kasten yok / doğrulanmadı
- Gerçek Wi-Fi kopması: simülatörde "kopma" bir WebSocket close çerçevesidir (1011); gerçek donanımda yarı açık soket olur. `dart:io` TCP reset gönderemez. Bu **donanımda doğrulanacak** (checklist bölüm 5).
- Yan başına ToF tetiği (< 2.0 m, > 2.5 m yeniden silahlanma), 3 sn bekleme ve kamera süresi modellenmiyor; burst `burst` komutuyla başlar.
- Canlılık: `dart:io` yalnız `pingInterval` sunar; "2 kaçırılan pong ya da 12 sn" kuralı birebir modellenmiyor (`tools/mock_esp32/README.md`, "Mock gaps").
- Ürün yazılımı v1/v2 farkı gibi belgelenmemiş davranışlar kodlanmadı. Gerçek gecikme, radyo yükü ve fps **ölçülmedi**.
- Protokol belgesinde belirsiz kalanlar (tahmin edilmedi): Saver karelerinde bit1/bit2'nin yalnız ilk karede mi her karede mi olduğu (`hardware_day_checklist` 20),
  gerçek `FRAME` başlığındaki ToF alanlarının burst dışı karelerdeki değeri (simülatör 0xFFFF yazar), aşırı büyük FRAME için üst sınır (belgede yok; telefon sınırlamıyor).
