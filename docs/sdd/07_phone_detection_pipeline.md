# SDD-07 Phone mode algılama hattı

Phone modunda kare kaynağı telefon kamerasıdır (`PhoneCameraAdapter`,
`mobile_app/lib/data/phone/phone_camera_adapter.dart`); ToF yerine `VisionDistanceEstimator`
(`data/phone/vision_distance_estimator.dart`) mesafe tahmini verir. Device modunda aynı hat kareleri gözlükten
(`WsFrameSource`) alır. Sürekli engel hattı `ObstaclePipeline` (`application/pipeline/obstacle_pipeline.dart`);
kullanıcı isteğiyle tanıma/barkod/OCR hattı `RecognitionController` ve `TextReadingController` (önce barkod, sonra OCR; opsiyonel ürün sorgusu).

## Sürekli engel hattı

```mermaid
flowchart LR
  CAM["PhoneCameraAdapter<br/>data/phone/phone_camera_adapter.dart"] --> SLOT["LatestFrameSlot<br/>pipeline/latest_frame_slot.dart<br/>yalnız en yeni kare"]
  SLOT --> ARB["DetectorArbiter<br/>pipeline/detector_arbiter.dart<br/>tek çıkarım, kullanıcı yakalaması öncelikli"]
  ARB --> DET["PolicyDetector<br/>data/vision/policy_detector.dart<br/>(VisionModelManager modeli, DetectionPolicy eşikleri)"]
  DET --> FUS["SensorFusionEvaluator<br/>domain/services/sensor_fusion_evaluator.dart<br/>mesafe ve yön ToF/tahminden, sınıf YOLO'dan"]
  DS["Mesafe: ToF (device) veya VisionDistanceEstimator (phone)"] --> FUS
  FUS --> PIPE["ObstaclePipeline -> ObstacleReport<br/>sensor (refleks) ve vision raporları"]
  PIPE --> REP["ObstacleReporter<br/>pipeline/obstacle_reporter.dart"]
  REP --> HAP["SpatialHapticDecider -> HapticPort<br/>domain/services/spatial_haptic_decider.dart"]
  REP --> FMT["ObstacleAnnouncementFormatter + ObstacleAnnouncementPolicy<br/>domain/services/"]
  FMT --> Q["AnnouncementQueue -> FlutterTtsEngine<br/>speech/announcement_queue.dart"]
  REP --> LOG["EventLogger (EventType.obstacle)<br/>logging/event_logger.dart"]
  REP --> UI["HomePage 'Son analiz' kartı"]
```

## Kullanıcı isteğiyle tanıma, metin ve barkod

Tek "Metin Oku" düğmesi (ya da çift basış) vardır; ayrı bir barkod/metin modu yoktur. Aynı kare **önce barkod**, barkod yoksa OCR için kullanılır:
barkod bulunursa OCR hiç çalışmaz ve çevredeki yazı okunmaz (`text_reading_controller.dart:114-116`). Ürün bilgisi sorgusu **opsiyoneldir**:
ayar açık, iletişim adresi yapılandırılmış (varsayılan: proje adresi; `EYECON_CONTACT` isteğe bağlı) ve değer yalnız rakam (6-14 hane, QR değil) ise çalışır (`text_reading_controller.dart:127-135`).

```mermaid
flowchart TD
  BTN["BUTTON_EVENT (device) veya ekran düğmesi (phone)"] --> BAC["ButtonActionController<br/>buttons/button_action_controller.dart"]
  BAC -->|tek basış| REC["RecognitionController.recognise<br/>nesne tanıma"]
  BAC -->|çift basış / Metin Oku| TXT["TextReadingController.readText"]
  REC --> CAP["captureFrame (CAPTURE_REQUEST / kamera)<br/>zaman aşımı kAppCaptureTimeout = 2 sn"]
  TXT --> CAP
  CAP --> ARB2["DetectorArbiter.user"]
  ARB2 --> OBJ["PolicyDetector -> 'Muhtemelen X' özeti"]
  CAP --> BAR["MlKitBarcodeReader (ocr/mlkit_barcode_reader.dart)<br/>ÖNCE barkod"]
  BAR -->|barkod var| SAY["Barkod okunur (rakamlar tek tek); OCR ÇALIŞMAZ"]
  BAR -->|barkod yok / okuyucu hatası| OCR["MlKitTextReader (ocr/mlkit_text_reader.dart)"]
  SAY -->|ayar açık + yapılandırılmış + rakam| PL["ProductLookupController (opsiyonel)<br/>'Barkod okundu, ürün aranıyor.' -> tek ürün anonsu<br/>5 sn zaman aşımı: 'Ürün bilgisi alınamadı.'"]
  PL --> OFF["CachedProductInfo -> OpenFoodFactsAdapter<br/>(mock ortamında MockProductInfoPort)"]
  OBJ --> Q2["AnnouncementQueue -> TTS (ocr: anahtar öneki)"]
  OCR -->|metin / 'Metin bulunamadı.'| Q2
  SAY --> Q2
  PL --> Q2
  OBJ --> FEED["RecognitionFeed -> RecognitionRepository (SQLite)<br/>logging/recognition_feed.dart"]
  OCR --> FEED
  SAY --> FEED
  FEED --> LR["HomePage 'Son sonuç' kartı + Tekrar oku"]
```

Ürün kartı okunan metin kartının altındadır (ad, marka, alerjen, iz ve sabit uyarı; tek ekran okuyucu durağı). Sonuç metinleri hiçbir koşulda
"alerjen içermiyor" ya da "güvenli" demez (`domain/services/product_speech.dart`). Ayrıntı: `docs/product_lookup_design.md`.

Not: SRS'te çerçeve aktarım süresi 2 sn (`kSrsCaptureTarget`); uygulamada nesne tanıma yakalama zaman aşımı 2 sn (`kAppCaptureTimeout`, `capture_frame.dart:8`; `recognition_controller.dart` `frameTimeout` varsayılanı; metin okuma `kTextCaptureTimeout` = 4 sn). Güven eşikleri ve model profilleri
`domain/services/detection_policy.dart` içindedir ve profile göre değişir; bu belgede tek sayı verilmemiştir.
