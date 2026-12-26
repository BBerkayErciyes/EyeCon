# EyeCon

EyeCon is an assistive smart-glasses prototype for visually impaired people. A small ESP32-S3 board on the glasses measures distance, vibrates near obstacles and takes pictures. A Flutter app on the phone analyses the pictures on the device and speaks the result in Turkish or English.

EyeCon is the CNG 491 graduation project at METU Northern Cyprus Campus.

> **Prototype, not a safety device.** EyeCon can miss obstacles, misread labels and name objects wrongly. It does not replace a white cane, a guide dog or the user's own judgement.

## Contents

- [Key features](#key-features)
- [Architecture](#architecture)
- [Hardware](#hardware)
- [Tech stack](#tech-stack)
- [Repository structure](#repository-structure)
- [Getting started](#getting-started)
- [Testing](#testing)
- [Known limitations](#known-limitations)
- [Documentation](#documentation)
- [Team](#team)

## Key features

### Implemented

| Feature | What it does |
|---|---|
| Obstacle vibration | Two distance sensors drive two vibration motors, one pair per side. The motor starts below 2.0 m, gets stronger as the obstacle gets closer and stops above 2.5 m. This runs on the glasses and does not need the phone. |
| Spoken obstacle announcements | The app combines sensor distance (how far, which side) with object detection (what it is) and announces new or closer obstacles without constant repetition. |
| Object recognition | One button press. The app names what is in front of the camera and hedges uncertain results ("probably ..."). |
| Text and barcode reading | Two button presses. The app looks for a barcode first; if there is none, it reads the printed text. |
| SOS | Hold a button for 3 seconds. The app calls one verified emergency contact. Android places the call directly; iOS asks the user to confirm it on screen. |
| Product and allergen information | Optional and off by default. Looks a barcode up in Open Food Facts and warns about allergens in the user's profile. Missing data is reported as "not found", never as an assurance that a product is safe. |
| Power modes | Home, Saver and Full. Three button presses change the mode; it can also be set in the app. Full streams the camera continuously. |
| Overheating protection | The glasses lower the frame rate when the chip gets warm and switch the camera off when it gets hot. The app announces both. |
| Accessible interface | Screen-reader labels, large-text layouts, spoken first-run setup, Turkish and English. |
| Work without glasses | The app can use the phone's own camera, built-in mock signals or a simulated pair of glasses on a PC. |

Object detection, text recognition and barcode reading run on the phone. The optional product lookup sends the barcode number to Open Food Facts.

### Partly done or planned

| Item | Current state |
|---|---|
| Saver mode camera bursts triggered by an obstacle | Works in the app and the simulator. **Not** in the glasses firmware. |
| Battery level, low-battery and critical-battery behaviour | Handled by the app and the simulator. The firmware reports the battery as unknown. |
| Remembering the mode after a restart, switching Wi-Fi off when no phone is connected | Specified in the protocol. **Not** in the firmware. |
| EyeCon 89-class model (stairs, curb, pole, bollard, trash bin) | Trial models are bundled and can be selected by hand. They are never chosen automatically. |
| Voice commands | Android experiment, off by default (`EYECON_VOICE=true`). |
| Finding a chosen object | Logic and tests exist, but no screen in the app opens it. |
| Joining the glasses' Wi-Fi from the app on iOS | Not implemented. The user joins in iOS Settings. |

## Architecture

The glasses open their own Wi-Fi network and run a WebSocket server. The phone joins that network and connects as the client. Messages are binary and defined in [`docs/device_protocol_v2.md`](docs/device_protocol_v2.md).

```mermaid
flowchart LR
  subgraph G["Glasses (ESP32-S3)"]
    TOF["2x distance sensor"]
    BTN["2x button"]
    CAM["Camera"]
    REFLEX["Local obstacle reflex"]
    MOT["2x vibration motor"]
    SRV["Wi-Fi access point<br/>WebSocket server"]
    TOF --> REFLEX --> MOT
    TOF --> SRV
    BTN --> SRV
    CAM --> SRV
    SRV -->|vibration command| MOT
  end

  subgraph P["Phone (Flutter app)"]
    LINK["WebSocket client"]
    DET["Object detection<br/>YOLO26n"]
    FUS["Sensor fusion"]
    OCR["Barcode, then text<br/>ML Kit"]
    SOS["SOS controller"]
    SAY["Announcement queue"]
    HAP["Vibration decision"]
    LINK -->|camera frame| DET
    LINK -->|distance| FUS
    DET --> FUS
    FUS --> SAY
    FUS --> HAP
    LINK -->|frame after two presses| OCR --> SAY
    DET -->|result after one press| SAY
    LINK -->|SOS event| SOS
  end

  SRV -->|"distance, frames, buttons, status, SOS"| LINK
  HAP -->|vibration command| LINK
  LINK -->|"capture request, mode, frame rate, vibration, SOS reply"| SRV
  SAY --> VOICE["Text to speech"]
  SOS --> CALL["Phone call to the<br/>emergency contact"]
  OCR -.->|"barcode number, optional"| OFF["Open Food Facts"]
```

**Data flow for one press**

1. The glasses report the press to the phone.
2. The phone requests a picture and the glasses send back one JPEG frame.
3. The phone runs detection on that frame.
4. The app speaks the result and saves it to the recent results.

The obstacle reflex is separate from this path. It runs in its own firmware task and has priority over vibration commands from the phone, so a lost connection does not stop it.

**App layers.** The app follows Clean Architecture with Riverpod. Dependencies point inwards.

| Layer | Folder in `mobile_app/lib/` | Contents |
|---|---|---|
| Domain | `domain/` | Pure Dart: entities, rules and port interfaces. No Flutter imports. |
| Data | `data/` | Adapters: WebSocket, camera, models, ML Kit, speech, SQLite, mocks. |
| Application | `application/` | Controllers for the assistant, recognition, reading, SOS, modes and settings. |
| Presentation | `presentation/` | Screens and widgets. |
| Wiring | `app/` | Riverpod providers, navigation and theme. |

More diagrams: [`docs/sdd/`](docs/sdd/README.md).

## Hardware

| Part | Quantity | Notes |
|---|---|---|
| Seeed Studio XIAO ESP32-S3 Sense | 1 | 8 MB flash, 8 MB PSRAM. The camera on the tested board identifies as an OV3660. |
| VL53L1X distance sensor | 2 | One per side, on a shared I2C bus. |
| DRV8833-style dual motor driver | 1 | Drives both motors. |
| Coin vibration motor | 2 | One per side. |
| Push button | 2 | Both are mounted on the top and have the same function. |
| Android phone or iPhone | 1 | iPhone needs iOS 15.5 or later. |

### Pin table

These pins belong to the current firmware, [`glasses_v2_bridge`](embedded_esp32/hw_bench/glasses_v2_bridge/src/main.cpp). The older firmware in `embedded_esp32/src/` uses **different** motor pins.

| Signal | XIAO pin | GPIO | Position |
|---|---|---|---|
| I2C SDA, both sensors | D4 | 5 | |
| I2C SCL, both sensors | D5 | 6 | |
| Distance sensor A, XSHUT | D0 | 1 | Right |
| Distance sensor B, XSHUT | D1 | 2 | Left |
| Motor A, driver AIN1 (PWM) | D3 | 4 | Right |
| Motor B, driver BIN1 (PWM) | D8 | 7 | Left |
| Button 1, to GND | D10 | 9 | Top |
| Button 2, to GND | D9 | 8 | Top |

- Driver inputs AIN2 and BIN2 are wired to GND.
- The buttons use the internal pull-ups, so a pressed button reads LOW.
- The firmware gives the sensors the I2C addresses `0x30` and `0x31` at start-up.
- The camera uses the Sense board's own connector: XCLK 10, PCLK 13, VSYNC 38, HREF 47, SDA 40, SCL 39, D0 to D7 = 15, 17, 18, 16, 14, 12, 11, 48.

## Tech stack

| Area | Technology |
|---|---|
| Mobile app | Flutter, Dart `^3.11.0`, Riverpod, SQLite (`sqflite`), `flutter_secure_storage` |
| Object detection | YOLO26n through `ultralytics_yolo`: LiteRT (`.tflite`) on Android, Core ML on iOS |
| Text and barcodes | Google ML Kit |
| Speech | `flutter_tts` |
| Native Android code | Kotlin: Wi-Fi joining, foreground service, emergency call |
| Firmware | C++ on Arduino and FreeRTOS, built with PlatformIO (`espressif32@6.9.0`) |
| Link | WebSocket over the glasses' WPA2 Wi-Fi network, binary protocol v2 |
| Model tools | Python, Ultralytics |
| Mock glasses | Dart command-line program |

## Repository structure

```text
mobile_app/                      Flutter app
  lib/                           app, application, core, data, domain, presentation
  test/                          unit, widget and simulator integration tests
  assets/config/                 detection_policy.json: thresholds and model profiles
  assets/models/variants/        bundled .tflite models
embedded_esp32/
  hw_bench/glasses_v2_bridge/    CURRENT glasses firmware (protocol v2)
  hw_bench/                      sensor and motor bench, host scripts
  hw_bench/tof_motor_simple/     sensors and motors only, no Wi-Fi
  hw_selftest/                   board, memory and camera self-test
  tof_bench/                     distance sensor bring-up
  v2_softap_bench/               camera and Wi-Fi bench, no sensors or motors
  src/                           OLD protocol v1 firmware, not compatible with the app
ai_vision_models/                model export, comparison and evaluation scripts
tools/
  mock_esp32/                    simulated glasses for the PC
  model_eval/                    evaluates the app's models on labelled photos
  device_test/                   Android device-test and calibration helpers
  coverage_summary.py            test coverage summary
scripts/count_loc.py             lines-of-code report
docs/                            protocol, design, measurements, checklists
```

## Getting started

```bash
git clone https://github.com/BBerkayErciyes/EyeCon.git
cd EyeCon
```

Each block below starts from the repository root.

| To work on | You need |
|---|---|
| App | Flutter with Dart 3.11 or later (3.41.2 is used by the team) and Android Studio, or Xcode for iOS |
| Firmware | [PlatformIO Core](https://docs.platformio.org/en/latest/core/installation/index.html) and a USB cable |
| Mock glasses | Dart, which is included in Flutter |
| Model tools | Python 3 |

### Mobile app

```bash
cd mobile_app
flutter pub get
flutter run --dart-define=EYECON_ENV=phone
```

`EYECON_ENV` selects where the signals come from:

| Value | Source |
|---|---|
| `phone` (default) | The phone's camera and vibration. Distance is estimated from the picture. |
| `mock` | Built-in simulated signals. No glasses needed. |
| `device` | Real glasses, or the mock glasses below. |

Other `--dart-define` options:

| Option | Effect |
|---|---|
| `EYECON_SOS_DRY_RUN=true` | SOS runs without placing a call. |
| `EYECON_DEVICE_URI=ws://<host>:<port>/ws` | Connects to another address, such as the mock glasses. |
| `EYECON_NET=none` | Skips joining the glasses' Wi-Fi. |
| `EYECON_CONTACT=<address>` | Contact address that Open Food Facts requires. Product lookup stays off without it. Never commit it. |
| `EYECON_VOICE=true` | Turns on the Android voice command experiment. |

> **SOS warning.** `EYECON_SOS_DRY_RUN`, `EYECON_DEVICE_URI` and `EYECON_NET` are **ignored in release builds**. In a release build SOS uses the real calling path.

**iOS.** The Core ML models are not in the repository. Build them on a Mac and add them to the assets as described in [`docs/ios_build.md`](docs/ios_build.md). Join the glasses' Wi-Fi in iOS Settings before pressing Start.

### Glasses firmware

1. Create the local password file:

   ```bash
   cd embedded_esp32/hw_bench/glasses_v2_bridge
   cp src/bench_secrets.example.h src/bench_secrets.h
   ```

2. Set your own Wi-Fi password, 8 to 63 characters, in `src/bench_secrets.h`. Git ignores this file. With the placeholder password the glasses do not open their network.

3. Build, upload and watch the serial output:

   ```bash
   pio run
   pio run -t upload
   pio device monitor
   ```

4. In the app, run with `EYECON_ENV=device`, save the glasses' network name and password under Settings, then Glasses, and press Start on the home screen. Android joins the network from the app; on iOS join it in Settings first.

The `BENCH_AP_PASSWORD` in `bench_secrets.h` and the password saved in the app must match. The network name is not printed on the serial port; find it in the phone's Wi-Fi list. Its format is defined in the [protocol document](docs/device_protocol_v2.md).

### Mock glasses

The simulator speaks the same protocol as the glasses, so `device` mode can be developed without hardware.

```bash
cd tools/mock_esp32
dart pub get
dart run bin/mock_esp32.dart --port 8765 --scenario happy_path
```

It prints the addresses the app can use. In a second terminal:

```bash
cd mobile_app
flutter run --dart-define=EYECON_ENV=device --dart-define=EYECON_NET=none --dart-define=EYECON_DEVICE_URI=ws://<pc-ip>:8765/ws
```

From the Android emulator use `ws://10.0.2.2:8765/ws`. Type `help` in the simulator to list its commands. The 15 scenarios, including connection loss and SOS without a reply, are described in [`tools/mock_esp32/README.md`](tools/mock_esp32/README.md).

### Model tools

Evaluate the app's bundled models on labelled photos (Windows commands):

```bat
python -m venv .venv
.venv\Scripts\python -m pip install ultralytics ai-edge-litert
.venv\Scripts\python tools\model_eval\evaluate.py --labels tools\model_eval\sample\labels.csv --images mobile_app\assets\benchmark
```

Add `--check-only` to validate the label file without running a model. For your own photos, see [`tools/model_eval/README.md`](tools/model_eval/README.md).

| Task | Where |
|---|---|
| Export `.tflite` variants on Google Colab | [`ai_vision_models/COLAB.md`](ai_vision_models/COLAB.md) |
| Compare model variants | `ai_vision_models/scripts/compare_models.py` |
| Measure false positives per class | `ai_vision_models/scripts/evaluate_photos.py` |
| Export Core ML models for iOS | [`docs/ios_build.md`](docs/ios_build.md) |

The app reads its thresholds and model profiles from [`detection_policy.json`](mobile_app/assets/config/detection_policy.json).

| Profile | Model | Median inference time |
|---|---|---|
| `fast` | YOLO26n, INT8 | about 144 ms |
| `balanced` (default) | YOLO26n, INT8 weights | about 195 ms |
| `accurate` (manual) | YOLO26s, INT8 weights | about 415 ms |
| `eyecon89`, `eyecon89_try6`, `eyecon89_try7` (manual, trial) | YOLO26n, 89 classes | not measured |

Measured on 2026-11-26 on one Android 12 phone (Xiaomi M2003J15SC) with a single test image: [latency report](docs/latency_report_2026-11-26.md).

## Testing

```bash
cd mobile_app
flutter analyze
flutter test
flutter test --test-randomize-ordering-seed random
```

| What | Command | Run from |
|---|---|---|
| Mock glasses | `dart test` | `tools/mock_esp32` |
| Model scripts | `python -m unittest discover -s tests` | `ai_vision_models` |
| Model evaluation | `python -m unittest discover -s tools/model_eval/tests` | repository root |
| Calibration helper | `python -m unittest discover -s tools/device_test -p "test_*.py"` | repository root |
| Line counter | `python -m unittest discover -s scripts -p "test_*.py"` | repository root |
| Firmware button logic, on the PC | `g++ -std=c++17 -Wall -I ../src button_logic_test.cpp -o t && ./t` | `embedded_esp32/hw_bench/glasses_v2_bridge/test_host` |

- The app suite had 2908 passing tests on 2026-12-26 (commit `46077fb`), in normal and in random order.
- The last recorded line coverage of the app is 93.6 % (2026-11-18, commit `30b68d3`): [coverage report](docs/test_coverage_report.md).
- One model evaluation test (`test_loads_the_app_policy`) currently fails: it does not know the newer `eyecon89_try6` and `eyecon89_try7` profiles.
- App tests use fakes and the simulator. They do not run the real detection model, ML Kit, a phone call or the glasses. Manual checks are listed in [`docs/phone_checklist.md`](docs/phone_checklist.md) and [`docs/hardware_day_checklist.md`](docs/hardware_day_checklist.md).

There is no continuous integration; run the tests before opening a pull request. Branch and review rules are in [`docs/git_workflow.md`](docs/git_workflow.md).

## Known limitations

**Glasses**

- The firmware is a bench build. Battery measurement, sleep and Saver bursts are missing.
- Temperature limits are provisional and not calibrated against the surface that touches the skin: [thermal calibration](docs/thermal_calibration.md).
- Both motors stop at a chip temperature of 70 °C and stay off until the glasses restart.
- Both buttons work now. In an earlier bench test (2026-12-06) button 1 did not register, and the cause was not recorded: [bench report](docs/hardware_bench_2026-11-26.md).
- An I2C fault can block sensor reading for about 3 seconds. The firmware switches the motors off during that time, so there is no obstacle vibration.
- The firmware's obstacle thresholds differ from the values in the protocol document.

**Vision and distance**

- No measured model reaches the project target of under 100 ms per frame.
- The 89-class models were validated by the team on an image-level split, so their scores are probably optimistic. They have not been measured on a phone. The classes `sign`, `pothole` and `open_manhole` have no training data and are ignored.
- The licences of the 89-class training datasets have not been verified. Review them before any release: [vision evaluation](docs/vision_evaluation.md).
- Distance estimated from a picture is approximate and uncalibrated: [distance calibration](docs/distance_calibration.md).

**Phone and platforms**

- On iOS the app must stay in the foreground, SOS needs an on-screen confirmation and the Wi-Fi network is joined by hand.
- The repository records no test of a real SOS call.
- Android release builds are still signed with the debug key.
- Battery life, end-to-end warning delay and usability with visually impaired users have not been measured.

**Older documents.** Some files under `docs/` and the README in `embedded_esp32/` still describe protocol v1 or say that v2 firmware does not exist. The current firmware is `glasses_v2_bridge`.

## Documentation

| Topic | Document |
|---|---|
| Phone and glasses protocol v2 | [`docs/device_protocol_v2.md`](docs/device_protocol_v2.md) |
| Design diagrams and requirement tracing | [`docs/sdd/README.md`](docs/sdd/README.md) |
| Differences from the requirements document | [`docs/srs_v1_1_notes.md`](docs/srs_v1_1_notes.md) |
| Product and allergen lookup | [`docs/product_lookup_design.md`](docs/product_lookup_design.md) |
| Developer screen | [`docs/developer_screen.md`](docs/developer_screen.md) |
| Accessibility audit | [`docs/accessibility_audit.md`](docs/accessibility_audit.md) |
| SOS background test | [`docs/manual_test_sos_background.md`](docs/manual_test_sos_background.md) |

Many of these documents are in Turkish.

## Team

- Cem Ceren
- Yaren Barış
- Zeynep Ece Çelem
- Batuhan Berkay Erciyes

## Licence

This repository has no licence file. Third-party models, datasets, fonts and libraries keep their own licences.
