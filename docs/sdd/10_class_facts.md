# SDD-10 Sınıf diyagramı gerçekleri

Aşağıdakiler koddan okunmuştur (dosya yolları `mobile_app/lib/` altındadır; satır numarası sınıfın başladığı yerdir). Üye listeleri `final` alanlar, durum alanları ve **kamuya açık** üyelerdir;
özel yardımcı metotlar (`_ad`) yalnız adı SDD'de gerekiyorsa anılır. "Kod adı" sütunu SDD adı kodla aynıysa boş bırakılmıştır. Bu belge sınıf **davranışını** anlatmaz;
oradaki sayısal iddialar `09_sdd_claims_verification.md`'dedir.

## 1. Denetleyiciler ve servisler

### ButtonActionController — `application/buttons/button_action_controller.dart:18`
- Özel alanlar: `_buttons: Stream<ButtonEvent>`, `_mode: ModePort`, `_onRecognise: Future<void> Function()`, `_onReadText: Future<void> Function()`, `_announcements: AnnouncementQueue`, `_logger: EventLogger?`, `_subscription: StreamSubscription<ButtonEvent>?`, `_running: Set<ButtonGesture>`.
- Kamuya açık: `ButtonActionController({...})` (adlandırılmış parametreli kurucu, `:29`), `void start()`, `Future<void> stop()`.
- Davranışı `_handle` / `_once` / `_say` özel metotlarında (tek → `_onRecognise`, çift → `_onReadText`, üçlü → `ModePort.cycle`).

### RecognitionController — `application/recognition/recognition_controller.dart:19`
- Sabit: `static const int maxSpokenGroups = 5`.
- Özel alanlar: `_frames: FrameSourcePort`, `_detector: ObjectDetectorPort`, `_announcements: AnnouncementQueue`, `_repository: RecognitionRepository?`, `_mode: ModePort?`, `_formatter: ObstacleAnnouncementFormatter`, `_clock: DateTime Function()`, `_keys: AnnouncementKeyFactory`, `_policy: DetectionPolicy`, `_busy: bool`. Genel alan: `frameTimeout: Duration` (varsayılan `kAppCaptureTimeout` = 2 sn).
- Kamuya açık: `bool get isBusy`, `Future<void> recognise({RecognitionTrigger trigger = ...})`.

### TextReadingController — `application/text/text_reading_controller.dart:100` (`extends Notifier<TextReadingState>`)
- Statik: `Duration frameTimeout`, `int maxSpokenCharacters = 500`, `Duration lookupTimeout = 5 s`, `Duration maxReadingTime = 120 s`, `String lookupPendingSpeech`, `String lookupTimeoutSpeech`; özel `_productBarcode: RegExp`.
- Durum tipi `TextReadingState` (`:67`): `phase: TextReadingPhase`, `text: String`, `message: String?`, `kind: RecognitionKind?`, `product: ProductInfoResult?`; `bool get isBusy`.
- Kamuya açık: `TextReadingState build()`, `Future<void> readText({RecognitionTrigger trigger = RecognitionTrigger.ui})`. Ayrıca `void cancelScan()` (`:139`; çalışan kılavuzlu taramayı iptal eder) ve `BarcodeScanPolicy` (`:36`). Özel alan listesi kılavuzlu tarama (`_guidedScan`, `:375`) eklenmeden önce çıkarılmıştı; yeniden doğrulanmadı.
- Bağımlılıkları kurucuyla değil `ref.read(...)` ile alır (Riverpod).

### SosController — `application/sos/sos_controller.dart:86`
- Özel alanlar: `_events: Stream<SosEvent>`, `_device: DeviceEventPort`, `_call: EmergencyCallPort`, `_settings: SettingsRepository`, `_announcements: AnnouncementQueue`, `_logger: EventLogger?`, `_mode: ModePort?`, `_clock`, `_connection: DeviceConnectionPort?`, `_keys`, `_subscription`, `_connectionSubscription`, `_inProgress: bool`, `_episodeOutcome: SosOutcome?`, `_ackSentAt: DateTime?`, `_connected: bool`, `_statuses: StreamController<SosStatus>`, `_status: SosStatus`. Genel alanlar: `duplicateAckWindow: Duration` (3 sn), `dryRun: bool`.
- Kamuya açık: `SosStatus get status`, `Stream<SosStatus> get statuses`, `void start()`, `Future<void> stop()`; sabit `static const String dryRunMessage`.

### ObstaclePipeline — `application/pipeline/obstacle_pipeline.dart:21`
- Özel alanlar: `_frames: FrameSourcePort`, `_sensors: DistanceSensorPort`, `_detector: ObjectDetectorPort`, `_evaluator: SensorFusionEvaluator`, `_clock`, `_reports: StreamController<ObstacleReport>`, `_failures: StreamController<PipelineFailure>`, `_latest: Map<TofSide, DistanceReading>`, abonelikler, durum bayrakları ve pencere sayaçları. Genel: `slot: LatestFrameSlot`, `processedFrames`, `failedFrames`, `detectorBusyFrames`, `onDemandSkipped: int`.
- Kamuya açık: `Stream<ObstacleReport> get reports`, `Stream<PipelineFailure> get failures`, `int get droppedFrames`, `void start()`, `Future<void> stop()`.

### AnnouncementQueue — `application/speech/announcement_queue.dart:18`
- Özel alanlar: `_tts: TtsPort`, `_clock`, `_pending: List<_Pending>`, `_accepted: Map<String, ({DateTime at, AnnouncementPriority priority})>`, `_started` / `_interrupted` / `_dropped` akış denetleyicileri, `_idle: Completer<void>?`, `_speakingPriority`, `_speaking: Announcement?`, `_speakingInterruptible` / `_speakingExclusive` / `_draining` / `_disposed: bool`, `_order: int`. Genel: `cooldown: Duration` (4 sn), `maxAge: Duration` (3 sn), `droppedStale`, `suppressedByCooldown: int`.
- Kamuya açık: `int get pendingCount`, `bool get isSpeaking`, `Stream<...> get started`, `Stream<Announcement> get interrupted`, `Stream<Announcement> get dropped`, `Future<void> get whenIdle`, `void enqueue(Announcement)`, `int dropPending(bool Function(Announcement) keep)`, `void resetCounters()`, `Future<void> clear()`, `Future<void> dispose()`.

### SensorFusionEvaluator — `domain/services/sensor_fusion_evaluator.dart:28`
- Özel alanlar: `_config: FusionConfig`, `_history: Map<TofSide, List<ThreatLevel>>`, `_emitted: Map<TofSide, ThreatLevel>`.
- Kamuya açık: `void reset()`, `List<FusedObstacle> evaluate({required DateTime now, DistanceReading? left, DistanceReading? right, List<Detection> detections = const []})`.

### SpatialHapticDecider — `domain/services/spatial_haptic_decider.dart:31`
- Özel alan: `_config: HapticConfig` (`:7`: `minLevel`, `warningPattern/Intensity/Duration`, `dangerPattern/Intensity/Duration`).
- Kamuya açık: `const SpatialHapticDecider({HapticConfig config})`, `List<HapticCommand> decide(List<FusedObstacle>)`.

### ModeController — `domain/services/mode_controller.dart:14` (**var**)
- Sabitler: `lowEnter = 15`, `lowExit = 18`, `criticalEnter = 5`, `criticalExit = 8`. Genel: `graceTimeout: Duration` (2 dk), `sosLinger: Duration` (30 sn).
- Özel alanlar: `_clock`, `_changes: StreamController<ModeState>`, `_user: OperatingMode`, `_battery: _BatteryLevel`, `_power: PowerState`, `_client: bool`, `_cause: ModeCause`, `_since: DateTime`, `_sosAckedAt: DateTime?`, `_state: ModeState`.
- Kamuya açık: `ModeState get state`, `Stream<ModeState> get changes`, `bool setUserMode(OperatingMode, {ModeCause cause})`, `OperatingMode? cycle()`, `void onBattery(int)`, `void onClientConnected()`, `void onClientLost()`, `bool onButtonPress()`, `void onSosAcked()`, `void tick()`, `Future<void> dispose()`.

### ModeObserver — `application/mode/mode_observer.dart:13`
- Özel alanlar: `_mode: ModePort`, `_announcements: AnnouncementQueue`, `_logger: EventLogger?`, `_settings: SettingsRepository?`, `_previous: ModeState?`, `_subscription`.
- Kamuya açık: `Future<void> start()`, `Future<void> stop()`.

### DetectionPolicy — `domain/services/detection_policy.dart:46`
- Salt okunur alanlar (hepsi `final`): `modelConfidence`, `overlayMinConfidence`, `mediumConfidence` (0,40), `highConfidence` (0,60), `genericMinConfidence`, `visionOnlyMinConfidence`: `double`; `mediumStyle: MediumStyle`; `dangerBypassMm`, `smoothingWindow`, `smoothingRequired`: `int`; `classHighConfidence: Map<String,double>`; `obstacleClasses`, `ignoredClasses: Set<String>`; `instantConfidence: double`; `defaultModelProfile: ModelProfile`; `modelProfiles: Map<ModelProfile, ModelProfileConfig>`; `powerModeProfiles: Map<String, ModelProfile>`; `confidenceScaleEnabled: bool`; `defaultConfidenceScale: double`; `confidenceScaleByModel: Map<String,double>`.
- Kamuya açık: `static const DetectionPolicy defaults`, `ModelProfile profileForMode(...)` (`:177`), `String modelPathFor(ModelProfile, {String? variantFile})`, `static String modelNameOf(String)`, `double confidenceScaleFor(String, {bool? enabled})`, `DetectionPolicy forProfile(ModelProfile)`, `String describe()`, `bool isObstacleClass(String)`, `double highFor(String)`, `FusionConfig toFusionConfig()`, `factory DetectionPolicy.fromJson(Map)`, `factory DetectionPolicy.fromJsonString(String)`.

## 2. Port arayüzleri

| Port | Dosya:satır | Üyeler |
|---|---|---|
| FrameSourcePort | `domain/ports/device_ports.dart:33` | `Stream<CameraFrame> get frames`, `Future<void> acknowledge(int sequence)`, `Future<int?> requestCapture(CaptureResolution)` |
| DistanceSensorPort | `domain/ports/device_ports.dart:29` | `Stream<DistanceReading> get readings` |
| HapticPort | `domain/ports/device_ports.dart:46` | `Future<void> send(HapticCommand)` |
| DeviceEventPort | `domain/ports/mode_ports.dart:34` | `Stream<ButtonEvent> get buttons`, `Stream<SosEvent> get sosEvents`, `Future<void> ackSos(SosOutcome)` |
| ModePort | `domain/ports/mode_ports.dart:7` | `ModeState get state`, `void start()`, `Future<void> stop()`, `Stream<ModeState> get states`, `Future<bool> setMode(OperatingMode)`, `Future<OperatingMode?> cycle()`, `Future<bool> wakeFromButton()`, `Future<void> sosAcknowledged()` |
| ObjectDetectorPort | `domain/ports/object_detector_port.dart:5` | `String get name`, `bool get isBusy`, `Future<void> initialize()`, `Future<DetectionResult?> detect(Uint8List jpegBytes)`, `Future<void> dispose()` |
| TextReaderPort | `domain/ports/text_reader_port.dart:3` | `Future<String> readText(Uint8List jpegBytes)`, `Future<void> dispose()` |
| BarcodeReaderPort | `domain/ports/barcode_reader_port.dart:13` | `Future<List<BarcodeResult>> read(Uint8List jpegBytes)`, `Future<void> dispose()` |
| TtsPort | `domain/ports/tts_port.dart:28` | `Stream<TtsEvent> get events` (varsayılan boş), `Future<void> speak(String)`, `Future<void> stop()`, `Future<TtsStatus> checkStatus()`, `Future<void> configure({required double rate, required double volume})` (varsayılan boş) |
| EmergencyCallPort | `domain/ports/emergency_call_port.dart:5` | `Future<bool> hasPermission()`, `Future<bool> prepare()`, `Future<SosOutcome> call(String number)` |

Ek (SDD'de görünmeyebilir): `ProductInfoPort` (`domain/ports/product_info_port.dart`), `DeviceConnectionPort`, `DeviceStatusPort`, `SettingsRepository`, `RecognitionRepository`, `EventLogRepository`, `DeviceRepository`.

## 3. Varlıklar (tüm alanlar)

| Sınıf (kod adı) | SQLite tablosu | Dosya:satır | Alanlar |
|---|---|---|---|
| DeviceRecord | `Device` | `domain/entities/device_record.dart:3` | `id: int?`, `hwId: String`, `ssid: String`, `pskKey: String?`, `firmware: String?`, `protoVersion: int?`, `pairedAt: DateTime`, `lastConnectedAt: DateTime?`, `lastBatteryPercent: int?` |
| UserSettings | `UserSettings` | `domain/entities/persistence.dart:5` | `ttsRate: double`, `ttsVolume: double`, `hapticIntensity: int`, `lastUserMode: OperatingMode`, `emergencyName: String`, `emergencyNumber: String`, `emergencyVerifiedAt: DateTime?`, `modelProfile: ModelProfile`, `modelProfileAuto: bool`, `capturePreset: CapturePreset`, `modelVariant: String?`, `onboardingDone: bool`, `highContrast: bool?`, `developerMode: bool`, `productLookupEnabled: bool`, `allergenProfile: List<String>`; `bool get hasVerifiedContact`; `copyWith`, `==`, `hashCode` |
| EventLogEntry | `EventLog` | `domain/entities/persistence.dart:179` | `id: int?`, `at: DateTime`, `type: EventType`, `severity: EventSeverity`, `payload: Map<String, Object?>` |
| RecognitionRecord | `RecognitionResult` | `domain/entities/persistence.dart:201` | `id: int?`, `at: DateTime`, `kind: RecognitionKind`, `trigger: RecognitionTrigger`, `mode: OperatingMode?`, `summary: String`, `payload: Map<String, Object?>`, `confidence: double?`, `tofLeftMm: int?`, `tofRightMm: int?`, `latencyMs: int?` |

Numaralandırmalar: `EventType {connect, disconnect, handshakeFail, modeChange, override, button, sos, battery, obstacle, barcode, error}` (`persistence.dart:163`), `EventSeverity {info, warning, critical}` (`:177`), `RecognitionKind {object, text, barcode}` (`:197`), `RecognitionTrigger {buttonSingle, buttonDouble, saver, full, ui}` (`:199`).

### Gerçek ilişkiler ve kardinaliteler (şemadan, `data/db/app_database.dart`)
- **UserSettings** tek satırlık **genel** ayardır (`id INTEGER PRIMARY KEY CHECK (id = 1)`, `:83`); cihaza bağlı değildir. Tabloda `active_device_id INTEGER` sütunu vardır (`:92`) ama **foreign key değildir ve kodun hiçbir yerinde okunmaz / yazılmaz** (`grep active_device_id`: yalnız DDL). Etkin gözlük `PairedDeviceStore.active()` ile `Device` tablosundan bulunur.
- **Device** → **EventLog**: `EventLog.device_id INTEGER REFERENCES Device(id)` (`:118`), isteğe bağlı (NULL olabilir): şema 0..1 cihaz → 0..* olay. **Gerçekte**: `SqliteEventLogRepository.add` bu sütunu hiç yazmaz (`data/db/sqlite_repositories.dart`, `insert('EventLog', {...})` yalnız `ts`, `type`, `severity`, `payload`); satırların `device_id`'si hep NULL'dur.
- **Device** → **RecognitionResult**: `RecognitionResult.device_id INTEGER REFERENCES Device(id)` (`:129`), isteğe bağlı. Aynı şekilde depo bu sütunu yazmaz (`sqlite_repositories.dart`); `RecognitionRecord`'da `deviceId` alanı da yoktur.
- `Device.hw_id` benzersizdir (`UNIQUE`); parola tabloda yoktur, `psk_key` güvenli depodaki girdinin anahtarıdır (`device_psk:<ssid>`, `application/device/paired_device_store.dart:26`).
- Yeni tablo `ProductCache(barcode PK, json, found, stored_at)` (şema v7): diğer tablolarla ilişkisi yoktur.
- Sonuç: SDD'de "UserSettings her cihaza aittir" ya da "olaylar cihaza bağlıdır" yazılıyorsa **şemada isteğe bağlı, kodda fiilen kullanılmayan** ilişkiler olarak düzeltilmelidir.

## 4. Kod adı / SDD adı farkları
| SDD / kavram | Kod |
|---|---|
| RecognitionResult (tablo) | sınıf `RecognitionRecord` |
| EventLog (tablo) | sınıf `EventLogEntry` |
| Device (tablo) | sınıf `DeviceRecord` |
| "ModeController (varsa)" | `ModeController` (domain, durum makinesi) **ve** `ModeObserver` (uygulama, anons/kayıt) **ve** port `ModePort` (`WsModePort`, `LocalModePort` uygular) |
| TextReadingController | Riverpod `Notifier<TextReadingState>`; kurucusuz, bağımlılıklar `ref` ile |

## 5. Sınıf diyagramında olması gereken, eksik olabilecek sınıflar (en çok 5)
1. **WebSocketClientLink** (`data/device/websocket_client_link.dart:30`): gözlükle tüm protokol, el sıkışma, canlılık ve yeniden bağlanma burada; diyagramdaki birçok portun (`FrameSourcePort`, `DeviceEventPort`, `ModePort`) arkasındaki tek nesne.
2. **DeviceSignalSource** (`data/device/device_signal_source.dart:42`): ağa katılma, 3 deneme, 15 sn kayıp ve yeniden katılma kuralı (SDD madde 10).
3. **AssistantController** (`application/assistant/assistant_controller.dart:30`): başlat / durdur, bağlantı anonsları ve boru hattının sahibi.
4. **ObstacleReporter** (`application/pipeline/obstacle_reporter.dart:32`): raporları anons, titreşim ve EventLog'a çevirir (SpatialHapticDecider'ı kullanan sınıf).
5. **ProductLookupController** (`application/product/product_lookup_controller.dart:10`) ve `OpenFoodFactsAdapter` (`data/product/open_food_facts_adapter.dart`): opsiyonel ürün bilgisi akışı; ayrıca `DetectorArbiter` (`application/pipeline/detector_arbiter.dart:16`) kullanıcı yakalaması ile akış arasındaki tek çıkarım kuralı için anılmaya değer.
