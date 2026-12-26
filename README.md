# EyeCon — AI-Powered Smart Glasses for the Visually Impaired

> **Status:** Android MVP validated on a physical phone using a mock sensor infrastructure.
> ESP32-S3 firmware **compiled successfully (FreeRTOS architecture applied). Awaiting hardware validation.**

## Table of Contents

- [Project Overview](#project-overview)
- [System Architecture](#system-architecture)
- [Hardware & Networking](#hardware--networking)
- [Machine Learning & Vision Pipeline](#machine-learning--vision-pipeline)
- [Core Logic & Services](#core-logic--services)
- [Current Status](#current-status)
- [Getting Started](#getting-started)
- [Repository Structure](#repository-structure)
- [Known Limitations](#known-limitations)

## Project Overview

**EyeCon** is an assistive smart-glasses system that warns visually impaired users about
obstacles through **directional vibration** and **spoken Turkish announcements**. It is a
final-year project targeting a **3-month jury presentation**, with the goal of a fast, stable
and measurable MVP.

The design is **event-driven edge computing**: instead of streaming video continuously, the
glasses wake the camera only when a time-of-flight (ToF) sensor detects an obstacle closer than
**2 m**. The phone runs object detection locally on the received JPEG frame, fuses the result
with the ToF distance, and answers with haptic feedback and speech.

```
 Glasses (ESP32-S3)                          Phone (Flutter app)
 ┌──────────────────────┐   Wi-Fi hotspot    ┌────────────────────────────────────────┐
 │ 2x VL53L1X ToF       │  WebSocket (binary)│ WebSocket server                       │
 │ OV3660 camera        │ ─────────────────► │  ToF readings + JPEG frames            │
 │ 2x vibration motors  │                    │  → YOLO detection → sensor fusion      │
 │                      │ ◄───────────────── │  → haptic commands + TTS announcements │
 └──────────────────────┘   haptic commands  └────────────────────────────────────────┘
        ▲ local reflex haptics (< 50 cm), works even when Wi-Fi drops
```

## System Architecture

The mobile app follows **Flutter Clean Architecture** with strict dependency direction
**Presentation → Application → Domain ← Data**.

| Layer | Responsibility | Examples |
|---|---|---|
| **Presentation** | Screens and widgets, accessibility (`Semantics`) | `HomePage`, `DeveloperPanel` |
| **Application** | Orchestration and use cases | `AssistantController`, `ObstaclePipeline`, `ObstacleReporter`, `AnnouncementQueue`, `LatestFrameSlot` |
| **Domain** | Pure Dart business rules, entities and **ports** (interfaces) | `SensorFusionEvaluator`, `SpatialHapticDecider`, `ObstacleAnnouncementFormatter`, `ObjectDetectorPort`, `TtsPort` |
| **Data** | Adapters for the outside world | `VisionModelManager`, `WebSocketServer`, `DeviceLink`, `FlutterTtsEngine`, `ScenarioEngine` |

**Key engineering decisions**

- **Riverpod for Dependency Injection.** Every external dependency is a port; the composition
  root (`app/providers`) wires real or mock implementations by environment
  (`EYECON_ENV=mock|device`). Tests override providers with fakes.
- **Mock-driven, test-driven development.** A `ScenarioEngine` replays ToF readings and JPEG
  frames exactly like the ESP32 firmware (2 m trigger, one frame in flight, frame spacing), so
  the whole pipeline runs and is tested **without any hardware**. Business rules were written
  test-first; the suite has **100+ automated tests** (unit, widget and end-to-end).
- **Frame dropping, not queuing.** `LatestFrameSlot` is a single-slot mailbox: a newer frame
  replaces a pending one, stale frames are discarded, and every dropped frame is acknowledged
  so the glasses never stall.

## Hardware & Networking

| Component | Role |
|---|---|
| **Smartphone** | Processing hub. Opens a Wi-Fi **hotspot** and runs the **WebSocket server** (port `8765`, path `/ws`). |
| **Seeed XIAO ESP32-S3 Sense** | Microcontroller and **WebSocket client**; joins the hotspot and finds the server at the hotspot gateway IP. Manages camera, sensors and motors. |
| **2 × VL53L1X ToF** | **Left and right** distance measurement (~20 Hz each). Direction comes from which sensor fires; class and refined position come from vision. |
| **2 × vibration motors (DRV8833)** | **Directional haptic feedback**: an obstacle on the left vibrates the left motor, on the right the right motor, ahead both. |
| **Bone-conduction Bluetooth headset** | Audio output for spoken announcements (OS-level routing). |

Communication uses a compact **binary WebSocket protocol** (ToF readings and JPEG frames
upstream, haptic commands and frame acknowledgements downstream). Each frame carries the ToF
distances sampled at capture time, so no clock synchronization is needed.
See [`docs/device_protocol.md`](docs/device_protocol.md).

**Safety design:** when a sensor reads under 50 cm the firmware vibrates the matching motor
**locally**, without waiting for the phone, so protection continues if Wi-Fi drops.

The firmware enforces this with a **dual-task FreeRTOS architecture**:

| Task | Core / priority | Responsibility |
|---|---|---|
| `safety` | CPU1 / 3, fixed **10 ms** period | Reads both ToF sensors, evaluates the reflex, drives the motors, recovers failed sensors |
| `loop()` | CPU1 / 1 | Wi-Fi, WebSocket and camera capture/upload |

- **Isolation from the network.** Network libraries can block for several seconds on a weak or
  half-open link. Because sensing and the reflex live in their own high-priority task, obstacle
  detection and reflex vibration keep running on schedule even if Wi-Fi or the WebSocket stalls.
- **Minimal shared state.** The tasks share only the latest ToF readings (spinlock-protected) and a
  queue of haptic commands from the phone; the safety task never waits on either.
- **Reflex priority.** The proximity reflex always overrides phone haptic commands, which cannot
  mask it. When the connection drops, phone-driven vibration stops while the reflex keeps running.
- **Watchdog.** The safety task is subscribed to the ESP-IDF **Task Watchdog** (TWDT, backed by a
  hardware timer) with a **1 s** timeout: if it ever hangs, for example on an I2C lock-up, the
  device resets.
- **Sensor recovery.** A ToF sensor that reports an I2C error or stops delivering data for 500 ms
  is reset through its XSHUT pin and re-initialized, one sensor per attempt, so recovery stays
  well inside the watchdog window.

## Machine Learning & Vision Pipeline

- **Model:** Ultralytics **YOLO26n** (COCO, 80 classes) through the `ultralytics_yolo` plugin,
  **INT8-quantized TFLite**. Inference runs on the plugin's native thread; **CPU outperformed GPU**
  on the test device because of per-frame data-copy overhead.
- **Latency:** about **150–190 ms** per frame on a mid-range phone (Redmi Note 9).
- **Tailored confidence thresholds:** INT8 scores are compressed (highest score ≈ 0.69 versus
  ≈ 0.89 for the float model on the same scene, ratio ≈ 0.78), so detection and fusion
  thresholds were lowered accordingly (`0.20` detection, `0.25` fusion, `0.40` vision-only).
  They are provisional and need on-device calibration.
- **Dummy-frame warm-up:** after loading, the model is fed a black 640×480 JPEG so the one-time
  initialization cost is paid **while the system is idle** (≈ 430 ms measured at startup)
  instead of on the first real obstacle.
- **On-glasses capture stability:** the OV3660 is initialized at **SVGA**, so its JPEG buffers
  are large enough for SVGA requests (used by text reading), and immediately switched to **VGA**
  for obstacle frames. Resolution changes do not block; frames still in the queue at the old
  size (**stale frames**) are discarded by a size check before upload. The upload buffer is
  allocated once in PSRAM, keeping internal RAM free for the Wi-Fi stack.
- **Model tooling:** [`ai_vision_models/`](ai_vision_models) contains the export script
  (PyTorch → INT8 TFLite), a webcam test and a benchmark.

## Core Logic & Services

### Sensor Fusion Evaluator
Merges high-frequency ToF distances with lower-frequency YOLO classifications.

| Situation | Result |
|---|---|
| ToF close **and** a detection in that sensor's zone | **Fused** obstacle: class + distance + side |
| ToF close, nothing detected (glass, wall) | **ToF-only** obstacle ("engel") |
| Detection, but a reliable ToF reads clear | **Suppressed** (false-alarm filtering) |
| ToF invalid or stale | Falls back to **vision-only**, lower confidence |
| One object covering both sensor zones | Single **centered** obstacle |

Distance bands: **Danger** ≤ 0.5 m, **Warning** ≤ 1 m, **Info** ≤ 2 m. Warning and Info need 2 of
the last 3 readings (Danger is immediate), and hysteresis prevents flicker at band edges.

### Spatial Haptic Decider
Maps obstacles to directional vibration ("obstacle is on this side").

| Threat level | Haptic | Speech priority |
|---|---|---|
| **Danger** | Rapid pulses, full intensity | Critical |
| **Warning** | Double pulse, medium intensity | High |
| **Info** | None | Normal |

Left obstacle → left motor, right → right, center → both. Identical commands are not resent
until their duration expires.

### Announcement Queue
An intelligent Text-to-Speech manager (Turkish, `tr-TR`, slightly faster than default speech).

- **Priority interruption:** Danger announcements cut off the current speech; informational
  system messages are interruptible so the first obstacle warning never waits.
- **Cooldown:** the same obstacle is not repeated within 4 s unless its priority escalates.
- **Stale filtering:** messages waiting longer than 3 s are dropped.
- **Health check:** at startup the controller verifies the TTS engine and Turkish voice. If they
  are missing, the app keeps running **haptics-only** and shows a clear warning on screen.

### Live Vision Debugger
The home screen shows the **live camera preview** with the YOLO detections drawn on top: each box
carries the object name (in Turkish), confidence and a rough distance, colored by proximity
(red ≤ 1 m, orange ≤ 2 m, green beyond). Boxes use normalized coordinates and are drawn on a layer
the same size as the preview, so camera resolution and screen size do not matter. The app is
**locked to portrait**. Every captured frame is made upright *before* it reaches YOLO and ML Kit
(`jpeg_normalizer.dart`): capture orientation is locked to portrait, the EXIF orientation tag is read
(the YOLO plugin ignores EXIF), and the pixels are rotated and the tag removed when needed. Each of the
first frames logs a `[FRAME]` line (EXIF tag, sensor orientation, rotation applied, upright size).

Detection quality: only indoor-obstacle classes are announced (`microwave`, `oven`, ... are not), with per-class
thresholds and a 2-of-3-frames confirmation; everything is in `mobile_app/assets/config/detection_policy.json`.
Evidence, float-vs-INT8 numbers and the photo-evaluation procedure: [`docs/vision_evaluation.md`](docs/vision_evaluation.md).

### Text Reading (OCR)
A large **Metin Oku** button grabs the current frame (SVGA), runs on-device **ML Kit** text
recognition, shows the full text on screen and reads it through the `AnnouncementQueue` with
**critical** priority (spoken text is capped at 500 characters so a long text cannot block hazard
warnings for long; the full text stays on screen).

### Find My Item
A dropdown (person, chair, bottle, cup, phone, book, laptop, backpack, TV, couch) switches the
system into **search mode**: every other obstacle warning (haptics and speech) is suppressed and only
the searched class is reported — e.g. *"Aranan şişe sağda, 1 metre"* — with a dedicated, long
vibration. The item is reported whenever it is in view, regardless of the obstacle distance bands.

## Current Status

| Area | Status |
|---|---|
| Android MVP (mock infrastructure) | **Tested on a physical device** (Redmi Note 9, release mode) |
| Scenario engine, fusion, haptics, TTS queue, UI | Implemented and covered by automated tests |
| Run metrics (`[METRICS]` console log) | Implemented |
| Phone-only mode (camera, vibration, vision-based distance) | **Run on a device** (Redmi Note 9, release): orientation, OCR and speech work, inference p50 ~160 ms. Detection quality is still being tuned (see below) |
| Live Vision Debugger, Text Reading (OCR), Find My Item | OCR and the live preview were exercised on the device; Find My Item and the new items below are **implemented and unit/widget tested, not yet verified on a device** — see [`docs/phone_checklist.md`](docs/phone_checklist.md) |
| v2 modes (Home / Saver / Full + Low-Battery, Critical, Offline-Reflex overrides), mobile side | **Implemented against a local simulation** (`ModeController`, `LocalModePort`) and mock scenarios; covered by unit and end-to-end tests. Not yet connected to real glasses: the v2 WebSocket transport (SoftAP client, handshake) is not implemented, so `device` mode still speaks protocol v1 |
| Button actions (single = recognise, double = read text, triple = cycle mode) | Implemented and tested with mock `BUTTON_EVENT`s |
| SOS (`SosController`, `EmergencyCallPort`) | Implemented and tested with fakes. Android adapter (`ACTION_CALL` through `MainActivity`, falls back to the dialer without `CALL_PHONE`) and iOS adapter (`tel:`, system confirmation) **not yet run on a device**; the Kotlin channel is compiled only by the Android build |
| Android background reliability (foreground service, native `TelecomManager` call, spoken permission flow) | Implemented; Dart side covered by tests. The Kotlin (`EyeconForegroundService`, `EmergencyCaller`) is only exercised on a device: follow [`docs/manual_test_sos_background.md`](docs/manual_test_sos_background.md). Known limit: swiping the app out of recents ends Dart-side handling |
| Local SQLite (`UserSettings`, `Device`, `EventLog`, `RecognitionResult`) | Schema v2 (adds model profile, capture resolution, onboarding flag; migration v1 -> v2 tested), repositories for settings / device / event log / recognition results, secrets in Keystore/Keychain. Obstacle announcements, mode changes, buttons, battery and SOS are logged |
| Settings page (mode selector, speech rate, volume, haptic intensity, emergency contact, glasses pairing, re-run setup) | Implemented with Semantics labels and widget tests. The mode selector sends `MODE_SET` through the `ModePort` and does not update optimistically; contact "verification" is a format check plus an explicit confirmation dialog |
| Orientation (portrait lock, upright frames for YOLO and ML Kit) | Implemented and tested (`jpeg_normalizer`, `image_orientation`); `[FRAME]` logs show the EXIF tag / rotation applied. Cause found in the YOLO plugin source (it ignores EXIF); **confirm on the phone** |
| Detection accuracy: confidence tiers (named / "muhtemelen X" / generic "engel"), class allow/deny list, N-of-M smoothing, Danger bypass | Implemented; every threshold is in `mobile_app/assets/config/detection_policy.json` and covered by tests. PC evidence and the photo-evaluation procedure: [`docs/vision_evaluation.md`](docs/vision_evaluation.md). **Per-class thresholds still to be tuned with your photos** |
| Model profiles chosen by power mode (`fast` = calibrated yolo26n INT8 in Saver / low battery, `balanced` = yolo26n w8a32 in Home / Full, `accurate` = yolo26s w8a32 manual only, `eyecon89` = 89-class EyeCon try4 manual only, `eyecon89_try6` / `eyecon89_try7` = later trainings, manual only; on iOS each needs its own Core ML zip, see `docs/ios_build.md`), a **variant selector** for the `.tflite` files bundled in `assets/models/variants/` (name + size, no renaming), capture resolution, per-variant `confidenceScale` (off by default), in-app `[BENCH]` with a copyable summary row, all-models run (optionally reversed), same-frame `[COMPARE]` table, and a content-addressed model loader that logs asset/size/sha256/metadata (the plugin used to confuse same-named files) | Implemented in the developer panel; the active model is printed in `[BENCH]`, `[METRICS]` and `[DETECT]`. Exports come from Colab ([`ai_vision_models/COLAB.md`](ai_vision_models/COLAB.md)); the four `n`/`s` x `int8`/`w8a32` files build into the APK and are layout-compatible by test. **Phone numbers pending**; see [`docs/vision_evaluation.md`](docs/vision_evaluation.md) §6. Without glasses, the developer screen's **Telefon** source runs the active profile on the phone camera with boxes (release builds too, once developer mode is on); see [`docs/developer_screen.md`](docs/developer_screen.md) |
| Barcode / QR reading (double press: text first, barcode if none) | Implemented and tested with fakes (ML Kit adapter); **not run on a device** |
| `DeviceStatusController` (battery %, RSSI, link; spoken low < 15 % / critical < 5 % with hysteresis) and home-screen status card | Implemented; tested incl. the mock "Pil azalıyor" scenario. Needs real STATUS from firmware v2 |
| Home screen: "Son sonuç" + "Tekrar oku", "Son etkinlikler" from the event log | Implemented and widget tested |
| First-run onboarding (spoken permissions, battery-optimisation exemption, glasses pairing; runs once) | Implemented and tested; the Kotlin battery-optimisation intent is compiled by the Android build but **only exercised on a device** |
| ESP32-S3 firmware (PlatformIO, C++) | **Compiled successfully (FreeRTOS architecture applied).** Awaiting hardware validation. Still v1 (phone hotspot client); v2 firmware changes are planned in `docs/architecture_plan.md` |
| iPhone validation | **Planned** — the Core ML model path is not yet resolved |
| Real glasses end-to-end (`EYECON_ENV=device`) | App side (protocol v2 client, network port, single/double/triple press, SOS, status) is covered by `device_mode_e2e_test.dart` against a fake WebSocket; **firmware v2 not written, nothing run on hardware** |

**Measured on Redmi Note 9 (mock scenario, release build)**

| Metric | Value |
|---|---|
| Model load + warm-up | 428 ms |
| Inference p50 / p95 | 187.5 ms / 209.2 ms |
| Frame → report p50 / p95 | 187.7 ms / 209.5 ms |
| Trigger → announcement p50 | 195.7 ms |

The first announcement measured 847 ms because it queued behind the "assistant ready" message.
That is fixed (system messages are now interruptible) and awaits re-measurement.

## Getting Started

### Prerequisites

- Flutter **3.41+** (Dart `^3.11`) and the Android SDK
- A physical Android phone (the INT8 TFLite model is Android-ready)
- For firmware: [PlatformIO](https://platformio.org/)
- For model tooling: Python 3.9+

### Run modes (`EYECON_ENV`)

| Mode | Command | Sources |
|---|---|---|
| **`phone`** (default) | `flutter run --release` | Phone rear camera (1–2 fps), phone vibration, and a **vision-based distance estimate** derived from YOLO bounding boxes (no ToF sensors needed) |
| `mock` | `flutter run --release --dart-define=EYECON_ENV=mock` | Scripted scenarios replayed by the `ScenarioEngine` |
| `device` | `flutter run --release --dart-define=EYECON_ENV=device` | Real glasses over WebSocket |

```bash
cd mobile_app
flutter pub get
flutter test
flutter run --release
```

In **phone mode** hold the phone upright (portrait) and press **Başlat**; grant the
camera permission when asked. Distances are rough (pinhole model from typical object widths) and
the phone has no left/right motors: Danger and Warning only differ by vibration pattern.
In **mock mode** pick a scenario in the **Developer** panel. When a run ends, a `[METRICS]`
summary is printed to the console. **Release mode is required for realistic latency numbers.**

### Run against real glasses

```bash
flutter run --release --dart-define=EYECON_ENV=device
```

1. Turn on the phone's Wi-Fi hotspot.
2. Copy `embedded_esp32/src/secrets.example.h` to `secrets.h` and enter the hotspot name and password.
3. Flash the firmware:
   ```bash
   cd embedded_esp32
   pio run -t upload
   pio device monitor
   ```
4. Press **Başlat** in the app; the glasses connect to the phone's WebSocket server.

### Build a release APK

```bash
cd mobile_app
flutter build apk --release
```

## Repository Structure

```text
.
├── mobile_app/            # Flutter app (lib/{app,application,domain,data,presentation}, test/)
├── embedded_esp32/        # ESP32-S3 firmware (PlatformIO, C++)
├── ai_vision_models/      # Python: model export, webcam test, benchmark
└── docs/                  # Protocol specification
```

## Known Limitations

- **COCO classes only.** Hazards such as stairs, curbs and holes are not detected by vision;
  the ToF sensors still catch obstacles at the sensors' height.
- **Background execution** (phone in a pocket, screen off) needs a foreground service and has
  not been addressed yet.
- **Provisional thresholds.** Distance bands and confidence thresholds still need field calibration.
- **Out of MVP scope:** Voice commands and microphone input were removed to keep the MVP lean and
  will be re-added to the current architecture once the hardware is in place.
- **Search mode disables obstacle warnings by design.** Use it only when the surroundings are safe.

### Device link (protocol v2) status

The phone side of protocol v2 is implemented: `WebSocketClientLink` (HELLO version check, backoff reconnect, liveness, `requestId` capture, SOS_ACK), `DeviceNetworkPort` (Android `WifiNetworkSpecifier` + `bindProcessToNetwork`), the `Device` repository with the passphrase kept in the OS secure store, and pairing in Settings. `EYECON_ENV=device` uses them. Not yet verified: the Kotlin `NetworkJoiner` / secure-storage plugin build (no APK build was run after adding them), a real phone, and any firmware (it still speaks v1, so the app will report it as incompatible).
