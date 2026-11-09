# mock_esp32

PC-side mock of the EyeCon glasses (protocol v2). Handshake, mode flow, streaming, buttons, SOS, battery, TOF and
the fault scenarios are implemented. See `docs/device_mode_mock_plan.md`. Where the spec says nothing, the mock
follows the decisions for `docs/device_protocol_v2_open_questions.md` (v2.1, see "Decided behaviour" below). The
wire format and `lib/codec.dart` are unchanged.

## Start

```bash
cd tools/mock_esp32
dart pub get
dart run bin/mock_esp32.dart --port 8765 --scenario happy_path
```

The startup output lists the LAN IPs, the ready-to-use app URI and the console commands.

## Scenarios

Select with `--scenario <name>` (files in `scenarios/`). An unknown name fails and lists the available ones.

| Scenario | Behaviour |
|---|---|
| `happy_path` (default) | Normal handshake, boots in Saver (nothing saved), STATUS every 5 s, TOF every 100 ms per side, ping every 5 s |
| `slow_handshake` | HELLO delayed 4 s (override with `--hello-delay-ms <n>`) to exercise the app's 3 s timeout |
| `mode_flow` | Boots in Home (`savedMode` 0); scripted triple presses cycle the mode, then battery 14 -> 4 -> 50. Keeps the AP on in Critical (`criticalApOff: false`) so the script can finish |
| `saver_burst` | Boots in Saver; `burst both` 1.5 s after each handshake: reason-0 FRAMEs (flags first + both sides), <= 5 frames in 1 s, one in flight, next 100 ms after each FRAME_DONE |
| `saver_burst_no_ack` | Like `saver_burst`, but FRAME_DONE is ignored (`dropFrameDone`): the 1 s ack timeout paces the burst, so one frame per second |
| `streaming` | Boots in Full (`savedMode` 2): FRAMEs at 10 fps (STREAM_CONTROL changes it) |
| `sos_no_ack` | SOS_EVENT at +1.5 s; SOS_ACK is never accepted; attempts 1..10 (budget per connection), then the "failed" haptic (local log only), back to normal, nothing pending. A drop before that resumes at attempt 1 with a new budget inside the 60 s cap |
| `sos_reconnect` | SOS hold at +1 s and a drop (1011) in the same instant, refused for 3 s; after the reconnect the SOS restarts at attempt 1 (the app must not dedupe by attempt number) |
| `tof_stream` | TOF every 100 ms per side; distance steps 1500 -> 800 -> out of range -> invalid -> 1500 mm |
| `drop_reconnect` | Closes the socket (1011) 4 s after the handshake, refuses connections for 3 s, then handshakes normally again |
| `malformed` | Sends a too-short TOF, unknown type 0x7f, truncated FRAME, empty message and a text frame; connection stays open |
| `silent` | Handshake, then nothing at all and no pongs: the app's 12 s silence detection should fire |
| `tof_approach` | Boots in Saver with the documented per-side trigger (`saverTrigger`): `profile approach` 0.5 s after the first handshake drives the left ToF far > 1.9 m (burst) > 0.4 m > 2.2 m > 1.8 m (no burst, not re-armed) > 2.8 m (re-armed) > 1.5 m (second burst); right stays far. Real 3 s cooldown |
| `capture_no_reply` | Normal, but CAPTURE_REQUEST never gets a FRAME: the app's capture timeout runs |
| `critical_drop` | Battery 4 % at +1 s: STATUS and MODE_STATE(override=2) go out, AP off 300 ms later, refused until `wake`; SOS at +3 s after the next handshake |

Scenario fields (all optional except `name`; defaults in brackets):

| Field | Meaning |
|---|---|
| `savedMode` [none] | Last user mode saved in flash; the glasses boot into it (`cause=boot`). None = Saver. (`initialMode` was renamed and is rejected.) |
| `helloDelayMs` [0], `ackTimeoutMs` [3000] | HELLO delay; glasses close if HELLO_ACK does not come in time |
| `statusIntervalMs` [5000] | Periodic STATUS; 0 disables. Immediate STATUS only on a flag change |
| `tofIntervalMs` [100], `initialTofMm` [65535 = no obstacle] | TOF per side; 0 disables |
| `pingIntervalMs` [5000] | Transport ping; no pong within one more interval -> close 1001. 0 disables |
| `sosIntervalMs` [1000], `sosMaxAttempts` [10], `sosMaxTotalMs` [60000], `sosConnectGraceMs` [5000], `ignoreSosAck` | SOS retransmission per connection, overall cap from the hold, how long a hold with no phone connected waits for a handshake (D2) |
| `criticalApOff` [true], `criticalDropDelayMs` [300] | Critical: AP off this long after STATUS + MODE_STATE |
| `criticalWindowMs` [30000], `criticalWindowSosMaxMs` [60000] | Critical SOS window (D5, one clock): idle close with no SOS; while an SOS is active the idle timer is paused and the window closes at the latest this long after the hold |
| `dropAfterMs`, `downMs` [0], `dropCount` [1], `dropCloseCode` [1011] | Scripted drop after the handshake and the refuse window |
| `burstFrames` [5], `burstIntervalMs` [100], `burstDurationMs` [1000], `frameDoneDelayMs` [0], `burstAckTimeoutMs` [1000], `dropFrameDone` [false] | Saver burst: max frames, minimum gap between frames, window length, delay from FRAME_DONE to the next frame, the glasses' ack timeout (next frame without FRAME_DONE), and ignoring burst FRAME_DONE as if lost |
| `silent`, `stopPongs`, `ignoreCapture` | Fault switches (see the table above) |
| `saverTrigger` [false], `saverTriggerMm` [2000], `saverRearmMm` [2500], `saverCooldownMs` [3000] | Saver burst starts by itself from the reported ToF (spec §4: per side < 2.0 m, re-arm > 2.5 m, cooldown from the burst's end). Needs `tofIntervalMs` > 0 and effective Saver |
| `tofProfiles` | `{"name": {"left": [[atMs, mm], ...], "right": [...]}}`: distance over time per side, linear between keys, last value held; started by `profile <name>` |
| `streamFpsMax` [10], `streamQuality` [12], `caps`, `firmware`, `helloProtocolVersion`, `helloMinCompatible` | HELLO and stream defaults |

A scenario may contain a `script` (`{"atMs": 2000, "cmd": "b triple"}`), run after every handshake with the same
syntax as the console. `"once": true` runs a step only after the first handshake.

## Console commands (stdin)

| Command | Effect |
|---|---|
| `b <single\|double\|triple> [left\|right]` | Emit BUTTON_EVENT (`short` = single). Triple also cycles the mode Home > Saver > Full, also in Low (effective capped to Saver). In Critical a press only wakes the AP / restarts the window's idle timer |
| `sos` | 5 s hold: SOS_EVENT, retransmit every 1 s until SOS_ACK (10 attempts per connection, 60 s overall). With no client or during the handshake it is queued and sent after the next HELLO_ACK; a drop keeps it pending |
| `burst [left\|right\|both]` | Saver burst now (the ToF trigger fired): reason-0 FRAMEs, bit0 on the first, bit1/bit2 for the side(s), the ToF distances of the moment in the header. One frame in flight; the next follows FRAME_DONE (+ `frameDoneDelayMs`, >= `burstIntervalMs` after the last) or `burstAckTimeoutMs` without it. Ends after `burstFrames` or `burstDurationMs`; aborted by a drop or a switch out of Saver (a late FRAME_DONE is then ignored). Refused outside Saver and in Critical |
| `battery <0-100>` | Set battery %; Low < 15 (exit >= 18), Critical < 5 (exit >= 8). STATUS at once only when a flag changes; a plain % change shows up in the next periodic STATUS |
| `drop` | Close the socket now with `dropCloseCode`, refuse connections for `downMs` |
| `tof <mm\|none\|invalid> [left\|right\|both]` | Set the distance. `none` = out of range (status 1, 0xFFFF), `invalid` = status 2, 0xFFFF |
| `silent [ms]` / `resume` | Half-open socket ("real Wi-Fi loss"): the connection stays open, but nothing is read or sent: no close frame, no pongs, no messages (dropped), and new connection attempts hang unanswered. With `ms` it resumes by itself. Library API: `MockServer.goSilent({Duration? duration})`, `resume()`. What the phone sent meanwhile is processed on resume |
| `profile <name\|stop>` | Run a scenario ToF profile (overrides `tof` while running); `stop` returns to the console values |
| `malformed <short\|unknown\|badlen\|empty\|text\|hex HEX>` | Send one spec-violating message; the bytes are logged (`MAL`) |
| `wake` | Button press in Critical: AP on and SOS window open, or restart the idle timer of an open window. `b ...` and `sos` do the same |
| `status` | Print mode, boot mode, battery (% and mV), stream, SOS (idle / active / pending), AP and window, bad captures |
| `help`, `quit` | List commands / stop |

## Decided behaviour (v2.1)

| # | Behaviour in the mock |
|---|---|
| 1 | MODE_SET with `userMode` > 2: mode unchanged, reply with the current MODE_STATE (`cause=sync`) |
| 2 | STREAM_CONTROL values are clamped (fps 1-15, quality 0-63) and the used values echoed in STREAM_STATE |
| 3 | STREAM_CONTROL outside Full: stored, STREAM_STATE `active=0`, no frames; applied when Full starts |
| 4 | Triple: Home > Saver > Full > Home, MODE_STATE `cause=button`; also in Low (effective capped to Saver); ignored in Critical |
| 5 (D1) | `override=1` only when the Low cap really lowers Full to Saver; user Home/Saver in Low: `override=0` (the STATUS `lowBattery` flag is still set). Critical: always `override=2`, `effective=0` (Home), user mode kept |
| 6 (D2) | SOS belongs to the glasses. A hold with no completed handshake waits `sosConnectGraceMs` (5 s) for a phone; none: "failed" haptic (log), no SOS_EVENT, nothing pending. After SOS_EVENT was sent a drop keeps it pending; the next HELLO_ACK restarts it at attempt 1 with a new budget of 10; 60 s overall cap from the hold, then "failed" haptic. The budget is per connection (see 10) |
| 7 | `batteryMv` from the LiPo table (4.20 V = 100 % ... 3.27 V = 0 %, linear between), `lib/battery.dart` |
| 8 | Boots into `savedMode`, Saver when none |
| 9 | Transport ping every 5 s (dart:io `pingInterval`); an unanswered ping closes with 1001. A phone that sends no app messages is not dropped (its pongs are automatic) |
| 10 (D2) | The budget of 10 attempts is per connection. Spent on a stable connection: log "failed haptic", back to normal, nothing pending, a later reconnect sends no SOS. A drop before the ACK: resume at attempt 1 with a new budget inside the 60 s cap; the new budget spent, or the cap spent (also while disconnected): "failed haptic", back to normal |
| 11 (D4) | Critical: STATUS + MODE_STATE(override=2), then AP off after a fixed 300 ms. If an SOS is active the AP stays on until it is ACKed, failed or capped, then off 300 ms later |
| 12 (D5) | Critical SOS window: opened by a press; with no SOS it closes 30 s after the last press or phone message; while an SOS is active the idle timer is paused and the window closes at the latest 60 s after the hold |
| 13 (D6) | Battery >= 8 %: the AP is on again at once, always |
| 13 | AP on again once the battery is >= 8 % |
| 14 (D7) | Critical ignores MODE_SET, CAPTURE_REQUEST, STREAM_CONTROL and FRAME_DONE; the glasses send only STATUS, MODE_STATE, TOF and SOS_EVENT (no BUTTON_EVENT, STREAM_STATE or FRAME, not even at the handshake); HELLO_ACK, SOS_ACK and HAPTIC are served |
| 15 | TOF every 100 ms per side, left then right, also in the Critical window |
| 16 | STATUS every 5 s and at once only when `flags` change |
| 17 | TOF status 1 or 2 always carries 0xFFFF; status 0 never does |
| 18 | Too-short, empty and text frames from the phone are logged and ignored; the socket stays open |
| 19 | Bad CAPTURE_REQUEST (`requestId` 0, `resolution` > 2) ignored and counted (`status`) |
| 20 | `cause=3` when an override starts and ends; the user mode returns |
| 22 | Second HELLO_ACK, unknown FRAME_DONE `seq` and SOS_ACK without a pending SOS are ignored; HELLO_ACK `status=1` closes with 4001 |
| 23 | FRAME_DONE in Full is ignored |
| 24 | CAPTURE_REQUEST in Full: the reply frame goes out between stream frames, the stream does not pause |

## Mock gaps

- Saver bursts start from the `burst` command / script step, or (with `saverTrigger`) from the documented per-side
  trigger. Details the document leaves open are NOT modelled and are listed in `docs/glasses_simulator.md` ("Unspecified
  Saver details"). The camera time between frames is `frameDoneDelayMs`. CAPTURE_REQUEST stays a single reason-2 frame (spec).
- A "drop" (scripted, `drop`, Critical AP off, window close) is a WebSocket close frame (1011). A real Wi-Fi loss or
  AP off has no close frame: use `silent` / `goSilent()` (half-open socket) for that. dart:io cannot send a TCP reset.
  While silent the glasses' own idle rule (Q9) is not applied and a burst or an SOS keeps running into the void.
- FRAME headers carry 0xFFFF for the two ToF distances, except burst frames (the current `tof` values).
- Liveness (#9): dart:io only exposes `pingInterval`. It closes 1001 after **one** ping goes unanswered for one
  interval (5-10 s of silence), not after "2 missed pongs or 12 s without traffic". The mock cannot see incoming
  pings or pongs, so a traffic-based 12 s idle timer would drop a phone that only answers pings.
- Battery (D3): the mock is given a % and derives mV from the table; the firmware filters the cell voltage (pin
  voltage x 2, 10 s median) and derives % from it. The filter and the divider are not modelled.
- SOS hold (D2): the 5 s hold itself is not modelled (the `sos` command is "hold completed"); neither is the press
  that wakes the AP at its start. A hold completing during the handshake and one with no connection are the same
  case here (grace wait). "Failed haptic" is a log line only.
- Critical + SOS (D4/D5): AP-off timing is measured from the end of the SOS; the 300 ms is a timer, not a radio shut
  down. A press during a deferred AP-on period is not modelled (no window is opened, because the AP never went off).
- Haptics have no motors: HAPTIC messages are recorded (`MockServer.haptics`, event `haptic:SIDE:PATTERN:INTENSITY`).

## Run the app against it

```bash
flutter run --dart-define=EYECON_ENV=device --dart-define=EYECON_NET=none --dart-define=EYECON_DEVICE_URI=ws://<pc-ip>:8765/ws
```

(Android emulator: `ws://10.0.2.2:8765/ws`. Allow TCP 8765 in the Windows Firewall for a real phone.)

## Tests

```bash
dart analyze && dart test
```
