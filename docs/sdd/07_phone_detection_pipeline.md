# SDD-07 Phone mode algılama hattı

Phone modunda kare kaynağı telefon kamerasıdır (`PhoneCameraAdapter`,
`mobile_app/lib/data/phone/phone_camera_adapter.dart`); ToF yerine `VisionDistanceEstimator`
(`data/phone/vision_distance_estimator.dart`) mesafe tahmini verir. Device modunda aynı hat kareleri gözlükten
(`WsFrameSource`) alır. Sürekli engel hattı `ObstaclePipeline` (`application/pipeline/obstacle_pipeline.dart`);
kullanıcı isteğiyle tanıma/OCR/barkod hattı `RecognitionController` ve `TextReadingController`.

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

```mermaid
flowchart TD
  BTN["BUTTON_EVENT (device) veya ekran düğmesi (phone)"] --> BAC["ButtonActionController<br/>buttons/button_action_controller.dart"]
  BAC -->|tek basış| REC["RecognitionController.recognise<br/>nesne tanıma"]
  BAC -->|çift basış / Metin Oku| TXT["TextReadingController.readText"]
  REC --> CAP["captureFrame (CAPTURE_REQUEST / kamera)<br/>zaman aşımı 4 sn"]
  TXT --> CAP
  CAP --> ARB2["DetectorArbiter.user"]
  ARB2 --> OBJ["PolicyDetector -> 'Muhtemelen X' özeti"]
  CAP --> OCR["MlKitTextReader (ocr/mlkit_text_reader.dart)"]
  OCR -->|metin yok| BAR["MlKitBarcodeReader (ocr/mlkit_barcode_reader.dart)"]
  OBJ --> Q2["AnnouncementQueue -> TTS"]
  OCR -->|metin| Q2
  BAR -->|barkod| Q2
  OBJ --> FEED["RecognitionFeed -> RecognitionRepository (SQLite)<br/>logging/recognition_feed.dart"]
  OCR --> FEED
  BAR --> FEED
  FEED --> LR["HomePage 'Son sonuç' kartı + Tekrar oku"]
```

Not: SRS'te çerçeve aktarım süresi 2 sn; uygulamada yakalama zaman aşımı 4 sn (`recognition_controller.dart`
`frameTimeout`, `text_reading_controller.dart` `frameTimeout`). Güven eşikleri ve model profilleri
`domain/services/detection_policy.dart` içindedir ve profile göre değişir; bu belgede tek sayı verilmemiştir.
