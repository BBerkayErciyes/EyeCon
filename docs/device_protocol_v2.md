# EyeCon Glasses ↔ Phone Protocol (v2) — DRAFT

Status: planning document. Supersedes `device_protocol.md` (v1) once implemented.
v1 and v2 are **not** interoperable (topology is reversed), so v2 sets `minCompatible = 2`.

## 1. Topology and transport

| Item | v1 (current) | v2 |
|---|---|---|
| Wi-Fi | Phone hotspot; ESP32 is station | **ESP32 SoftAP**, SSID `EyeCon-<last 2 MAC bytes hex>`, WPA2-PSK, channel fixed (e.g. 6), `max_connection = 1` |
| WebSocket | Phone = server, ESP32 = client | **ESP32 = server**, phone = client: `ws://192.168.4.1:8765/ws` |
| Discovery | `WiFi.gatewayIP()` | None; address is constant |
| Frames | Binary only, `[type:1][payload]`, little-endian | Unchanged |
| Keep-alive | Both sides ping | Phone pings every 5 s; ESP32 treats 2 missed pongs (or no traffic for 12 s) as client gone |
| Second client | Newest replaces oldest | Same: a new connection replaces the old one (old socket may be half-open after a Wi-Fi drop) |

PSK provisioning (how the phone learns the SSID/PSK) is outside the wire protocol; see
`architecture_plan.md` §5 (printed label / QR → `Device` row, PSK kept in the OS secure store).

Distance fields: `0xFFFF` = no reading. Device clock `deviceMs` is diagnostic only (unchanged from v1).

## 2. Message table

### 2.1 Glasses → phone

| Type | Name | Payload (after the type byte) | Notes |
|---|---|---|---|
| `0x01` | HELLO | `u8 protoVersion`, `u8 minCompatible`, `u16 caps`, `utf8 firmware` | First message on every connection. `caps`: bit0 camera, bit1 tofLeft, bit2 tofRight, bit3 battery, bit4 buttons |
| `0x02` | TOF | `u8 side`, `u8 status`, `u16 mm`, `u32 deviceMs` | Unchanged. Sent in **all** modes while a client is connected |
| `0x03` | FRAME | `u32 seq`, `u32 deviceMs`, `u16 tofLeftMm`, `u16 tofRightMm`, `u16 width`, `u16 height`, **`u8 reason`**, **`u8 flags`**, **`u16 requestId`**, `JPEG…` | Header is 21 bytes incl. type (was 17). `reason`: 0 saver burst, 1 full stream, 2 on-demand capture. `flags` (Saver bursts): bit0 first frame of a burst, bit1 left side triggered, bit2 right side triggered. `requestId` echoes CAPTURE_REQUEST (0 otherwise) |
| `0x04` | STATUS | `u8 batteryPct` (255 = unknown), `u8 flags`, `i8 rssiDbm`, `u16 batteryMv` (0 = unknown), `u16 framesDropped` | Every 5 s **and** immediately when `flags` change. `flags`: bit0 charging, bit1 lowBattery, bit2 critical, bit3 cameraReady, bit4 tofLeftOk, bit5 tofRightOk. `framesDropped` = cumulative sender-side drops (wraps) |
| `0x05` | MODE_STATE | `u8 userMode`, `u8 override`, `u8 effectiveMode`, `u8 cause` | Authoritative. Sent on handshake completion and on every change. Modes: 0 Home, 1 Saver, 2 Full. `override`: 0 none, 1 lowBattery, 2 critical, 3 offlineReflex (reserved: cannot occur while a client is connected; used only in logs). `cause`: 0 boot, 1 phone, 2 button, 3 override, 4 sync |
| `0x06` | BUTTON_EVENT | `u8 button` (0 left, 1 right; identical function), `u8 gesture`, `u32 deviceMs` | `gesture`: 0 single, 1 double, 2 triple. Triple is also acted on by firmware (mode cycle) and reported for logging. 5 s hold is **not** a gesture here; it is SOS_EVENT |
| `0x07` | SOS_EVENT | `u8 attempt` (1-based), `u32 deviceMs` | Sent when a hold reaches 5 s; retransmitted every 1 s until SOS_ACK (max 10 attempts) |
| `0x08` | STREAM_STATE | `u8 active`, `u8 fpsMax`, `u8 jpegQuality` | Reply to STREAM_CONTROL and on Full entry/exit. Informational |

### 2.2 Phone → glasses

| Type | Name | Payload | Notes |
|---|---|---|---|
| `0x80` | HELLO_ACK | `u8 protoVersion`, `u8 minCompatible`, `u8 status` | `status`: 0 accepted, 1 rejected (phone judged device incompatible) |
| `0x81` | HAPTIC | `u8 side`, `u8 pattern`, `u8 intensity`, `u16 durationMs` | Unchanged. Never suppresses the firmware reflex |
| `0x82` | CAPTURE_REQUEST | `u8 resolution` (0 QVGA, 1 VGA, 2 SVGA), **`u16 requestId`** (≥1) | One frame, `reason = 2`, echoing `requestId`. Allowed in every mode except Critical (§4). In Full, the stream pauses briefly while the resolution is switched |
| `0x83` | FRAME_DONE | `u32 seq` | **Saver and on-demand frames only.** Ignored in Full |
| `0x84` | MODE_SET | `u8 userMode` | Request. The glasses answer with MODE_STATE; the phone UI changes only on that reply (no optimistic update) |
| `0x85` | STREAM_CONTROL | `u8 paused`, `u8 fpsMax` (1–15), `u8 jpegQuality` (0–63) | Full only; resolution is fixed at 640×480. Lets the phone throttle when inference falls behind or the app is backgrounded |
| `0x86` | SOS_ACK | `u8 outcome` | 0 call placed, 1 awaiting user confirmation (iOS), 2 failed / no verified contact. Glasses play a distinct haptic pattern per outcome and stop retransmitting |

Enums `side`, `status`, `pattern` are unchanged from v1.

## 3. Versioning and handshake

Versioning rules:

- `protoVersion` is a single integer, bumped on any change a v(N-1) peer cannot tolerate.
- `minCompatible` is the lowest peer version this side still speaks. v2 sends `protoVersion=2, minCompatible=2`.
- Compatible ⇔ `peer.protoVersion >= self.minCompatible` **and** `self.protoVersion >= peer.minCompatible`. Both sides evaluate independently.
- Additive changes within a version: new message types and extra trailing payload bytes. Receivers **must** ignore unknown types (count them, do not error) and accept longer-than-expected payloads. A known type that is too short is a protocol error (reported, connection stays open).

Handshake (per connection):

```
phone                               glasses
  | --- WS connect ----------------> |
  | <-------------------- HELLO ---- |   glasses: only HELLO may be sent until HELLO_ACK(ok)
  |  check compatibility             |
  | --- HELLO_ACK(status) ---------> |   glasses: check compatibility too
  | <---- MODE_STATE(cause=boot|sync)|   then STATUS, STREAM_STATE, TOF flow starts
  | --- MODE_SET (only if cause=boot, restore persisted mode)
```

- **Mismatch:** whichever side detects it sends HELLO_ACK(status=1) (phone) or closes (glasses), then closes the WS with code **4001** `protocol_mismatch`. The phone surfaces `DeviceConnectionState.incompatible` (spoken: "update the app / the glasses") and does not reconnect-loop; it retries only after an app update or manual retry. The glasses play an error haptic and keep their reflex running.
- **Timeout:** no HELLO_ACK within 3 s → glasses close the socket. No HELLO within 3 s → phone closes and retries with back-off.
- Messages other than HELLO/HELLO_ACK received before the handshake completes are dropped.
- `cause=boot` in MODE_STATE means the glasses rebooted since the last session; the phone restores `UserSettings.lastUserMode` with MODE_SET. Otherwise the glasses' mode is adopted as is (button presses during an offline grace period are not overwritten).
- The reflex and motors never depend on the handshake.

## 4. Behaviour per effective mode

| Effective mode | Camera | TOF stream | Frame trigger | Flow control |
|---|---|---|---|---|
| **Home** | Off (warm-standby for on-demand capture) | Yes | CAPTURE_REQUEST only | One frame in flight, FRAME_DONE-acked |
| **Saver** | On demand | Yes | **Per side**: trigger when that side's ToF < 2.0 m, re-arm after > 2.5 m; a **time-based burst (~1 s, `kBurstDurationMs`)**; 3 s cooldown per side | **Ack-based**: ≤1 frame in flight, frames paced by FRAME_DONE (or 1 s timeout) for the duration of the burst; frame count depends on throughput |
| **Full** | Continuous 640×480 | Yes | None; `fpsMax` default 10 | **No ack. Sender drops** (below) |
| LowBattery (<15 %) | Full is capped to Saver | Yes | as Saver | as Saver |
| Critical (<5 %) | Off; **SoftAP off at once** (CriticalStandby, light sleep). Only the obstacle warning remains | No (no client). A button press opens an **SOS-only window** (AP on) | None | n/a |
| Offline-Reflex | Off, SoftAP off after 2 min without a client, light sleep between ToF readings | No (nobody to send to) | None | n/a. Reflex + motors only. A button press wakes, re-enables the AP and restores the previous user mode |

Full-mode backpressure (all on the glasses; the phone sends nothing per frame):

1. The camera task writes into a **single-slot mailbox** (newest wins); older unsent frames are overwritten and counted in `framesDropped`.
2. The network task sends a frame only if the previous send has completed and the TCP send buffer can take it; otherwise that frame is dropped, not queued.
3. After `kFullDropStreak` (proposal: 5) consecutive drops, the glasses lower `fpsMax` one step (floor 3) and raise it again after a clean 5 s. The phone may also steer this with STREAM_CONTROL.
4. Phone side: every frame goes into `LatestFrameSlot`; the detector only ever sees the newest. No FRAME_DONE is sent.

Saver/on-demand ack rules are the v1 rules (≤1 in flight, 1 s timeout, in-flight state cleared on reconnect). A Saver burst is a ~1 s window in which frames go out back to back as acks arrive; the cooldown (3 s per side) starts when the burst ends.

Critical SOS window: after a button wake the AP is on, but `MODE_SET` and `CAPTURE_REQUEST` are ignored (no reply, no frame); only SOS_EVENT/SOS_ACK, TOF, STATUS, MODE_STATE and HAPTIC are served. MODE_STATE then reports `override=2`.

Hysteresis, cooldown and battery thresholds are **firmware constants**, not wire parameters.
Battery thresholds are from the SRS; the exit hysteresis values are a proposal: Low enters <15 %, exits ≥18 %; Critical enters <5 %, exits ≥8 %.

## 5. Safety invariants (unchanged by v2)

- The ToF reflex (<0.5 m on, 0.6 m off) runs in the safety task and is independent of Wi-Fi, mode, handshake and battery override.
- HAPTIC commands are dropped when the connection ends; the reflex continues.
- Buttons are sampled in the safety task, so the 5 s SOS hold works even if the network task is blocked.
- In OfflineReflex and CriticalStandby the safety task still ranges ToF (light sleep only between readings, never while a motor is active) and either button wakes it. The waking press is not reported as a gesture; if it continues to 5 s, SOS_EVENT is sent.

## 6. v1 → v2 delta (for implementers)

| Area | Change |
|---|---|
| HELLO | +`minCompatible`, +`caps`; real version check; HELLO_ACK added |
| FRAME | +`reason`, `flags`, `requestId` (21-byte header) |
| STATUS | 3 → 8 bytes (flags, mV, framesDropped) |
| New | MODE_STATE, BUTTON_EVENT, SOS_EVENT, STREAM_STATE / MODE_SET, STREAM_CONTROL, SOS_ACK |
| CAPTURE_REQUEST | +`requestId` (fixes OCR taking an unrelated streamed frame in Full mode) |
| FRAME_DONE | Ignored in Full |
| Roles | Phone = WS client, glasses = server |
