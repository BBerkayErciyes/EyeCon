# EyeCon v2 Architecture Plan

Wire details: `device_protocol_v2.md`. Keeps the existing Clean Architecture (domain → ports → data adapters, Riverpod
wiring in `app/providers`) and the mock-first environments (`phone` / `mock` / `device`).

## 0. Implementation status

The **phone app side of v2 is implemented and tested against fakes**; the **firmware is still v1** and nothing has been
run on real hardware yet. Sections 1–10 below are the original plan; where they differ from the code, this section wins.

### Implemented (app, `mobile_app/`)

| Area | What exists | Plan step |
|---|---|---|
| Protocol v2 client | `DeviceProtocolV2` codec (shared vectors in `protocol_vectors.json`), `HandshakePolicy`, `WebSocketClientLink`: HELLO / HELLO_ACK version check (mismatch → close `4001`, no retry), liveness timeout, back-off reconnect, `requestId` capture, `SOS_ACK` kept and re-sent after reconnect | 1, 2, 4 |
| Device ports | `Ws*` adapters (`WsFrameSource` with Saver FRAME_DONE / none in Full, `WsHapticDriver`, `WsDeviceEvents`, `WsDeviceStatus`, `WsModePort` mirroring `MODE_STATE`) wired by `EYECON_ENV=device` | 3, 5, 6 |
| Network port | `DeviceNetworkPort` + `AndroidNetworkAdapter` / `NetworkJoiner.kt` (option A: `WifiNetworkSpecifier` + `bindProcessToNetwork`); other platforms use a pass-through | 12 (Android) |
| Device repository | `DeviceRepository` (SQLite + in-memory), `PairedDeviceStore` (SSID in SQLite, passphrase in `flutter_secure_storage`), pairing UI in Settings, `DeviceSignalSource` (join with retry → link start → record firmware/protocol/battery) | 7, 13 |
| Controllers | `ModeObserver` (announce, log, persist `lastUserMode`, restore after `cause=boot`), `ButtonActionController`, `RecognitionController`, `SosController` (dedupe, `SOS_ACK`), `AssistantController` announces connect / loss / **protocol mismatch** | 6, 8–10 |
| Foreground service + SOS | `EyeconForegroundService` (`connectedDevice`) started on Başlat, spoken permission flow, native `TelecomManager.placeCall`; manual procedure in `manual_test_sos_background.md` | R14 |
| Persistence | SQLite via `sqflite` (**not drift**): settings, event log, recognitions, device | 7, 8 |
| Status / activity (step 11, 13) | `DeviceStatusController` (battery, RSSI, link; hysteretic spoken Low < 15 % / Critical < 5 %), `DeviceStatusCard`, "Son sonuç" and "Son etkinlikler" on the home screen (`RecentActivityController`, `RecognitionFeed`), mode selector in Settings (`MODE_SET` through `ModePort`) | 11, 13 |
| Barcode (step 9) | `BarcodeReaderPort` + ML Kit adapter; double press reads text, then barcode on the same frame (UC-04); same "hold obstacle announcements while reading" rule | 9 |
| Onboarding (step 13) | Spoken first-run setup: camera/notification permissions, battery-optimisation exemption, glasses pairing; stored once (`UserSettings.onboardingDone`, schema v2) | 13 |
| Vision quality (not in the original plan) | Portrait lock + upright frames; `DetectionPolicy` (confidence tiers, allow/deny list, smoothing, Danger bypass) in `assets/config/detection_policy.json`; model profiles `fast`/`balanced`/`accurate` (chosen by power mode: Saver and low battery `fast`, Home/Full `balanced`, `accurate` manual only; latched at Start), capture preset and `[BENCH]` in the developer panel; Colab export + comparison scripts in `ai_vision_models/` | – |
| Tests | 660+ tests incl. `device_mode_e2e_test.dart` (fake WebSocket + fake network: connect, HELLO, mode change, button, SOS + SOS_ACK, version mismatch) and the boot-restore cases in `mode_observer_test.dart`. `flutter analyze` clean, `flutter build apk --debug` succeeds | – |

Deviations from the plan: `DeviceTransport` / `LoopbackTransport` / `FakeFirmware` were not built — `WebSocketClientLink` takes a
`WsConnector`, and tests drive it with `FakeWsChannel` (`test/fakes/fake_ws.dart`). `ConnectionSupervisor` is folded into
`DeviceSignalSource` + `AssistantController`.

### Still missing

| Area | Gap | Plan step |
|---|---|---|
| **Firmware v2** | `embedded_esp32/` still speaks v1 (phone hotspot, ESP32 as WS client): SoftAP + WS server, protocol v2 codec, `ModeManager`, button gestures, battery/overrides, camera task, Offline-Reflex, Critical + SOS window. Not started | F1–F9 |
| **Real-device checks** | S1 spike never run: join prompt, drop/rejoin, `bindProcessToNetwork` effect on mobile data, voice call while bound. Also unverified on hardware: foreground service surviving screen-off and OEM task killers (`manual_test_sos_background.md`), real SOS call, TTS/haptics, TalkBack. Swiping the app from recents still kills the Flutter engine (R14) | S1, 12, E1 |
| iOS | No `NEHotspotConfiguration` adapter (user joins the Wi-Fi in Settings); background limits (R2) unaddressed; the battery-optimisation step is Android only | 12 |
| Phone verification | Everything in [`phone_checklist.md`](phone_checklist.md): orientation logs, tiered announcements with the real model, barcode, onboarding, battery-optimisation intent, `[BENCH]` numbers for `fast`/`balanced`/resolutions | – |
| Model data | FP16/FP32/`s` INT8 TFLite exports (Colab) and the photo-set evaluation to set `classHighConfidence` | – |
| Docs | Replace `device_protocol.md` (v1) with v2 and update both READMEs once firmware matches | E2 |
| End to end | Hardware checklist run (modes, buttons, SOS normal + Critical, battery, 2-minute offline, version mismatch) | E1 |

## 1. What changes

| Area | Today | v2 |
|---|---|---|
| Network | Phone hotspot, phone WS server, ESP32 client | ESP32 SoftAP `192.168.4.1`, ESP32 WS server, phone client |
| Modes | One behaviour: ToF < 2 m → frame | Home / Saver / Full + automatic overrides |
| Input | None | 2 buttons: single / double / triple / 3 s hold |
| Battery | `255` = unknown | ADC (or fuel gauge) → STATUS, overrides |
| Persistence | None | SQLite: UserSettings, Device, EventLog, RecognitionResult |
| Emergency | None | SOS → phone calls one verified contact |

## 2. Mode state machine

### 2.1 Ownership

| Concern | Owner | Why |
|---|---|---|
| Effective mode, overrides, ToF trigger/hysteresis, cooldown, offline timer | **Firmware** (`ModeManager`) | Must work with no phone, no Wi-Fi, a blocked app |
| User-selected mode (the *intent*) | Firmware holds the live value; **phone persists** it (`UserSettings.lastUserMode`) and restores it only after a firmware reboot (`cause=boot`) | Firmware RAM is lost on reboot; phone must not overwrite offline button changes |
| Announcements, logging, inference, SOS call | **Phone** | Needs TTS, DB, ML, telephony |

The phone never computes the effective mode; it mirrors `MODE_STATE`. No optimistic UI.

### 2.2 Layers

Three independent layers; the effective behaviour is a function of all three.

| Layer | Values | Owner / notes |
|---|---|---|
| `userMode` | Home, Saver, Full | The user's intent. Kept in RAM through AP-off and light sleep, so it is **restored** on wake |
| Battery override | none, Low (<15 %), Critical (<5 %) | Hysteresis (proposal): Low in <15 / out ≥18, Critical in <5 / out ≥8 |
| Power state | **Active** (AP on, client connected), **Grace** (AP on, no client, ≤2 min), **OfflineReflex** (AP off, light sleep), **CriticalStandby** (AP off, light sleep), **SosWindow** (AP on, SOS only) | Firmware only |

Effective behaviour:

| Power state | Battery | Behaviour |
|---|---|---|
| Active | none | `userMode` |
| Active | Low | `min(userMode, Saver)` (Full is capped to Saver; `userMode` is kept and takes effect again when battery ≥18 %) |
| Grace | none / Low | AP on, waiting for the phone; camera idle; reflex on |
| OfflineReflex | none / Low | AP **off**, camera off, light sleep between ToF readings; **obstacle reflex only** |
| CriticalStandby | Critical | Same as OfflineReflex but entered **immediately** (no 2-min wait). Only the obstacle warning remains |
| SosWindow | Critical | Entered by a button press. AP on; only SOS traffic (+ TOF/STATUS/MODE_STATE/HAPTIC). Camera off; `MODE_SET` and `CAPTURE_REQUEST` ignored |

```mermaid
stateDiagram-v2
    [*] --> Grace: boot
    Grace --> Active: client handshake done
    Active --> Grace: client lost
    Grace --> OfflineReflex: 2 min without client
    OfflineReflex --> Grace: any button press (AP on, userMode kept)
    Grace --> CriticalStandby: battery < 5 %
    Active --> CriticalStandby: battery < 5 %
    OfflineReflex --> CriticalStandby: battery < 5 %
    CriticalStandby --> SosWindow: any button press
    SosWindow --> CriticalStandby: SOS acked + 30 s, or 2 min without client
    CriticalStandby --> Grace: battery >= 8 % (e.g. charging)
```

Inside **Active** the user mode cycles independently of the power state:

```mermaid
stateDiagram-v2
    direction LR
    Home --> Saver: triple / MODE_SET
    Saver --> Full: triple / MODE_SET [battery override none]
    Full --> Home: triple / MODE_SET
    Saver --> Home: MODE_SET
    Full --> Saver: MODE_SET
```

### 2.3 Transitions and guards

| # | From → To | Trigger | Guard | Effects |
|---|---|---|---|---|
| T1 | Home→Saver | triple press, or MODE_SET(1) | override ≠ Critical | MODE_STATE; confirm haptic; arm per-side triggers (OFF) |
| T2 | Saver→Full | triple, or MODE_SET(2) | override none (else stays Saver, error haptic) | start camera task; STREAM_STATE |
| T3 | Full→Home | triple, or MODE_SET(0) | – | stop stream; camera standby |
| T4 | Active: Low battery | battery <15 % | – | `override=1`, effective capped to Saver; `userMode` unchanged |
| T5 | any→CriticalStandby | battery <5 % | – | `override=2`; **stop SoftAP at once**, close client, camera off; keep ToF + reflex; enter light sleep (§3.1); the phone sees a plain disconnect |
| T6 | Active→Grace | WS closed / 2 missed pongs | – | clear in-flight frame, stop phone haptics (reflex stays), start 2-min timer |
| T7 | Grace→OfflineReflex | timer expired | no client | **entry:** stop SoftAP, camera off, enable GPIO wake on both buttons, safety task uses light sleep between readings |
| T8 | OfflineReflex→Grace | either button pressed (wake) | – | **exit:** leave sleep loop, SoftAP on, restart 2-min timer, effective = retained `userMode` (capped by battery). The waking press is consumed (not a single/double/triple); if it continues to 3 s, SOS still fires |
| T9 | CriticalStandby→SosWindow | either button pressed (wake) | – | SoftAP on; camera stays off; SOS hold detection continues; SOS_EVENT retransmitted until SOS_ACK |
| T10 | SosWindow→CriticalStandby | SOS_ACK + 30 s, or 2 min without client | – | stop SoftAP, back to light sleep |
| T11 | CriticalStandby→Grace | battery ≥8 % | – | SoftAP on; `userMode` restored |
| T12 | Saver, per side: trigger OFF→ON | that side's fresh valid ToF <2.0 m | handshake done, camera ready, side cooldown elapsed | start a burst (T14) |
| T13 | Saver, per side: trigger ON→OFF | ToF >2.5 m or no valid reading | – | re-arm that side |
| T14 | Saver burst | burst start | – | send frames for ~1 s (`kBurstDurationMs`), ack-paced (≤1 in flight); at burst end start a **3 s cooldown for every side that was ON** |
| T15 | Saver: side still ON after its cooldown | – | – | next burst |

Notes:
- Each ToF side has its own trigger state (2.0 m on / 2.5 m off) and its own 3 s cooldown. A burst started for one side does not wait for the other side's cooldown; both ToF values travel in each FRAME anyway.
- Triple press cycles Home→Saver→Full→Home over the **allowed** modes only (Full is skipped under Low battery).
- Single / double press: if no client or handshake incomplete → error haptic; otherwise BUTTON_EVENT and the phone acts. In Critical states only the SOS hold is meaningful.
- Single-press latency includes the multi-tap window (proposal 400 ms), see R9.

## 3. Firmware task layout

Current: `safety` (CPU1, prio 3, 10 ms, TWDT 1 s) + `loop()` (CPU1, prio 1: Wi-Fi client, WS, camera).
Wi-Fi/lwIP run on CPU0 and are not touched.

| Task | Core / prio | Owns | Change |
|---|---|---|---|
| `safety` | 1 / 3, 10 ms | ToF, reflex, motors, **button debounce + gesture detection + 3 s hold** | + buttons only. Emits `UiEvent` into a queue (non-blocking `xQueueSend(0)`); no network, camera or heap allocation. In OfflineReflex / CriticalStandby it sleeps between ToF readings (§3.1) |
| `net` (`loop()`) | 1 / 1 | SoftAP, `WebSocketsServer`, message dispatch, `ModeManager` tick, STATUS, battery sampling, Saver burst logic, **all socket writes** | SoftAP + server instead of station + client; consumes `UiEvent` queue |
| `camera` (new) | 1 / 2 | `esp_camera_fb_get`, resolution switches | Fills a PSRAM single-slot mailbox (newest wins). Never touches the socket (WS lib is not thread-safe). Idle in Home/Critical |

Rules that stay: ToF/motors only from `safety`; only `latest` (spinlock), `hapticQueue`, plus the new `uiEventQueue` and `frameMailbox` cross tasks. Reflex has absolute priority over modes. `kWdtTimeoutS` stays 1 s.

New / changed modules (all new logic Arduino-independent where possible, C++11):

| Module | Content |
|---|---|
| `mode_manager.{h,cpp}` | Pure state machine (§2), injectable clock; host-testable |
| `button_gestures.{h,cpp}` | Pure debounce/multi-tap/hold detector; host-testable |
| `soft_ap.{h,cpp}` | `WiFi.softAP`, idle timer, on/off, client count |
| `standby.{h,cpp}` | Enter/exit OfflineReflex and CriticalStandby: GPIO wake setup, light-sleep helper used by the safety task |
| `link.{h,cpp}` | Becomes a server link (`WebSocketsServer`), handshake gate |
| `battery.{h,cpp}` | Oversampled ADC1 read → % (LiPo curve, median filter), charging flag if available |
| `frame_mailbox.{h,cpp}` | Single-slot newest-wins buffer (PSRAM) |
| `protocol.*` | v2 encode/decode |
| `config.h` | New constants: `kTriggerOffMm=2500`, `kSaverCooldownMs=3000` (per side), `kBurstDurationMs=1000`, `kApIdleOffMs=120000`, battery thresholds, button timings, AP SSID prefix/channel; `secrets.h` now holds the **AP password** |

### 3.1 Standby (light sleep)

- Entered only with the AP off (OfflineReflex, CriticalStandby). The `net` and `camera` tasks are idle; the safety task keeps the 10 ms logic while awake and, between ToF readings (~50 ms), calls `esp_sleep_enable_timer_wakeup` + `esp_light_sleep_start()` (manual light sleep, no `esp_pm` config needed under Arduino-ESP32 2.x).
- Wake sources: timer (next reading) and GPIO low on both buttons (`gpio_wakeup_enable`).
- **Never sleep while a reflex or haptic pattern is active**: LEDC PWM does not run in light sleep. Stay awake until the motors are off.
- Feed the task WDT before every sleep; the sleep period (≤100 ms) stays far below the 1 s timeout.
- RAM (including `userMode`) survives light sleep, which is what makes "restore the previous mode" free.
- Reflex latency in Standby = one sleep period + one measurement; measure in F8.

Wi-Fi power: `WIFI_PS_NONE` only while a client is connected and mode ≠ Home; otherwise modem sleep.

## 4. App layers

Layer rules unchanged: `domain` has no Flutter/IO imports; adapters live in `data/`; controllers in `application/`.

### 4.1 Domain (new)

| Item | Kind |
|---|---|
| `OperatingMode {home, saver, full}`, `ModeOverride`, `ModeState{user, override, effective, cause}` | entities |
| `ButtonEvent`, `SosEvent`, `DeviceStatus{battery, mv, flags, rssi, framesDropped}` | entities |
| `DeviceConnectionState` extended: `joiningNetwork, connecting, handshaking, connected, incompatible, lost` (replaces `listening`) | entity |
| `UserSettings`, `DeviceRecord`, `EventLogEntry`, `RecognitionRecord`, `EmergencyContact` | entities |

### 4.2 Ports (new / changed)

| Port | Methods | Adapters |
|---|---|---|
| `ModePort` | `Stream<ModeState> states`, `current`, `setMode(mode)` | `WsModePort`, `MockModePort` |
| `DeviceEventPort` | `buttons`, `sosEvents`, `ackSos(outcome)` | `WsDeviceEvents`, `MockDeviceEvents` |
| `DeviceStatusPort` | `Stream<DeviceStatus>` | Ws / Mock |
| `DeviceNetworkPort` | `join(ssid, psk)`, `leave()`, `states` (Android binding, iOS `NEHotspotConfiguration`) | `AndroidNetworkAdapter`, `IosNetworkAdapter`, `NoopNetwork` (mock/dev laptop) |
| `DeviceTransport` (data-internal) | `connect()`, `messages`, `send`, `states` | `WsClientTransport`, `LoopbackTransport` + `FakeFirmware` |
| `FrameSourcePort` (changed) | `acknowledge` becomes policy-driven (no-op in Full); `requestCapture(res)` returns the `requestId`; frames expose `reason`/`requestId` | `WsFrameSource` |
| `StreamControlPort` | `setStream(paused, fpsMax, quality)` | Ws / Mock |
| `EmergencyCallPort` | `call(number) → CallOutcome{placed, awaitingUser, failed}` | `AndroidCallAdapter` (direct call, `CALL_PHONE`), `IosCallAdapter` (`tel:`, system confirmation), `MockCall` |
| `BarcodeReaderPort` | `read(jpeg)` | ML Kit barcode adapter, mock |
| Repositories: `SettingsRepository`, `DeviceRepository`, `EventLogRepository`, `RecognitionRepository` | CRUD, retention | `drift`/SQLite adapters; in-memory fakes |

`WebSocketServer` is replaced by `WsClientTransport` (reconnect with back-off, ping 5 s); `DeviceLink` keeps its multiplexing role and gains the handshake and the new streams. `DeviceSignalSource.start()` becomes: join network → connect → handshake.

### 4.3 Application controllers

| Controller | Responsibility |
|---|---|
| `ConnectionSupervisor` | Join SoftAP, reconnect/back-off, announce connect/loss/incompatible, writes EventLog |
| `ModeController` | Mirrors `ModePort`; persists `lastUserMode`; restores on `cause=boot`; announces mode and override changes |
| `ButtonActionController` | single → `RecognitionController.recognise()`, double → `TextReadingController` (text + barcode), triple → log only |
| `RecognitionController` (new) | VGA capture with `requestId` → detector → spoken summary → `RecognitionRecord` |
| `TextReadingController` (changed) | Uses `requestId` (not "first frame"), adds barcode path |
| `SosController` | SOS_EVENT (dedupe by attempt) → verify contact → `EmergencyCallPort` → `SOS_ACK`; EventLog; speaks outcome |
| `DeviceStatusController` | Battery announcements at 15 % / 5 %, signal quality, charging |
| `ObstaclePipeline` (changed) | Mode-aware only through the frame-flow policy; reflex-phase ToF handling unchanged |
| `AssistantController` (changed) | Start sequence adds DB init and network join; handles `incompatible` |

UI: persistent mode indicator, large mode toggle, settings (emergency contact + verification), battery readout, SOS state. All with TalkBack/VoiceOver labels.

Background: Android foreground service while connected; iOS has no equivalent for a local socket (R2).

## 5. Android network binding (SoftAP + mobile data)

The SoftAP has no internet, so Android would not route to it by default and may drop it. Goal: reach `192.168.4.1` without breaking mobile data (and voice calls, which are not IP and unaffected).

| Option | How | Mobile data for other app traffic | Cost |
|---|---|---|---|
| **A. Process binding (MVP)** | `WifiNetworkSpecifier` + `requestNetwork` (API 29+), `bindProcessToNetwork(network)` in a Kotlin `MethodChannel`; `dart:io` sockets then use Wi-Fi | **Lost for the whole process** while bound | Small |
| **B. Per-socket binding** | Native Kotlin WS client (OkHttp + `network.socketFactory`), bytes bridged to Dart over a binary channel | **Kept** | Medium: native client, bridge throughput (~15 fps × 40 KB OK) |
| C. Source-address bind from Dart | `Socket.connect(sourceAddress:)` | – | Not reliable on Android per-network routing; do not use |

**Decision:** the MVP needs no internet while connected (SOS is a cellular voice call, unaffected by process binding), so **use option A** behind `DeviceNetworkPort` + `DeviceTransport`. Option B stays documented as the fallback if a later feature needs internet while connected, or if S1 shows A is unreliable. Step S1 (real-phone spike) runs first.

Details: permissions `ACCESS_NETWORK_STATE`, `CHANGE_NETWORK_STATE`, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_STATE`, `NEARBY_WIFI_DEVICES` (Android 13+, `neverForLocation`), `CALL_PHONE`, foreground-service permissions. API <29: not supported; `join` fails with `unsupported_api` (minSdk stays 24; the legacy `addNetwork` path was removed on 2026-11-08 because it could not check the SSID without the location permission; not verified on a phone). `WifiNetworkSpecifier` shows a system prompt that must be accepted (TalkBack-reachable but friction for blind users); `WifiNetworkSuggestion` has a one-time approval but is system-managed and may be dropped as "no internet" (evaluate in S1). Release the request on `leave()`/app stop. iOS: `NEHotspotConfiguration` joins once; on-link `192.168.4.1` works with plain sockets, no binding needed.

## 6. SQLite schema (drift; in-memory DB for tests)

| Table | Columns |
|---|---|
| `UserSettings` (single row, `id=1`) | `language`, `tts_rate`, `tts_volume`, `haptic_intensity`, `last_user_mode` INT, `emergency_name`, `emergency_number`, `emergency_verified_at` INT NULL, `active_device_id` FK NULL, `updated_at` |
| `Device` | `id` PK, `hw_id` UNIQUE (MAC), `ssid`, `psk_key` (reference into Keystore/Keychain; **PSK never in SQLite**), `firmware`, `proto_version`, `paired_at`, `last_connected_at`, `last_battery_pct` |
| `EventLog` | `id` PK, `ts` INT (epoch ms), `type` (connect, disconnect, handshake_fail, mode_change, override, button, sos, battery, error), `severity`, `device_id` FK NULL, `payload` JSON. Index `(ts)`, `(type, ts)`. Prune >30 days / >5000 rows at startup |
| `RecognitionResult` | `id` PK, `ts`, `device_id` FK NULL, `kind` (object, text, barcode), `trigger` (button_single, button_double, saver, full, ui), `mode`, `request_id` NULL, `frame_seq` NULL, `summary` (spoken text), `payload` JSON, `confidence` REAL NULL, `tof_left_mm`, `tof_right_mm`, `latency_ms`. **No images stored by default** |

Migrations versioned from `schemaVersion = 1`. The emergency contact lives in `UserSettings`; it counts as verified only when `emergency_verified_at` is set (verification flow, e.g. a confirm step before saving, is an app feature to define).

## 7. Pin map reconciliation

Target: **SRS Table 16**, as quoted by the project owner (I have not seen the SRS document itself; it is not in the repo).
**Every row is NEEDS CONFIRMATION** until the real wiring is verified on the board. Buttons must **not** use D6/D7: those stay free for UART debug.

### 7.1 SRS Table 16 vs current `config.h`

| Function | SRS T16 | `config.h` today | Difference |
|---|---|---|---|
| Battery divider 1:2 (ADC1_CH0, Wi-Fi-safe) | GPIO1 / D0 | – (GPIO1 = XSHUT left) | **new**; GPIO1 changes role |
| Button right | GPIO2 / D1 | – (GPIO2 = XSHUT right) | **new**; GPIO2 changes role |
| XSHUT left | GPIO3 / D2 | GPIO1 | **moved** 1 → 3 (GPIO3 was left motor IN1) |
| Button left | GPIO4 / D3 | – (GPIO4 = left motor IN2) | **new**; GPIO4 changes role |
| I2C SDA / SCL | GPIO5 / GPIO6 (D4 / D5) | 5 / 6 | same |
| Motor PWM (AIN1 / BIN1) | GPIO7, GPIO8 (D8 / D9) | left IN1 = 3, right IN1 = 7 | **moved**; see side mapping below |
| Motor AIN2 / BIN2 | tied to GND | GPIO4 / GPIO8 driven LOW | **removed from firmware**; GPIO4 and GPIO8 are reused |
| XSHUT right | GPIO9 / D10 | GPIO2 | **moved** 2 → 9 |
| DRV8833 nSLEEP | **not in SRS table** | GPIO9 (D10) | **conflict**: GPIO9 is now XSHUT right; nSLEEP has no pin |
| UART debug | GPIO43 / GPIO44 (D6 / D7) | unused | keep free |
| Camera, mic, SD-CS | unchanged | unchanged | – |

Open items from this comparison:

1. **Motor side mapping.** The SRS lists D8/D9 = GPIO7/8 as PWM without saying which side. Following the natural order (D8 = AIN1 = left, D9 = BIN1 = right) gives left = GPIO7, right = GPIO8, which is the **reverse** of today's right = GPIO7. Verify, or left and right haptics swap.
2. **nSLEEP.** Options: tie nSLEEP to 3V3 (motors always enabled; the driver's quiescent current then flows during Standby, small but non-zero against the battery budget), or ask the SRS owner for a pin. `kPinMotorSleep` and its `digitalWrite` are removed if tied high.
3. **Button polarity / pulls** are not in the quoted table. Assumed active-low with the internal pull-up; confirm.
4. **GPIO3 is an ESP32-S3 strapping pin** (JTAG source select) and now carries XSHUT left. Do not fit an external pull that forces a level at reset; verify the board boots.
5. Both new button pins (GPIO2, GPIO4) are valid light-sleep GPIO wake sources; GPIO1 is ADC1, usable with Wi-Fi on.
6. D8–D10 still sit on the Sense SD-card bus, so SD remains unusable (unchanged from today).

### 7.2 Resulting `config.h` constants (proposal, once confirmed)

| Constant | Value | Replaces |
|---|---|---|
| `kPinBatteryAdc` | 1 | – |
| `kPinButtonRight` / `kPinButtonLeft` | 2 / 4 | – |
| `kPinXshutLeft` / `kPinXshutRight` | 3 / 9 | 1 / 2 |
| `kPinMotorLeftIn1` / `kPinMotorRightIn1` | 7 / 8 (side mapping NEEDS CONFIRMATION) | 3 / 7 |
| `kPinMotorLeftIn2`, `kPinMotorRightIn2` | removed | 4, 8 |
| `kPinMotorSleep` | removed or TBD (item 2) | 9 |
| `kPinI2cSda` / `kPinI2cScl` | 5 / 6 | same |

Update `config.h` and `embedded_esp32/README.md` together, and only after the wiring is confirmed.

## 8. Risk list

| ID | Risk | Impact | Mitigation |
|---|---|---|---|
| R1 | Android cannot reach/keep a no-internet SoftAP (system prompt, auto-disconnect, process binding kills mobile data) | Core link unusable | Spike S1 first; option A→B behind ports |
| R2 | iOS suspends the app in background; socket and SOS handling die | SOS/obstacle alerts missed | Audio/background mode + keep-awake; reflex is on glasses; document limits; field test |
| R3 | `WebSocketsServer` blocks while sending 30–60 KB frames; heap fragmentation | Missed pings, dropped client | Send only from `net`; frame buffer in PSRAM; measure; fallback: async server |
| R4 | Wi-Fi AP + camera current peaks cause brownouts mid-reflex | Resets, lost protection | TWDT already resets quickly; bulk capacitance; measure on LiPo; cap fps |
| R5 | SoftAP always on drains battery | Short runtime | Offline-Reflex, LowBattery/Critical, Wi-Fi PS when Home |
| R6 | Pin map differs from the SRS, wiring unverified, motor sides may swap, nSLEEP has no pin, GPIO3 is a strapping pin (§7) | Buttons/battery/motors/ToF fail or boot problems | Confirm wiring before F5; bench checklist in F5 |
| R7 | ADC2 unusable with Wi-Fi; noisy ADC1 under TX bursts | Wrong battery % → false overrides | ADC1 only, median + hysteresis, optional fuel gauge |
| R8 | SOS fails: phone asleep/no signal, accidental holds, iOS confirmation needed | Safety-critical | Retransmit until ACK, distinct haptics per outcome, require verified contact, iOS explained in onboarding, test matrix |
| R9 | Multi-tap window adds latency to single/double press | Sluggish feel | 400 ms window tunable; haptic tick on press |
| R10 | Trigger flapping near 2.0/2.5 m; ToF noise | Burst spam | Hysteresis + 3 s cooldown + existing freshness/validity filter |
| R11 | Mode races (button vs MODE_SET) | UI shows wrong mode | Firmware authoritative, no optimistic UI, MODE_STATE on every change |
| R12 | Camera cold start for on-demand capture in Home; stale frames after resolution switch | Slow/old frames | Warm standby; keep `grab()` size check; `requestId` matching |
| R13 | SoftAP security: PSK distribution, single-client takeover | Stranger can join | Unique per-device PSK (label/QR), `max_connection=1`, PSK in secure store |
| R14 | Foreground service/permissions on Android 13–15 | App killed | Done: `connectedDevice` foreground service started on Başlat, partial wake lock, native `TelecomManager.placeCall`, spoken permission flow. Open: OEM task killers (battery guidance in `manual_test_sos_background.md`); swiping the app from recents destroys the Flutter engine (needs a service-owned cached engine) |
| R15 | Arduino-ESP32 2.x (C++11) limits for new modules | Build issues | Keep logic plain C++11; host-test pure modules |
| R16 | No desktop test env for firmware (needs gcc) | Untested logic | Install toolchain for `pio test -e native`, or run pure modules via a small host harness |
| R17 | Light sleep in the safety task: LEDC stops, ToF/WDT timing changes, reflex latency grows | Missed or late obstacle warning | No sleep while motors active; sleep period ≤ ToF period; WDT fed; measure latency in F8 |
| R18 | Critical SOS depends on the phone rejoining the AP after a button wake (Android join prompt, several seconds) | SOS delayed | Retransmit SOS_EVENT until ACK, keep the window open 2 min, strong local haptic feedback; test in F9/E1 |
| R19 | nSLEEP tied high: DRV8833 quiescent current in Standby | Shorter standby | Measure in F8; ask SRS owner for a pin if significant |

## 9. Implementation plan

Order is mock-first: protocol and app logic are proven against a Dart `FakeFirmware` before hardware work; firmware logic is proven as pure modules before wiring. Each step has its own test and leaves the build green. **S1 comes first.**

| # | Step | Test / done when | Needs |
|---|---|---|---|
| S1 | **Spike (real phone):** tiny ESP32 SoftAP + WS echo; minimal Flutter/Kotlin join + `bindProcessToNetwork` + connect on a real Android (and iOS) phone; check join prompt, drop/rejoin, a cellular voice call while bound | Written findings confirm option A, or trigger fallback B | board, phone |
| 1 | Dart codec v2 + shared byte vectors file (`docs/protocol_vectors.json`) | Unit tests decode/encode every message, unknown type ignored, short known type errors | – |
| 2 | `HandshakePolicy` (pure) | Table-driven tests for version compatibility, timeout | 1 |
| 3 | Domain entities + new ports + mock adapters; extend mock scenarios with buttons/battery/mode | `flutter test` green | 1 |
| 4 | `FakeFirmware` (Dart) + `LoopbackTransport`; refactor `DeviceLink` to client + handshake | Handshake ok, mismatch → `incompatible`, reconnect, mode restore on `cause=boot` | 2, 3 |
| 5 | Frame-flow policy in `WsFrameSource` (Saver acks, Full none) + `requestId` capture; fix `TextReadingController` | No FRAME_DONE in Full; OCR ignores streamed frames | 4 |
| 6 | `ModeController` | Mirrors MODE_STATE, persists/restores (fake repo), announcements | 4 |
| 7 | SQLite (drift) schema + repositories + migrations | In-memory tests, retention pruning | 3 |
| 8 | `EventLogger`, `SettingsRepository` wired into controllers | Tests assert log rows | 6, 7 |
| 9 | `ButtonActionController`, `RecognitionController`, barcode port + adapter | Scripted BUTTON_EVENTs; RecognitionRecord written | 5, 7 |
| 10 | `SosController` + `EmergencyCallPort` (mock → Android → iOS) | No/unverified contact, retransmit dedupe, ACK outcomes; Critical-wake case via FakeFirmware | 4, 7 |
| 11 | `DeviceStatusController` (battery announcements, hysteresis) | Tests | 4 |
| 12 | `AndroidNetworkAdapter` (option A) + manifest/permissions + foreground service; iOS adapter | Manual on device | S1 |
| 13 | UI: mode indicator, settings/contact verification, battery, a11y labels | Widget tests | 6, 10 |
| F1 | Firmware `protocol` v2 + vectors check | Host test (or serial dump) matches Dart vectors | 1 |
| F2 | `ModeManager` (pure, injectable clock) | Table-driven tests for §2.3: per-side hysteresis and 3 s cooldown, 1 s burst window, Low cap/restore, Critical entry/exit, 2-min Grace, wake restores `userMode`, SosWindow close | – |
| F3 | `button_gestures` (pure) | Single/double/triple, debounce, 3 s hold, waking press consumed, release before 3 s | – |
| F4 | SoftAP + `WebSocketsServer` + handshake, replacing the client; secrets → AP password | Dart `device` env (or laptop script) connects, handshake, TOF flows | F1, S1 |
| F5 | Pin changes (after wiring confirmed) + buttons → BUTTON_EVENT / SOS_EVENT / SOS_ACK haptics | Bench test on board; boot check for GPIO3 strapping; left/right motor mapping | wiring confirmed, F3 |
| F6 | Battery module (stub → ADC on GPIO1) + STATUS v2 + overrides | Bench supply sweep | F2, F5 |
| F7 | `camera` task + `frame_mailbox`; time-based Saver bursts, Full stream with drop policy, `framesDropped` | Measure fps, drops, heap; ToF loop jitter unchanged | F4 |
| F8 | OfflineReflex: AP off at 2 min, light sleep between ToF readings, button wake, restore mode | Time it; measure standby current; reflex latency and WDT in sleep; no sleep while a motor is active | F2, F4, F5 |
| F9 | Critical: immediate AP off, SosWindow on button wake, exit at ≥8 % | Bench supply below 5 %; SOS delivered through the window with a real phone | F6, F8 |
| E1 | End-to-end on hardware: modes, buttons, SOS (normal and Critical), battery, 2-minute offline, version mismatch | Checklist run; fix list | all |
| E2 | Replace `device_protocol.md` with v2; update both READMEs | Docs match code | E1 |

Dependency note: S1 gates 12 and F4; steps 1–11 and F1–F3 can proceed in parallel without hardware. F5 onward needs the wiring confirmation.

## 10. Decisions recorded and assumptions to confirm

Decided (from the project owner):

| Topic | Decision |
|---|---|
| Pin map | SRS Table 16 is the target; all rows stay NEEDS CONFIRMATION until verified (§7) |
| Network | MVP needs no internet while connected (SOS is a cellular voice call): option A behind `DeviceNetworkPort`; option B documented fallback; S1 first |
| Critical (<5 %) | AP off immediately; only the obstacle warning remains; either button wakes the glasses for SOS |
| Low battery (<15 %) | Full capped to Saver |
| Saver | Time-based burst (~1 s), 3 s cooldown per side |
| Offline-Reflex | AP off after 2 min without a client, light sleep between ToF readings, button wakes, re-enables AP, restores the previous mode |

Assumptions (not blocking; adjust if wrong):

| # | Assumption |
|---|---|
| A1 | The 3 s cooldown starts at the end of a burst, not at its start |
| A2 | Critical wake opens an SOS-only window with the AP on (not a full restore); it closes 30 s after SOS_ACK or after 2 min without a client |
| A3 | Hysteresis for battery exit (18 % / 8 %) and the 400 ms multi-tap window are proposals |
| A4 | Motor side mapping, nSLEEP handling and button polarity as listed in §7.1 |
