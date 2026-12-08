# Device-mode mock plan (PC-side mock ESP32)

Status: design only, no code written. Everything marked **(proposed)** does not exist yet.
Paths are relative to the repo root; app code lives in `mobile_app/`.

## 1. Goal and scope

**Goal.** Exercise the existing `EYECON_ENV=device` path over a *real* WebSocket against a PC process that behaves
like the ESP32-S3 SoftAP server (`ws://<host>:8765/ws`, protocol v2). When the glasses arrive, switching is
an address change only.

| Covered by the mock | Explicitly not covered |
|---|---|
| WS server, binary v2 framing, HELLO/HELLO_ACK incl. version check and close `4001` | Real camera (JPEG comes from a canned file), ToF sensors, vibration motors |
| MODE_STATE authority, MODE_SET reply, battery overrides (Low/Critical) | Wi-Fi SoftAP, `WifiNetworkSpecifier`, `bindProcessToNetwork`, join prompt, SSID/PSK |
| BUTTON_EVENT, SOS_EVENT retransmit (1 s, max 10) and SOS_ACK handling | Firmware reflex, FreeRTOS timing, light sleep / CriticalStandby power behaviour |
| STREAM_CONTROL, frame streaming with drop-oldest backpressure, Saver FRAME_DONE pacing | Real throughput / TCP buffer behaviour over 2.4 GHz Wi-Fi |
| Drop / reconnect, malformed frames, silent peer | iOS behaviour, Android background limits, OEM task killers |

## 2. Current state

Docs and code were read; the app side is far more complete than the task brief assumed.

| Item | File / class | Status |
|---|---|---|
| Env switch | `mobile_app/lib/app/app_environment.dart` (`AppEnvironment.phone/mock/device`, `--dart-define=EYECON_ENV`) | implemented |
| v2 codec (phone direction) | `lib/data/device/device_protocol_v2.dart` (`DeviceProtocolV2`, sealed `V2Message`) | implemented, tested against `docs/protocol_vectors.json` (`test/data/device_protocol_v2_test.dart`) |
| Version check | `lib/data/device/handshake_policy.dart` (`HandshakePolicy`) | implemented |
| WS client | `lib/data/device/websocket_client_link.dart` (`WebSocketClientLink`: handshake, 3 s HELLO timeout, 12 s liveness, back-off 0.5/1/2/5/10 s, `requestId`, pending SOS_ACK ≤60 s, 4001 close) | implemented |
| Socket seam | `lib/data/device/ws_channel.dart` (`WsChannel`, `WsConnector`, `connectDartIoWebSocket`, 5 s ping) | implemented; the seam where a real/mock server plugs in |
| Domain ports adapters | `lib/data/device/ws_device_ports.dart` (`WsDeviceConnection`, `WsDistanceSensor`, `WsFrameSource`, `WsHapticDriver`, `WsDeviceEvents`, `WsDeviceStatus`), `ws_mode_port.dart` (`WsModePort`) | implemented |
| Wiring | `lib/app/providers/device_providers.dart` (`wsConnectorProvider`, `webSocketClientLinkProvider`, `signalSourceProvider` …) | implemented; **URI not configurable** (`WebSocketClientLink.defaultUri` is hard-coded, provider passes no `uri`) |
| Start/stop + join | `lib/data/device/device_signal_source.dart` (`DeviceSignalSource`, `DeviceSetupException`) | implemented; **requires paired SSID/PSK** and always calls `DeviceNetworkPort.join` |
| Network | `lib/data/device/android_network_adapter.dart` (`AndroidNetworkAdapter`, `PassthroughNetwork`) | implemented; Android adapter unverified on hardware (S1 never run) |
| Pairing store | `lib/application/device/paired_device_store.dart` | implemented |
| Controllers using device events | `SosController`, `ButtonActionController`, `RecognitionController` (2 s frame timeout), `DeviceStatusController`, `ModeObserver`, `AssistantController` | implemented |
| In-process fake | `test/fakes/fake_ws.dart` (`FakeWsChannel`, `FakeWsConnector`, byte builders) + `test/app/device_mode_e2e_test.dart` | implemented (no real socket, no real time, no ping/pong, no close handshake) |
| Mock env (no ESP32) | `lib/data/mocks/*` (`ScenarioEngine`, `MockSignalSource`) | implemented; bypasses WS and codec entirely |
| Device-side encoder / server | any Dart/Python code that *encodes* glasses→phone messages outside tests | **missing** (only test helpers in `fake_ws.dart`) |
| `FakeFirmware`, `LoopbackTransport`, `DeviceTransport` | `architecture_plan.md` §4.2/§9 step 4 | **never built** (acknowledged in §0 of that doc) |
| Firmware v2 | `embedded_esp32/src/{protocol,link,config}.*` | **still v1** (`kVersion = 1`, `WiFi.gatewayIP()` client, `kFrameHeaderLength = 17`) |
| Dev way to point the app at a PC | none | **missing** (see §9/§11 step 1) |

### Docs vs code disagreements (not silently resolved)

| # | Disagreement | Treat as |
|---|---|---|
| D1 | `README.md` still describes v1 topology (phone hotspot, phone = WS server, `WebSocketServer`/`DeviceLink`). `device_protocol_v2.md` and code are v2 (ESP32 SoftAP server, phone client). | README stale; v2 doc + code win (`architecture_plan.md` E2 already lists this) |
| D2 | `embedded_esp32/` is v1 while v2 doc is the target. Message names in firmware: only HELLO/TOF/FRAME/STATUS/HAPTIC/CAPTURE_REQUEST/FRAME_DONE. | Mock follows the v2 doc + vectors, **not** firmware. Firmware cannot confirm BUTTON/SOS/MODE/STREAM names yet. |
| D3 | `architecture_plan.md` §9 step 4 plans `FakeFirmware`+`LoopbackTransport`; code uses `WsConnector`+`FakeWsChannel` instead. | Code wins; the mock in this plan is the real-socket successor of `FakeFirmware`. |
| D4 | Requested app states (Disconnected/Connecting/Handshaking/Ready/Reconnecting/Failed) vs code's `DeviceConnectionState {listening, connected, incompatible}`. | Keep the 3-value domain enum; model the 6 states **inside** the link (§4). No Domain change. |
| D5 | Spec §3 says an incompatible device is retried "after an app update or manual retry"; `WebSocketClientLink.retry()` exists but nothing in `lib/` calls it. | UI gap, not a mock issue; list in §12. |
| D6 | Spec §3: known-but-too-short message is "reported, connection stays open". Code emits it on `protocolErrors`, but nothing in `lib/` listens (swallowed silently, not logged). | Behaviour matches spec; observability gap (§6, §12). |
| D7 | Spec has `MODE_SET` → "answer with MODE_STATE" without timeout; code adds a 2 s `setTimeout` in `WsModePort.setMode`. | Code detail, documented in §6. |

## 3. Architecture

The mock replaces only the *far end* of the existing `WsConnector` seam. Domain, Application and the `Ws*`
adapters are untouched. The only app-side change is configuration at the composition root (URI + skipping the
Wi-Fi join), see §11 step 1.

```mermaid
flowchart LR
  subgraph App["mobile_app (Flutter, unchanged layers)"]
    UI[Presentation] --> APP["Application<br/>AssistantController, SosController,<br/>ButtonActionController, RecognitionController"]
    APP --> DOM["Domain ports<br/>DeviceConnectionPort, FrameSourcePort,<br/>DeviceEventPort, ModePort, HapticPort"]
    DATA["Data: Ws* adapters<br/>DeviceSignalSource"] -. implements .-> DOM
    DATA --> LINK["WebSocketClientLink<br/>+ DeviceProtocolV2 + HandshakePolicy"]
    LINK --> CH["WsConnector / WsChannel<br/>(connectDartIoWebSocket)"]
    PROV["app/providers/device_providers.dart<br/>(composition root)"] --> DATA
  end

  CH -- "ws://HOST:8765/ws<br/>binary v2" --> SRV
  subgraph Mock["tools/mock_esp32 (proposed)"]
    SRV[WS server + connection supervisor]
    SCN["Scenario runner<br/>(built-in + JSON files)"]
    ENC["Glasses-side codec<br/>(encode device msgs / decode phone msgs)"]
    SRV --> SCN --> ENC
  end

  VEC[("docs/protocol_vectors.json<br/>single source of truth")]
  VEC -. "unit tests: Dart codec" .-> LINK
  VEC -. "self-test + canned messages" .-> ENC
  VEC -. "host test (F1, later)" .-> FW["embedded_esp32/src/protocol.cpp (v2 work)"]
  REAL["Real ESP32 SoftAP 192.168.4.1:8765"] -. "same URI contract; only HOST differs" .-> CH
```

Why the Domain stays untouched: all device behaviour is already behind ports; the mock is on the wire side of
`WsChannel`. The mock must **not** import anything from `mobile_app/lib` (independent encoder = real cross-check
of the app codec; shared bugs would otherwise cancel out).

## 4. App connection state machine

Internal model of `WebSocketClientLink` (names in the left column are the requested ones; right column is how it
maps onto today's code / domain enum). Only the mapping to `DeviceConnectionState` is externally visible.

```mermaid
stateDiagram-v2
  [*] --> Disconnected
  Disconnected --> Connecting: start() / retry()
  Connecting --> Handshaking: socket open (arm 3 s HELLO timer)
  Connecting --> Reconnecting: connect error or 5 s connectTimeout
  Handshaking --> Ready: HELLO compatible, HELLO_ACK(0) sent
  Handshaking --> Failed: HELLO incompatible, HELLO_ACK(1) sent, close 4001
  Handshaking --> Reconnecting: 3 s without HELLO, or socket closed
  Ready --> Reconnecting: socket closed/error, or 12 s without any message
  Reconnecting --> Connecting: back-off timer fires
  Failed --> Connecting: retry() (manual / after app update)
  Ready --> Disconnected: stop()
  Handshaking --> Disconnected: stop()
  Connecting --> Disconnected: stop()
  Reconnecting --> Disconnected: stop()
```

| State | Today's code | `DeviceConnectionState` shown | Entry action |
|---|---|---|---|
| Disconnected | `_running == false` | `listening` | cancel timers, close channel (1000 `client stopped`) |
| Connecting | inside `_connect()` awaiting connector | `listening` | `generation++`, 5 s `connectTimeout` |
| Handshaking | `_channel != null && !_handshaken` | `listening` | arm `handshakeTimeout` 3 s; only HELLO processed, all else dropped |
| Ready | `_handshaken == true` | `connected` | reset `_attempt`, start 12 s liveness, flush pending SOS_ACK |
| Reconnecting | `_reconnectTimer` pending | `listening` | schedule back-off |
| Failed | `_blocked == true` | `incompatible` | no reconnect until `retry()` |

| Event | Source |
|---|---|
| `start`, `stop`, `retry` | `DeviceSignalSource` / `AssistantController` / (UI, missing) |
| socket open / error / done | `WsChannel` |
| HELLO (compatible / incompatible) | `HandshakePolicy.isCompatible` |
| any message while Ready | resets liveness timer |
| handshake / liveness / connect timers | `handshakeTimeout`, `livenessTimeout`, `connectTimeout` |

**Retry/backoff.** Delays `500 ms, 1 s, 2 s, 5 s, 10 s`, then constant 10 s; counter resets on a successful
handshake. No jitter and no retry cap (intentional: the glasses may simply be off). Incompatible → no retry.
A separate, outer back-off exists for *network join* in `DeviceSignalSource` (3/6/12/20 s); it does not apply to
the mock (join is skipped). Stale events from a previous connection are discarded via `_generation`.

Transport-level liveness: `dart:io` pings every 5 s (`connectDartIoWebSocket`); the mock server must answer pongs
(standard library behaviour) and a "silent peer" scenario must stop *all* traffic, including pongs, to trigger the
12 s timeout.

## 5. Message flows

### 5.1 Handshake

```mermaid
sequenceDiagram
  participant A as App (WebSocketClientLink)
  participant M as Mock ESP32
  A->>M: WS connect ws://HOST:8765/ws
  Note over A: Handshaking, 3 s timer
  M->>A: HELLO (0x01) proto 2, minCompat 2, caps 0x1f, fw
  A->>M: HELLO_ACK (0x80) status 0
  Note over A: Ready, liveness 12 s
  M->>A: MODE_STATE (cause boot or sync)
  M->>A: STATUS, STREAM_STATE
  loop while connected
    M->>A: TOF (all modes)
  end
  opt cause = boot
    A->>M: MODE_SET (restore lastUserMode)
    M->>A: MODE_STATE (cause phone)
  end
```

### 5.2 MODE_SET → MODE_STATE

```mermaid
sequenceDiagram
  participant A as App (WsModePort)
  participant M as Mock
  A->>M: MODE_SET (0x84) userMode
  alt accepted
    M->>A: MODE_STATE user, override, effective, cause=phone
    Note over A: setMode() true when userMode matches; UI changes only now
  else no reply within 2 s
    Note over A: setMode() false, no optimistic update
  end
  Note over M: Critical override: MODE_SET ignored, no reply
```

### 5.3 BUTTON_EVENT

```mermaid
sequenceDiagram
  participant M as Mock
  participant A as App (ButtonActionController)
  M->>A: BUTTON_EVENT single
  A->>M: CAPTURE_REQUEST VGA requestId=n
  M->>A: FRAME reason=2 requestId=n
  Note over A: detection result spoken and logged
  M->>A: BUTTON_EVENT double
  A->>M: CAPTURE_REQUEST SVGA requestId=n+1
  M->>A: FRAME reason=2 requestId=n+1
  Note over A: OCR, then barcode on same frame
  M->>A: BUTTON_EVENT triple
  Note over A: logged only, firmware cycles mode
  M->>A: MODE_STATE (cause button)
```

### 5.4 SOS_EVENT → SOS_ACK

```mermaid
sequenceDiagram
  participant M as Mock
  participant A as App (SosController)
  M->>A: SOS_EVENT attempt 1
  A->>A: place call (verified contact)
  A->>M: SOS_ACK (0x86) outcome
  Note over M: stop retransmitting, play per-outcome haptic (logged)
  alt ACK lost / mock ignores it
    M->>A: SOS_EVENT attempt 2 (+1 s)
    Note over A: no second call, ACK re-sent (idempotent)
    A->>M: SOS_ACK
  end
  Note over M: gives up after attempt 10
```

### 5.5 STREAM_CONTROL and frame streaming

```mermaid
sequenceDiagram
  participant M as Mock
  participant A as App
  M->>A: MODE_STATE effective=Full
  M->>A: STREAM_STATE active, fps 10, q 12
  loop Full: no acks
    M->>A: FRAME reason=1 requestId=0
    Note over A: LatestFrameSlot keeps newest; no FRAME_DONE sent
  end
  A->>M: STREAM_CONTROL paused=0 fps=5 q=20
  M->>A: STREAM_STATE fps 5
  Note over M: drops oldest frame when send queue is busy, counts framesDropped in STATUS
  Note over M,A: Saver: one frame per burst step, FRAME_DONE(seq) releases next, 1 s ack timeout
```

### 5.6 Drop and reconnect

```mermaid
sequenceDiagram
  participant A as App
  participant M as Mock
  M--xA: socket closed (or silence)
  Note over A: Reconnecting, ModePort -> grace, last userMode kept
  A->>M: connect (after 0.5 s, then 1, 2, 5, 10 s)
  M->>A: HELLO
  A->>M: HELLO_ACK
  Note over A: Ready, attempt counter reset, pending SOS_ACK flushed if under 60 s
  M->>A: MODE_STATE (cause sync, or boot to test restore)
```

## 6. Error and timeout table

"Expected" = behaviour required of the app. Rows marked ⚠ expose a gap found while reading the code.

| Failure | Detection | Expected app behaviour | Verified today by |
|---|---|---|---|
| No HELLO_ACK path: mock never sends HELLO | 3 s `handshakeTimeout` | Close socket (1001), `listening`, back-off reconnect, never `connected` | `websocket_client_link_test` ("3 sn içinde HELLO gelmezse") |
| Phone's HELLO_ACK not received by glasses (glasses side) | glasses close after 3 s | App sees socket close → Reconnecting, new handshake | mock only (scenario `slow_handshake` variant) |
| Protocol version mismatch | `HandshakePolicy` false | HELLO_ACK(1), close `4001 protocol_mismatch`, `incompatible`, spoken once, event `handshakeFail`, **no retry** | unit + e2e |
| Malformed: unknown type | `V2Unknown` | Counted (`unknownMessages`), ignored, connection stays | link test |
| Malformed: known type too short / bad bytes | `FormatException` from `decode` | Emitted on `protocolErrors`, dropped, connection stays open ⚠ nobody consumes the stream; propose logging to the event log (D6) | link test (stream only) |
| Malformed before handshake | not HELLO | Dropped silently | link test |
| Second HELLO on same connection | `_dispatch` | Ignored | – |
| Missing `requestId` reply (CAPTURE_REQUEST answered by no/other frame) | `RecognitionController.frameTimeout` 2 s | Frames with other/0 id ignored; after 2 s `TimeoutException` path (announce failure, release announcement hold) | e2e (wrong-id frame ignored); timeout path ⚠ confirm in mock |
| CAPTURE_REQUEST while not Ready | `sendCaptureRequest` returns null | `StateError('Cihaz bağlı değil.')`, "Gözlük bağlı değil." | e2e |
| Socket closed mid-stream | `onDone`/`onError` | Ready→Reconnecting, `ModePort` → `PowerState.grace` keeping `userMode`, frame slot drained, reconnect with back-off; MODE_STATE after reconnect re-adopts glasses' mode | link test; stream part mock only |
| Silent peer (no messages, pongs stop) | 12 s `livenessTimeout` | Treated as dropped connection | link test (fake_async) |
| MODE_SET without MODE_STATE | 2 s `setTimeout` | `setMode` false; UI unchanged. ⚠ `first` MODE_STATE after the request is accepted even if it is an unrelated broadcast (compared on `userMode` only) | e2e happy path only |
| SOS_ACK "timeout" | **no app-side timer exists**: SOS_ACK is a one-way message; the glasses retransmit SOS_EVENT every 1 s (≤10) until they get it | App must dedupe (no second call) and re-ACK every retransmission; ACK given while offline kept ≤60 s and sent on reconnect, then dropped | link + e2e; mock verifies the 10-attempt budget and reconnect path |
| SOS_EVENT while Handshaking | dropped (not Ready) | Glasses retransmit, so the first one after Ready is acted on | link test |
| Battery Critical (override 2) | MODE_STATE | `PowerState.sosWindow`; only SOS flow active; MODE_SET gets no reply (setMode false after 2 s) | `ws_mode_port` logic; scenario `battery` |
| Server closes with an unexpected code (e.g. 1011) | `onDone` | Same as socket closed (retry); only 4001 stops retries | mock only |

## 7. Mock server design

Behaviour model: a single active client; a new connection replaces the old one (per spec §1). The mock never
starts talking before HELLO is acknowledged except HELLO itself; it drops anything but HELLO_ACK before then.

### Scenarios

| Scenario (id) | Script | Selected by |
|---|---|---|
| `happy` (default) | HELLO → on ACK: MODE_STATE(boot) → STATUS 80 % → STREAM_STATE → TOF @ 20 Hz (random walk 400–3000 mm, occasional `0xFFFF`) → STATUS/5 s; answers MODE_SET, CAPTURE_REQUEST (canned JPEG, echoed `requestId`, `reason=2`), STREAM_CONTROL; interactive keys/CLI to fire BUTTON_EVENT / SOS_EVENT | default |
| `slow_handshake` | delay HELLO by N ms (e.g. 2 s ok, 3.5 s too late) | `--scenario slow_handshake --hello-delay-ms 3500` |
| `drop_reconnect` | after N s (or after the Mth frame) close the socket; optionally refuse M new connects, then accept; first MODE_STATE after reconnect `cause=boot` or `sync` | `--scenario drop_reconnect --drop-after 10 --refuse 2` |
| `version_mismatch` | HELLO with `proto=1,min=1` (or `proto=9,min=9`); expects HELLO_ACK(1) and close 4001 | `--scenario version_mismatch --proto 1` |
| `malformed` | after Ready send: unknown type `0x7f`, too-short TOF, too-short FRAME header, zero-length message, oversized garbage; assert connection stays open | `--scenario malformed` |
| `sos_no_ack` | SOS_EVENT attempts 1..10 every 1 s ignoring ACK, then give up; variant `sos_ack_after=3` accepts an ACK on attempt 3 | `--scenario sos_no_ack --ack-after 0|N` |
| `battery` | STATUS + MODE_STATE walk: 80 → 14 % (LowBattery override, effective capped Full→Saver) → 4 % (Critical, AP-off simulated by closing the socket; button/SOS window reopens) → recovery with hysteresis (≥18 %, ≥8 %) | `--scenario battery --speed 20` |
| `silent` | stop sending *and* stop answering pings after Ready | `--scenario silent` |
| `capture_no_reply` | never answer CAPTURE_REQUEST (tests the 2 s recognition timeout) | `--scenario capture_no_reply` |

Selection: CLI flag chooses a built-in scenario; `--scenario-file docs/mock_scenarios/<name>.json` **(proposed)**
loads a data-driven one (timeline of `{atMs, action}` with actions `send <vectorName|hex>`, `sendBuilt <type, fields>`,
`close <code>`, `refuseConnects <n>`, `stopPings`, `expect <vectorName> within <ms>`, `ackAfter <n>`). Built-ins are
the same JSON compiled into code so there is one execution engine. A tiny stdin console (`b1`, `b2`, `b3`, `sos`,
`bat 14`, `drop`, `mode full`) allows manual triggers while the app runs on a phone.

### One source of truth with `protocol_vectors.json`

1. The mock loads `docs/protocol_vectors.json` at start-up and refuses to run if any `device` vector does not
   round-trip through its own encoder (`encode(fields) == hex`) and any `phone` vector does not decode to the
   documented fields. This is the same file `device_protocol_v2_test.dart` uses (so app, mock, and later firmware
   host tests agree byte for byte).
2. Fixed messages in scenarios are referenced **by vector name** (`hello`, `mode_state`, `sos_event`,
   `unknown`) and sent verbatim; parameterised ones (TOF distance, FRAME seq/requestId, STATUS battery) go through
   the mock's builders, which the self-test validates against the matching vector.
3. Gaps in the vector file needed by scenarios (proposed additions, vector names are suggestions): `hello_v1`
   (mismatch), `hello_newer_min3`, `tof_short`, `frame_short_header`. Adding entries is safe for the existing
   test, which only asserts that a fixed list of names is *present* (`containsAll`).
4. No dependency on app code: the mock re-implements the glasses-side direction. Because the app codec and the
   mock codec are independent and both pinned to the vectors, a drift in either shows up as a vector failure.

## 8. Technology choice

| Criterion | Python (`websockets`) | Node (`ws`) | Dart (`dart:io` `WebSocketTransformer`) |
|---|---|---|---|
| Extra install for the team | Python + pip package (Python 3.12 present on this PC) | Node + npm (Node 24 present) | none: Dart 3.11 ships with Flutter, **no package needed** |
| Reuse of repo assets | re-implement codec; read vectors JSON easily | same | read vectors via `dart:convert`; can share *test helper style* with `fake_ws.dart`; can run **in-process inside `flutter test`** |
| Runs inside app test suite without subprocess/CI changes | no (spawn process, need Python in CI) | no | **yes** (`HttpServer.bind(port: 0)` in `setUp`) |
| Timer / fake-time control | asyncio, real time only | real time | real time (`fake_async` cannot drive real sockets; same limitation everywhere) |
| Ping/pong, close codes (4001), half-open control | good, explicit APIs | good | adequate: `pingInterval`, `close(code)`, can `detach`/stop reading to simulate silence |
| Readability for a C++/Flutter team | most approachable | familiar to web devs, less so here | same language as the app; unfamiliar to a pure C++ reviewer but small |
| Cross-check value | independent language | independent language | independent *code*, same language (avoid importing app code) |

**Pick: Dart, pure `dart:io`, standalone package `tools/mock_esp32/` (proposed), no `lib/` imports from the app.**
Reasons: (1) zero new toolchain, everything Berkay and Cem already need to build the app also runs the mock;
(2) the same server code is usable from the CLI (manual phone testing) **and** from `flutter test` (real-socket
integration tests with no subprocess); (3) one language with the app means Cem can review byte-level code next to
the codec tests. Cost: a C++-only reviewer reads Dart; mitigated by keeping the mock ~400 lines with the protocol
in one table-like file. *Assumption to confirm:* what Cem is comfortable reading (§12). If Cem prefers Python, only
the runner changes; scenarios (JSON) and vectors stay language-neutral, which is why scenarios are data files.

## 9. Directory layout and how to run (documentation only)

```
tools/mock_esp32/                 (proposed, pure Dart package, own pubspec, no Flutter)
  pubspec.yaml
  bin/mock_esp32.dart             CLI entry
  lib/server.dart                 HttpServer + upgrade, single-client policy, ping handling
  lib/glasses_codec.dart          device->phone encode / phone->device decode
  lib/vectors.dart                loads ../../docs/protocol_vectors.json, self-test
  lib/scenarios/                  built-ins + JSON engine
  assets/sample_640x480.jpg       canned frame (reuse mobile_app/assets/benchmark/bus_640x480.jpg)
  test/                           self-tests (vectors round trip, scenario engine)
docs/mock_scenarios/*.json        (proposed) data-driven scenarios
```

Commands (target usage; none of this exists yet):

```bash
# 1. start the mock (PC)
cd tools/mock_esp32 && dart pub get
dart run bin/mock_esp32.dart --port 8765 --scenario happy
dart run bin/mock_esp32.dart --scenario drop_reconnect --drop-after 10 --refuse 2
dart run bin/mock_esp32.dart --scenario-file ../../docs/mock_scenarios/sos_no_ack.json

# 2a. Android emulator -> PC (emulator alias of host loopback)
cd mobile_app && flutter run --dart-define=EYECON_ENV=device \
  --dart-define=EYECON_DEVICE_URI=ws://10.0.2.2:8765/ws --dart-define=EYECON_NET=none   # (proposed defines)

# 2b. real phone on the same Wi-Fi as the PC (allow TCP 8765 in Windows Firewall)
flutter run --dart-define=EYECON_ENV=device \
  --dart-define=EYECON_DEVICE_URI=ws://<PC-LAN-IP>:8765/ws --dart-define=EYECON_NET=none

# 3. hardware day: identical command, no EYECON_DEVICE_URI / EYECON_NET (defaults = ws://192.168.4.1:8765/ws + real join)
flutter run --dart-define=EYECON_ENV=device
```

## 10. Test plan

| Layer | What | Where |
|---|---|---|
| Pure unit (vectors, no sockets) | codec decode/encode for every vector, unknown type, short known type; `HandshakePolicy` table | existing `test/data/device_protocol_v2_test.dart`; extend with new vectors |
| Unit (fake time, `FakeWsChannel`) | handshake timeout, back-off, liveness, SOS_ACK lifetime, 4001, request-id | existing `websocket_client_link_test.dart`, `device_mode_e2e_test.dart` (keep; fast, deterministic) |
| Mock self-test | every vector round-trips through mock codec; scenario engine ordering | `tools/mock_esp32/test/` (proposed) |
| **Real-socket integration vs. mock** (in-process server on port 0, real time, short timeouts injected into `WebSocketClientLink`) | handshake over `connectDartIoWebSocket`; mismatch ends with real close 4001 and no reconnect; drop → reconnect → `Ready` again; malformed frames keep connection open; MODE_SET→MODE_STATE; button→CAPTURE_REQUEST→FRAME(requestId); SOS retransmit + ACK + dedupe; Full stream without FRAME_DONE; Saver with FRAME_DONE; battery override → `sosWindow` | `mobile_app/test/integration/device_mock_test.dart` (proposed; tagged `integration` so default `flutter test` stays fast) |
| Manual (phone/emulator vs. CLI mock) | audible announcements, TalkBack, foreground service while PC mock runs, long drop/reconnect soak | `docs/phone_checklist.md` style, new section later |

### Hardware-day checks (cannot be proven by the mock)

- SoftAP join: `WifiNetworkSpecifier` prompt, drop/rejoin, `bindProcessToNetwork` effect on mobile data, voice call while bound (S1).
- `ws://192.168.4.1:8765/ws` actually reachable; cleartext `ws://` with the release manifest (no `usesCleartextTraffic`/network-security config set in `AndroidManifest.xml`; `dart:io` sockets are normally unaffected, but verify on a release build).
- Real ESP32 ping/pong cadence (spec: ESP32 drops client after 2 missed pongs / 12 s idle) vs. the app's 5 s ping and 12 s liveness.
- Real throughput: FRAME size (~40 KB), fps in Full, `framesDropped` behaviour, TCP backpressure, heap.
- Single-client replacement with a half-open old socket after a Wi-Fi drop.
- Actual HELLO timing at boot, `cause=boot` vs `sync` semantics, caps bits.
- Real button debounce / 3 s hold → SOS_EVENT retransmit timing; per-outcome haptic patterns.
- Battery thresholds and hysteresis on the real ADC; Critical AP-off and SOS window wake; 2-minute Offline-Reflex.
- Reflex/motor independence from Wi-Fi (firmware safety invariants §5 of the spec).
- Android background/OEM kill behaviour with a live socket (`manual_test_sos_background.md`).

## 11. Follow-up work (about 20 min each, dependency order)

| # | Step | Done when |
|---|---|---|
| 1 | **App config seam** (no Domain change): optional `EYECON_DEVICE_URI` and `EYECON_NET=none` read in `device_providers.dart`; when set, pass `uri` to `WebSocketClientLink`, use `PassthroughNetwork` and skip the paired-credentials requirement in `DeviceSignalSource` (or auto-seed a dummy pairing in dev). Defaults unchanged. | With flags unset, all existing tests unchanged and green; a unit test shows the URI/override is honoured; `flutter analyze` clean |
| 2 | **Mock skeleton**: `tools/mock_esp32` package, glasses codec, vectors loader + self-test, server doing HELLO → HELLO_ACK → MODE_STATE → TOF, `happy` scenario, CLI flags | `dart run` serves; `dart test` proves every vector round-trips; the app (emulator or phone) reaches `connected` against it |
| 3 | **Interactive + request/response**: MODE_SET, CAPTURE_REQUEST (canned JPEG, echoed `requestId`), BUTTON/SOS triggers from stdin, STREAM_CONTROL + Full/Saver frame flow with drop-oldest and FRAME_DONE pacing | Manual run: button press on console makes the app capture and speak; SOS makes the app place a (mock) call and ACK |
| 4 | **Fault scenarios**: slow handshake, drop/reconnect with refusals, version mismatch, malformed, sos_no_ack, silent, capture_no_reply, battery; JSON scenario engine; add the 3–4 missing vectors | Each scenario has a one-line expected app outcome and runs without crashing the mock; vectors test still green |
| 5 | **Real-socket integration tests** (`device_mock_test.dart`, tagged) covering the §6 rows marked "mock only"; update `architecture_plan.md` §0 / README note (separate doc PR, not part of this task) | `flutter test --tags integration` passes locally; default `flutter test` unaffected |

## 12. Open questions and risks

| # | Item | Why unverified |
|---|---|---|
| Q1 | Who is Cem and which language is he comfortable reviewing? Dart pick assumes Flutter familiarity. | Not in repo |
| Q2 | Should the dev override live in `device_providers.dart` or as a fourth env? A fourth `AppEnvironment` value would touch an enum used in several switches; the define-based seam is smaller. | Design choice |
| Q3 | `DeviceSignalSource` requires credentials; bypass vs. dummy pairing changes whether the pairing UI path is exercised. | Not run |
| Q4 | Cleartext `ws://` on release Android builds, and whether `dart:io` sockets are subject to `NetworkSecurityPolicy`. Manifest has no cleartext setting. | Needs a device build |
| Q5 | Emulator-to-PC (`10.0.2.2`) and phone-to-PC over LAN both work only if the Windows Firewall allows port 8765 and AP/guest-Wi-Fi client isolation is off. | Environment dependent |
| Q6 | Firmware is v1; v2 names/fields for BUTTON/SOS/MODE/STREAM cannot be confirmed from `embedded_esp32/`. The mock encodes the v2 doc; if firmware work changes a field the vectors file must change first. | Firmware not started |
| Q7 | No consumer for `WebSocketClientLink.protocolErrors` and no caller of `retry()` (D5, D6): malformed input is invisible and an `incompatible` device has no manual retry path. | Read from code, not run |
| Q8 | `WsModePort.setMode` completes on the *first* MODE_STATE after sending, which may be an unrelated broadcast (compares `userMode` only). A mock that sends a MODE_STATE in the same window can expose a flaky result. | Reasoned from code |
| Q9 | The recognition 2 s timeout path (`capture_no_reply`) was located (`RecognitionController.frameTimeout`) but its user-visible behaviour was not read in full. | Time-box |
| Q10 | Real-time integration tests are slower and can be flaky; mitigate by injecting short `handshakeTimeout`/`backoff`/`livenessTimeout` into `WebSocketClientLink` (constructor parameters already exist). | Not tried |
| Q11 | Mock fidelity risk: a passing mock does not prove timing on the ESP32 (esp. TCP backpressure and AP behaviour). Treat the mock as protocol/state-machine verification only. | Inherent |

## Implementation note: step 1 (done)

Implemented as `DeviceConnectionConfig` (`mobile_app/lib/data/device/device_connection_config.dart`) read through
`deviceConnectionConfigProvider`; `DeviceSignalSource` gained a `skipNetwork` flag (no credentials check, no join, no
`leave()`). Differences from the plan text: with `EYECON_NET=none` the paired-credentials check is skipped (no dummy
pairing is seeded), so the pairing UI path is not exercised in that mode (Q3). In release builds both defines are
ignored, even when invalid. Overrides log a warning via `debugPrint`. Untested: other screens that may assume a paired
device (not checked in `none` mode).

## Implementation note: step 2 (done)

`tools/mock_esp32/` implements the handshake. Differences from the plan: scenario files live in
`tools/mock_esp32/scenarios/` (not `docs/mock_scenarios/`); `slow_handshake` delays **HELLO** (the glasses speak first),
not HELLO_ACK; after the handshake the mock also sends MODE_STATE and STATUS every 5 s so the app's 12 s liveness timer
is fed. Other post-handshake messages are not handled yet.

## Implementation note: step 3 (done)

Decisions (from the project owner): glasses send HELLO first; incompatible versions close with 4001 even when
HELLO_ACK says `status=0` (no extra reject message); initial user mode on `cause=boot` is Saver, a placeholder pending
the firmware owner's answer; the idle timeout is not implemented.

Implemented in `tools/mock_esp32/`: MODE_SET/MODE_STATE, STREAM_CONTROL/STREAM_STATE with frame streaming (payload is the
10 KB blank 640x480 JPEG copied from `mobile_app/assets/benchmark/`, because the vector's `ffd8ff` is not a valid JPEG),
CAPTURE_REQUEST/FRAME/FRAME_DONE, BUTTON_EVENT, SOS_EVENT/SOS_ACK, battery commands with the spec's Low/Critical
hysteresis, stdin console and scenario `script`s. Scenarios added: `mode_flow`, `streaming`, `sos_no_ack`.
Differences from the plan: no TOF stream yet; `capture_no_reply`, `drop_reconnect`, `malformed`, `silent` scenarios
are still step 4; Critical does not drop the socket (the SOS window is modelled by ignoring MODE_SET / CAPTURE_REQUEST /
STREAM_CONTROL).

## Implementation note: step 4 (done)

Implemented in `tools/mock_esp32/`: TOF stream and `tof` console command, and scenarios `tof_stream`, `drop_reconnect`,
`malformed`, `silent`, `capture_no_reply`, `critical_drop` (JSON files in `scenarios/`, listed in the README).
`slow_handshake` and `sos_no_ack` came earlier; `version_mismatch` is covered by the existing `hello*` scenario fields
(`helloProtocolVersion`, `helloMinCompatible`) but has no file yet. The `battery` walk is `mode_flow`.
Decisions where the spec is silent (all are scenario parameters or flagged in `docs/device_protocol_v2_open_questions.md`):
TOF every 50 ms per side (firmware `kTofPeriodMs`; the v2 spec gives no rate), TOF status 1/2 always carries `0xFFFF`;
drop = WebSocket close frame with code 1011 (dart:io cannot send a TCP reset); `silent` also stops reading, so no pongs;
`critical_drop` sends STATUS and MODE_STATE(override=2), then closes after `criticalDropDelayMs` (0 = "at once"),
refuses connections until `wake` (a button press) or until the battery is back at 8 % or more, and has no SOS-window timeout.
