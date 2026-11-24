# SDD diyagramları

Diyagramlar gerçek koddan ve `docs/device_protocol_v2.md`'den derlenmiştir; sınıf/dosya adları kodda vardır.
SRS metni depoda olmadığından SRS bölüm numaraları bilinmiyorsa "belirtilmedi" yazılmıştır (`docs/srs_v1_1_notes.md`).

| # | Dosya | Konu | İlgili SRS maddesi |
|---|---|---|---|
| 01 | `01_architecture.md` | Katmanlar ve bileşenler | belirtilmedi (genel mimari) |
| 02 | `02_device_connection_state_machine.md` | Bağlantı durum makinesi, rejoin | belirtilmedi (bağlantı gereksinimleri) |
| 03 | `03_protocol_v2_sequence.md` | Protokol v2 mesajları | UC-03 2a, P-02 (çerçeve süresi) |
| 04 | `04_saver_burst_flow.md` | Saver burst | belirtilmedi (Saver modu) |
| 05 | `05_sos_flow.md` | SOS akışı, SOS kartı | UC-02, 2a, 4a |
| 06 | `06_mode_management.md` | Mod yönetimi | belirtilmedi (güç modları, kritik pil) |
| 07 | `07_phone_detection_pipeline.md` | Phone algılama hattı; barkod önce, sonra OCR; opsiyonel ürün sorgusu | UC-03/UC-04 (nesne, metin, barkod) |
| 08 | `08_srs_vs_implementation.md` | SRS ile uygulama farkları (tablo) | `docs/srs_v1_1_notes.md` |
| 09 | `09_sdd_claims_verification.md` | SDD iddialarının kodla doğrulanması (DOĞRU / KISMEN / YANLIŞ) | SRS sayıları (ToF hızı, UC-03 eşikleri) |
| 10 | `10_class_facts.md` | Sınıf diyagramı gerçekleri: alanlar, portlar, varlıklar, ilişkiler | belirtilmedi (sınıf diyagramı) |
| 11 | `11_traceability.md` | İzlenebilirlik: UC → kod → test → belge; SRS gereksinim izlenebilirliği (PF/UI/P/SI/A) | tüm UC ve gereksinim ID'leri |
| - | `_run_report_42.md` | Prompt 42 çalışma raporu (**tarihsel**, güncellenmez) | - |

`presentation/pages` (9 ekran) ve `presentation/widgets` (19 dosya) için ayrı diyagram ya da sınıf özeti yoktur; ekran bazında eşleme `11_traceability.md` tablolarındadır, kaynak `mobile_app/lib/presentation/`.

## Nasıl görüntülenir

- VS Code: "Markdown Preview Mermaid Support" eklentisi ile önizleme.
- Tarayıcı: <https://mermaid.live> sitesine ```mermaid bloğunun içeriğini yapıştırın.
- GitHub `.md` dosyalarında Mermaid'i kendisi çizer.

**Render durumu:** `mmdc` (mermaid-cli) bu makinede kurulu değildi, kurulum yapılmadı; sözdizimi elle kontrol
edildi, **render doğrulanmadı**. PNG üretilmedi ve commit'e alınmadı.

## Kod ile uyum

| Diyagram | Dayandığı dosyalar |
|---|---|
| 01 | `mobile_app/lib/**` (başlıkta listelenen dosyalar), `android/.../NetworkJoiner.kt`, `EmergencyCaller.kt` |
| 02 | `data/device/device_signal_source.dart`, `websocket_client_link.dart`, `android_network_adapter.dart`, `domain/ports/device_ports.dart`, `NetworkJoiner.kt` |
| 03 | `docs/device_protocol_v2.md`, `data/device/device_protocol_v2.dart`, `ws_mode_port.dart`, `ws_device_ports.dart`, `application/capture/capture_frame.dart` |
| 04 | `docs/device_protocol_v2.md` §4, `data/device/ws_device_ports.dart`, `application/pipeline/obstacle_pipeline.dart`, `tools/mock_esp32/lib/scenario.dart`, `embedded_esp32/src/config.h` |
| 05 | `application/sos/sos_controller.dart`, `presentation/widgets/sos_status_card.dart`, `domain/ports/mode_ports.dart` |
| 06 | `domain/services/mode_controller.dart`, `domain/entities/operating_mode.dart`, `data/device/ws_mode_port.dart`, `application/mode/mode_observer.dart` |
| 07 | `application/pipeline/*`, `data/vision/policy_detector.dart`, `application/recognition/recognition_controller.dart`, `application/text/text_reading_controller.dart`, `application/product/*`, `data/product/*`, `data/ocr/*` |
| 08 | `application/capture/capture_frame.dart`, `embedded_esp32/src/config.h`, `docs/device_protocol_v2*.md`, `application/sos/sos_controller.dart`, `NetworkJoiner.kt` |
| 09 | Satır bazlı kanıtlar kendi tablosundadır (`09_sdd_claims_verification.md`, "Kanıt" sütunu) |
| 10 | `mobile_app/lib/**` (başlıklardaki dosya:satır), `data/db/app_database.dart` |
| 11 | `mobile_app/lib/**`, `mobile_app/test/**`, `docs/**` (yalnız dosya varlığı) |

## SRS ile farklı çıkan sayılar (özet)

- Çerçeve aktarım süresi: SRS 2 sn, nesne tanıma zaman aşımı 2 sn, metin okuma 4 sn (donanımda ölçülmedi).
- Full mod kare hızı: SRS 20 fps, protokol varsayılan 10, üst sınır 15.
- ToF hızı: SRS 15 Hz, protokol her yan için 100 ms.
- Saver: protokol v2 (2.0 m tetik, 2.5 m yeniden silahlanma, 3 sn bekleme, ~1 sn burst) mevcut ürün yazılımında henüz yok
  (`kTriggerMm=2000`, `kFrameMinIntervalMs=600`).
- SOS yineleme penceresi: ACK'ten sonra 3 sn (eski 30 sn "episode" kuralı kaldırıldı).
