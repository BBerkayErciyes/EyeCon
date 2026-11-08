# SDD-04 Saver burst akışı

Tetik ve burst yönetimi **gözlük yazılımındadır**; telefon yalnızca gelen kareyi işler ve `FRAME_DONE` gönderir
(`mobile_app/lib/data/device/ws_device_ports.dart`: `WsFrameSource`, `ackEnabled`). Belirtim:
`docs/device_protocol_v2.md` §4. Mock davranışı: `tools/mock_esp32/lib/scenario.dart`
(`burstFrames=5`, `burstIntervalMs=100`, `burstDurationMs=1000`, `burstAckTimeoutMs=1000`; yan başına ToF tetiği
mock'ta modellenmez, `burst` komutuyla başlar).

```mermaid
flowchart TD
  A["Saver modu, ToF akışı (100 ms/yan)"] --> B{"Yan başına: ToF < 2.0 m<br/>ve yan silahlı mı?"}
  B -->|hayır| A
  B -->|evet| C["Burst başlar (~1 sn, kBurstDurationMs)<br/>FRAME flags: bit0 ilk kare, bit1 sol, bit2 sağ"]
  C --> D{"Uçuşta kare var mı?"}
  D -->|evet| E["Bekle: FRAME_DONE veya 1 sn zaman aşımı"]
  E --> D
  D -->|hayır| F["FRAME gönder (reason 0), en çok 1 kare uçuşta"]
  F --> G["Telefon: LatestFrameSlot -> analiz -> FRAME_DONE(seq)"]
  G --> H{"Burst süresi doldu mu?"}
  H -->|hayır| D
  H -->|evet| I["Burst biter, yan başına 3 sn bekleme (cooldown) başlar"]
  I --> J{"ToF > 2.5 m oldu mu?"}
  J -->|hayır| J
  J -->|evet| K["Yan yeniden silahlanır (histerezis)"]
  K --> A
```

Telefon tarafı (`FRAME_DONE`): kare geldiği anda `ackEnabled()` değerlendirilir ve kare başına kaydedilir; analiz
bittiğinde `WsFrameSource.acknowledge` yalnızca o karar `true` ise `sendFrameDone(seq)` çağırır. Full modda
gönderilmez; istek (CAPTURE_REQUEST) kareleri Saver/Home'da onaylanır. Kare yoğunluğunda
`ObstaclePipeline` yalnızca en yeni kareyi analiz eder, atılanlar da onaylanır
(`application/pipeline/obstacle_pipeline.dart`, `latest_frame_slot.dart`).

Not: SRS'te Saver tetiği için ayrıntılı sayı bulunamadı (SRS metni depoda yok). Uygulamadaki **mevcut
ürün yazılımı** (`embedded_esp32/src/config.h`) hâlâ v1 davranışındadır: tek eşik `kTriggerMm=2000`, kare arası en az
`kFrameMinIntervalMs=600`, onay zaman aşımı `kFrameAckTimeoutMs=1000`; 2.5 m yeniden silahlanma, yan başına 3 sn
bekleme ve zaman tabanlı burst yalnız protokol belgesinde (v2) tanımlıdır, ürün yazılımında henüz yok.
