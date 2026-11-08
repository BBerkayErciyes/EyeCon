# mock_esp32

PC-side mock of the EyeCon glasses (protocol v2). Handshake, mode flow, streaming, buttons, SOS, battery, TOF and
the fault scenarios are implemented. See `docs/device_mode_mock_plan.md`.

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
| `happy_path` (default) | Normal handshake, Saver mode, STATUS every 5 s |
| `slow_handshake` | HELLO delayed 4 s (override with `--hello-delay-ms <n>`) to exercise the app's 3 s timeout |
| `mode_flow` | Starts in Home; scripted triple presses cycle the mode, then battery 14 -> 4 -> 50 |
| `streaming` | Starts in Full: FRAMEs at 10 fps (STREAM_CONTROL changes it) |
| `sos_no_ack` | SOS_EVENT at +1.5 s; SOS_ACK is never accepted; attempts 1..10, then the mock gives up |
| `tof_stream` | TOF every 50 ms per side; distance steps 1500 -> 800 -> out of range -> invalid -> 1500 mm |
| `drop_reconnect` | Closes the socket (1011) 4 s after the handshake, refuses connections for 3 s, then handshakes normally again |
| `malformed` | Sends a too-short TOF, unknown type 0x7f, truncated FRAME, empty message and a text frame; connection stays open |
| `silent` | Handshake, then nothing at all and no pongs: the app's 12 s silence detection should fire |
| `capture_no_reply` | Normal, but CAPTURE_REQUEST never gets a FRAME: the app's capture timeout runs |
| `critical_drop` | Battery 4 % at +1 s: STATUS and MODE_STATE go out, socket closes at once, AP refuses until `wake`; SOS at +3 s |

Scenario parameters beyond the basics (all in the JSON): `tofIntervalMs` (50), `initialTofMm` (65535 = no obstacle), `dropAfterMs`,
`downMs`, `dropCount` (1), `dropCloseCode` (1011), `silent`, `stopPongs`, `ignoreCapture`, `criticalDropDelayMs`
(0 = "SoftAP off at once"). The drop is a WebSocket close frame, not a TCP reset (dart:io cannot send one).
The spec defines no TOF rate, no drop delay and no SOS window length; see `docs/device_protocol_v2_open_questions.md`.

A scenario may contain a `script` (`{"atMs": 2000, "cmd": "b triple"}`), run after the handshake with the same
syntax as the console.

## Console commands (stdin)

| Command | Effect |
|---|---|
| `b <single\|double\|triple> [left\|right]` | Emit BUTTON_EVENT (`short` = single). Triple also cycles the mode Home > Saver > Full |
| `sos` | Emit SOS_EVENT, retransmit every 1 s until SOS_ACK (max 10 attempts) |
| `battery <0-100>` | Set battery %; Low < 15 (exit >= 18), Critical < 5 (exit >= 8) |
| `tof <mm\|none\|invalid> [left\|right\|both]` | Set the distance. `none` = out of range (status 1, 0xFFFF), `invalid` = status 2, 0xFFFF |
| `malformed <short\|unknown\|badlen\|empty\|text\|hex HEX>` | Send one spec-violating message; the bytes are logged (`MAL`) |
| `wake` | Button press while the AP is off in Critical (`critical_drop`): AP on, SOS window open. `b ...` does the same |
| `status` | Print mode, battery, stream and SOS state |
| `help`, `quit` | List commands / stop |

## Run the app against it

```bash
flutter run --dart-define=EYECON_ENV=device --dart-define=EYECON_NET=none --dart-define=EYECON_DEVICE_URI=ws://<pc-ip>:8765/ws
```

(Android emulator: `ws://10.0.2.2:8765/ws`. Allow TCP 8765 in the Windows Firewall for a real phone.)

## Tests

```bash
dart analyze && dart test
```
