# SDD-01 Mimari katmanlar ve ana bileşenler

Uygulama dört katmandır: `presentation` (ekranlar), `app/providers` (Riverpod bağlantısı), `application`
(denetleyiciler) ve `domain` (varlıklar, portlar, saf servisler); `data` portların gerçek/sahte uygulamalarını içerir.
Ortam (`AppEnvironment`: `phone`, `device`, `mock`; `mobile_app/lib/app/app_environment.dart`) hangi kaynağın
bağlanacağını seçer. Tüm yollar `mobile_app/lib/` altındadır.

```mermaid
flowchart TB
  subgraph PRES["presentation"]
    HomePage["HomePage<br/>pages/home_page.dart"]
    SettingsPage["SettingsPage<br/>pages/settings_page.dart"]
    SosStatusCard["SosStatusCard<br/>widgets/sos_status_card.dart"]
    DeviceStatusCard["DeviceStatusCard<br/>widgets/device_status_card.dart"]
    ModeSelector["ModeSelector<br/>widgets/mode_selector.dart"]
  end

  subgraph PROV["app/providers"]
    ModeProviders["mode_providers.dart<br/>sosStatusProvider, modePortProvider"]
    DeviceProviders["device_providers.dart<br/>signalSourceProvider, webSocketClientLinkProvider"]
    PipelineProviders["pipeline_providers.dart"]
    SpeechProviders["speech_providers.dart"]
  end

  subgraph APP["application"]
    AssistantController["AssistantController<br/>assistant/assistant_controller.dart"]
    SosController["SosController<br/>sos/sos_controller.dart"]
    ButtonActionController["ButtonActionController<br/>buttons/button_action_controller.dart"]
    ModeObserver["ModeObserver<br/>mode/mode_observer.dart"]
    DeviceStatusController["DeviceStatusController<br/>status/device_status_controller.dart"]
    ObstaclePipeline["ObstaclePipeline<br/>pipeline/obstacle_pipeline.dart"]
    RecognitionController["RecognitionController<br/>recognition/recognition_controller.dart"]
    TextReadingController["TextReadingController<br/>text/text_reading_controller.dart"]
    AnnouncementQueue["AnnouncementQueue<br/>speech/announcement_queue.dart"]
  end

  subgraph DOM["domain"]
    Ports["Portlar<br/>ports/device_ports.dart, mode_ports.dart,<br/>signal_source_port.dart, emergency_call_port.dart"]
    Services["Saf servisler<br/>services/mode_controller.dart,<br/>detection_policy.dart, sensor_fusion_evaluator.dart"]
  end

  subgraph DATA["data"]
    subgraph DEV["device modu kaynakları"]
      DeviceSignalSource["DeviceSignalSource<br/>device/device_signal_source.dart"]
      WebSocketClientLink["WebSocketClientLink<br/>device/websocket_client_link.dart"]
      WsModePort["WsModePort<br/>device/ws_mode_port.dart"]
      WsDeviceConnection["WsDeviceConnection / WsFrameSource / WsDeviceEvents<br/>device/ws_device_ports.dart"]
      AndroidNetworkAdapter["AndroidNetworkAdapter<br/>device/android_network_adapter.dart"]
    end
    subgraph PHN["phone modu kaynakları"]
      PhoneCameraAdapter["PhoneCameraAdapter<br/>phone/phone_camera_adapter.dart"]
      LocalDeviceConnection["LocalDeviceConnection<br/>phone/local_device_connection.dart"]
      LocalModePort["LocalModePort<br/>local/local_mode_port.dart"]
      NoDeviceEvents["NoDeviceEvents<br/>local/no_device_events.dart"]
    end
    subgraph MCK["mock modu"]
      MockSignalSource["MockSignalSource<br/>mocks/mock_signal_source.dart"]
      ScenarioEngine["ScenarioEngine<br/>mocks/scenario_engine.dart"]
    end
    Vision["PolicyDetector / VisionModelManager<br/>vision/policy_detector.dart, vision_model_manager.dart"]
    Ocr["MlKitTextReader / MlKitBarcodeReader<br/>ocr/"]
    Tts["FlutterTtsEngine<br/>speech/flutter_tts_engine.dart"]
    Db["SQLite depoları<br/>db/sqlite_repositories.dart"]
  end

  subgraph NAT["Android (Kotlin)"]
    NetworkJoiner["NetworkJoiner.kt"]
    EmergencyCaller["EmergencyCaller.kt"]
    ForegroundService["EyeconForegroundService.kt"]
  end

  HomePage --> ModeProviders
  SettingsPage --> ModeProviders
  SosStatusCard --> ModeProviders
  DeviceStatusCard --> DeviceStatusController
  ModeSelector --> Ports
  ModeProviders --> SosController
  DeviceProviders --> DeviceSignalSource
  PipelineProviders --> ObstaclePipeline
  AssistantController --> ObstaclePipeline
  ButtonActionController --> RecognitionController
  ButtonActionController --> TextReadingController
  SosController --> Ports
  ObstaclePipeline --> Ports
  ObstaclePipeline --> Services
  ModeObserver --> Ports
  DeviceStatusController --> Ports
  AnnouncementQueue --> Tts
  Ports -. device .-> WsDeviceConnection
  Ports -. device .-> WsModePort
  Ports -. phone .-> PhoneCameraAdapter
  Ports -. phone .-> LocalModePort
  Ports -. mock .-> MockSignalSource
  DeviceSignalSource --> WebSocketClientLink
  DeviceSignalSource --> AndroidNetworkAdapter
  WsDeviceConnection --> WebSocketClientLink
  WsModePort --> WebSocketClientLink
  AndroidNetworkAdapter --> NetworkJoiner
  SosController -. arama .-> EmergencyCaller
  ObstaclePipeline --> Vision
  RecognitionController --> Vision
  TextReadingController --> Ocr
  MockSignalSource --> ScenarioEngine
  LocalDeviceConnection --> PhoneCameraAdapter
  NetworkJoiner --- ForegroundService
```

Not: `EmergencyCaller.kt` Dart tarafında `emergency_call_adapters.dart` üzerinden çağrılır
(`data/phone/emergency_call_adapters.dart`). Çoklu ok yoğunluğunu azaltmak için yalnızca ana bağımlılıklar çizilmiştir.

Not (arka planda çalışma): oturum yaşam döngüsü `BackgroundServicePort` (domain) ile yönetilir; `AssistantController` Başlat'ta
`start()`, Durdur'da `stop()` çağırır, servis bilgisi yalnızca `data/phone/android_background_adapter.dart` ve
`EyeconForegroundService.kt` içindedir. Servis `connectedDevice` türündedir (SoftAP gözlük bağlantısı; Android 14 bu tür için
`FOREGROUND_SERVICE_CONNECTED_DEVICE` + ağ/Wi-Fi izinlerinden birini ister). Servis kısmi wake lock (30 dk sınır, 25 dk'da yenilenir)
ve Wi-Fi kilidi tutar; `onDestroy` ve `onTaskRemoved` bırakır. Native mantık JVM testiyle sınanmaz (projede Android unit test yok).

Not (hata dayanıklılığı): `domain/entities/failure.dart` yalnızca kaba bileşen/tür etiketlerini tanımlar. `FailureReporter`
(`application/resilience/`) kullanıcıya duyuru kuralının tek yeridir: bileşen başına 30 sn'de en çok bir anons, kullanılamayan
bileşen için tek anons ve kalıcı durum, kurtarılınca tek "tekrar çalışıyor" anonsu; yalnızca sabit Türkçe metinler, hata ayrıntısı
(stack trace, yol, barkod, SSID/parola) anons edilmez ve EventLog'a (`EventType.error`, yalnız bileşen+tür) yazılmaz.
`GlobalErrorHandler` `FlutterError.onError` ve `PlatformDispatcher.onError` için tek giriş noktasıdır (10 sn'de en çok 5 rapor).
Veritabanı açılamazsa bellek içi depolarla devam edilir (`bootstrapPersistence().degraded`); dosya silinmez/sıfırlanmaz.
Gözlükteki titreşim refleksi telefondan bağımsızdır; bu katman ona dokunmaz. Telefonda doğrulanmadı.
