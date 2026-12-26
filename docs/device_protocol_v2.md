# EyeCon Glasses ↔ Phone Protocol (v2) — DRAFT

Status: planning document. Supersedes `device_protocol.md` (v1) once implemented.
v2.1 (2026-11-08): behaviour decisions added in §7 (open questions Q1–Q24 of `device_protocol_v2_open_questions.md`).
The wire format and message layouts are unchanged. The firmware owner can object until 2026-11-13.
v1 and v2 are **not** interoperable (topology is reversed), so v2 sets `minCompatible = 2`.

## 1. Topology and transport

| Item | v1 (current) | v2 |
|---|---|---|
| Wi-Fi | Phone hotspot; ESP32 is station | **ESP32 SoftAP**, SSID `EyeCon-<last 2 MAC bytes hex>`, WPA2-PSK, channel fixed (e.g. 6), `max_connection = 1` |
| WebSocket | Phone = server, ESP32 = client | **ESP32 = server**, phone = client: `ws://192.168.4.1:8765/ws` |
| Discovery | `WiFi.gatewayIP()` | None; address is constant |
| Frames | Binary only, `[type:1][payload]`, little-endian | Unchanged |
| Keep-alive | Both sides ping | Phone pings every 5 s; ESP32 also sends a WS ping every 5 s. Any WebSocket frame from the phone (including ping/pong) resets the ESP32's 12 s timer. 2 missed pongs or 12 s silence = client gone, close code **1001** (§7 Q9) |
| Second client | Newest replaces oldest | Same: a new connection replaces the old one (old socket may be half-open after a Wi-Fi drop) |

PSK provisioning (how the phone learns the SSID/PSK) is outside the wire protocol; see
`architecture_plan.md` §5 (printed label / QR → `Device` row, PSK kept in the OS secure store).

SSID letter case (decision 2026-11-08, D11): the hex digits in `EyeCon-<last 2 MAC bytes hex>` are **upper case**
(e.g. `EyeCon-A1B2`; the prefix stays `EyeCon`). SSIDs are case-sensitive. With manual entry the app uses the SSID
exactly as typed; when the join fails it SHOULD remind the user that letter case matters. Documented only: the app
does not show that reminder yet.

Distance fields: `0xFFFF` = no reading. Device clock `deviceMs` is diagnostic only (unchanged from v1).

## 2. Message table

### 2.1 Glasses → phone

| Type | Name | Payload (after the type byte) | Notes |
|---|---|---|---|
| `0x01` | HELLO | `u8 protoVersion`, `u8 minCompatible`, `u16 caps`, `utf8 firmware` | First message on every connection. `caps`: bit0 camera, bit1 tofLeft, bit2 tofRight, bit3 battery, bit4 buttons |
| `0x02` | TOF | `u8 side`, `u8 status`, `u16 mm`, `u32 deviceMs` | Unchanged layout. Sent in Saver and Full while a client is connected (also in the Critical SOS window), and **never while the user mode is Home**: each side every **100 ms** (20 messages/s total), also when the value is unchanged (§7 Q15). `status` 1 or 2 always carries `mm = 0xFFFF`; `status` 0 never does; sensor error = `status` 2 (§7 Q15, Q17) |
| `0x03` | FRAME | `u32 seq`, `u32 deviceMs`, `u16 tofLeftMm`, `u16 tofRightMm` (both `0xFFFF` while the user mode is Home), `u16 width`, `u16 height`, **`u8 reason`**, **`u8 flags`**, **`u16 requestId`**, `JPEG…` | Header is 21 bytes incl. type (was 17). `reason`: 0 saver burst, 1 full stream, 2 on-demand capture. `flags` (Saver bursts): bit0 first frame of a burst, bit1 left side triggered, bit2 right side triggered. `requestId` echoes CAPTURE_REQUEST (0 otherwise) |
| `0x04` | STATUS | `u8 batteryPct` (255 = unknown), `u8 flags`, `i8 rssiDbm`, `u16 batteryMv` (0 = unknown), `u16 framesDropped` | Every 5 s **and** immediately when `flags` change; a change of `batteryPct` alone does **not** trigger a STATUS (§7 Q16). `batteryMv` = measured battery voltage, `batteryPct` = from the LiPo table with a 10 s median filter (§7 Q7). `flags`: bit0 charging, bit1 lowBattery, bit2 critical, bit3 cameraReady, bit4 tofLeftOk, bit5 tofRightOk. `framesDropped` = cumulative sender-side drops (wraps) |
| `0x05` | MODE_STATE | `u8 userMode`, `u8 override`, `u8 effectiveMode`, `u8 cause` | Authoritative. Sent on handshake completion and on every change. Modes: 0 Home, 1 Saver, 2 Full. `override`: 0 none, 1 lowBattery, 2 critical, 3 offlineReflex (reserved: cannot occur while a client is connected; used only in logs). `cause`: 0 boot, 1 phone, 2 button, 3 override (start **and** end of an override, §7 Q20), 4 sync (also the reply to an invalid MODE_SET, §7 Q1) |
| `0x06` | BUTTON_EVENT | `u8 button` (0 left, 1 right; identical function), `u8 gesture`, `u32 deviceMs` | `gesture`: 0 single, 1 double, 2 triple. Triple is also acted on by firmware (mode cycle on the user mode: Home → Saver → Full → Home; ignored in the Critical window, §7 Q4) and reported for logging. 3 s hold is **not** a gesture here; it is SOS_EVENT |
| `0x07` | SOS_EVENT | `u8 attempt` (1-based), `u32 deviceMs` | Sent when a hold reaches 3 s; retransmitted every 1 s until SOS_ACK (max 10 attempts per connection). A pending SOS survives a drop and restarts at attempt 1 after the next HELLO_ACK; overall cap 60 s from the 3 s hold. The budget of 10 is per connection: 10 attempts without ACK on one connection end the SOS with the "failed" haptic, nothing stays pending. The phone must not use `attempt` to detect duplicates (§7 Q6, Q10) |
| `0x08` | STREAM_STATE | `u8 active`, `u8 fpsMax`, `u8 jpegQuality` | Reply to STREAM_CONTROL and on Full entry/exit. Informational |

### 2.2 Phone → glasses

| Type | Name | Payload | Notes |
|---|---|---|---|
| `0x80` | HELLO_ACK | `u8 protoVersion`, `u8 minCompatible`, `u8 status` | `status`: 0 accepted, 1 rejected (phone judged device incompatible) |
| `0x81` | HAPTIC | `u8 side`, `u8 pattern`, `u8 intensity`, `u16 durationMs` | Unchanged. Never suppresses the firmware reflex |
| `0x82` | CAPTURE_REQUEST | `u8 resolution` (0 QVGA, 1 VGA, 2 SVGA; 3 UXGA 1600x1200 is a **proposal**, one frame for text reading, older firmware sends no reply), **`u16 requestId`** (≥1) | One frame, `reason = 2`, echoing `requestId`. Allowed in every mode except Critical (§4). In Full, the reply frame is sent as soon as it is ready; stream frames may come before and after it; the stream pause, if any, is at most one frame period (§7 Q24). Invalid arguments or a camera failure: no reply (§7 Q19) |
| `0x83` | FRAME_DONE | `u32 seq` | **Saver and on-demand frames only.** The phone never sends it in Full (also not for on-demand frames). The glasses ignore a FRAME_DONE for a `seq` they are not waiting for (§7 Q23) |
| `0x84` | MODE_SET | `u8 userMode` | Request. The glasses answer with MODE_STATE; the phone UI changes only on that reply (no optimistic update). `userMode` > 2: mode unchanged, reply with the current MODE_STATE `cause=sync` (§7 Q1) |
| `0x85` | STREAM_CONTROL | `u8 paused`, `u8 fpsMax` (1–15), `u8 jpegQuality` (0–63) | Applies to Full; resolution is fixed at 640×480. Lets the phone throttle when inference falls behind or the app is backgrounded. Out-of-range values are clamped and STREAM_STATE echoes the values really used (§7 Q2). Outside Full: accepted and stored, STREAM_STATE `active=0`, applied when Full starts (§7 Q3) |
| `0x86` | SOS_ACK | `u8 outcome` | 0 call placed, 1 awaiting user confirmation (iOS), 2 failed / no verified contact / Android without CALL_PHONE (the phone only opens the dialer best effort; outcome 1 is reserved for the real iOS confirmation path; wire format unchanged). Glasses play a distinct haptic pattern per outcome and stop retransmitting. An SOS_ACK with no SOS pending is ignored (§7 Q22) |

Enums `side`, `status`, `pattern` are unchanged from v1.

## 3. Versioning and handshake

Versioning rules:

- `protoVersion` is a single integer, bumped on any change a v(N-1) peer cannot tolerate.
- `minCompatible` is the lowest peer version this side still speaks. v2 sends `protoVersion=2, minCompatible=2`.
- Compatible ⇔ `peer.protoVersion >= self.minCompatible` **and** `self.protoVersion >= peer.minCompatible`. Both sides evaluate independently.
- Additive changes within a version: new message types and extra trailing payload bytes. Receivers **must** ignore unknown types (count them, do not error) and accept longer-than-expected payloads. A known type that is too short is a protocol error (reported, connection stays open). The glasses treat empty messages and text frames the same way: ignore, log, never close (§7 Q18).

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
- Messages other than HELLO/HELLO_ACK received before the handshake completes are dropped. A second HELLO_ACK on the same connection is ignored (§7 Q22).
- An SOS hold that reaches 3 s during the handshake is queued and sent right after HELLO_ACK(ok) (§7 Q6).
- At boot the glasses start in the last user mode saved in flash, or Saver if none (§7 Q8).
- `cause=boot` in MODE_STATE means the glasses rebooted since the last session; the phone restores `UserSettings.lastUserMode` with MODE_SET. Otherwise the glasses' mode is adopted as is (button presses during an offline grace period are not overwritten).
- The reflex and motors never depend on the handshake.

## 4. Behaviour per effective mode

| Effective mode | Camera | TOF stream | Frame trigger | Flow control |
|---|---|---|---|---|
| **Home** | Off (warm-standby for on-demand capture) | **No. No obstacle warning at all** (team decision 2026-12-26): no reflex, motors stopped, no TOF messages, `0xFFFF` in both FRAME ToF fields. Buttons, SOS, capture on request, STATUS and HAPTIC keep working | CAPTURE_REQUEST only | One frame in flight, FRAME_DONE-acked |
| **Saver** | On demand | Yes | **Per side**: trigger when that side's ToF < 2.0 m, re-arm after > 2.5 m; a **time-based burst (~1 s, `kBurstDurationMs`)**; 3 s cooldown per side | **Ack-based**: ≤1 frame in flight, frames paced by FRAME_DONE (or 1 s timeout) for the duration of the burst; frame count depends on throughput |
| **Full** | Continuous 640×480 | Yes | None; `fpsMax` default 10 | **No ack. Sender drops** (below) |
| LowBattery (<15 %) | Full is capped to Saver (`override=1`, user mode kept; triple still cycles the user mode, §7 Q4) | Yes | as Saver | as Saver |
| Critical (<5 %) | Off; `effectiveMode=0` (Home), `override=2`, user mode kept (§7 Q5). One best-effort STATUS + MODE_STATE(override=2), then **SoftAP off within a fixed 300 ms** (CriticalStandby, light sleep, §7 Q11). Only the obstacle warning remains (none if the user mode is Home) | No (no client). A button press opens an **SOS-only window** (AP on, §7 Q12) | None | n/a |
| Offline-Reflex | Off, SoftAP off after 2 min without a client (also counted from boot), in every user mode; light sleep between ToF readings (**not implemented yet** in `glasses_v2_bridge`) | No (nobody to send to) | None | n/a. Reflex + motors only (no reflex if the user mode is Home). A button press wakes, re-enables the AP and restores the previous user mode. One haptic pulse when the AP goes off, two when it comes back |

Full-mode backpressure (all on the glasses; the phone sends nothing per frame):

1. The camera task writes into a **single-slot mailbox** (newest wins); older unsent frames are overwritten and counted in `framesDropped`.
2. The network task sends a frame only if the previous send has completed and the TCP send buffer can take it; otherwise that frame is dropped, not queued.
3. After `kFullDropStreak` (proposal: 5) consecutive drops, the glasses lower `fpsMax` one step (floor 3) and raise it again after a clean 5 s. The phone may also steer this with STREAM_CONTROL.
4. Phone side: every frame goes into `LatestFrameSlot`; the detector only ever sees the newest. No FRAME_DONE is sent.

Saver/on-demand ack rules are the v1 rules (≤1 in flight, 1 s timeout, in-flight state cleared on reconnect). A Saver burst is a ~1 s window in which frames go out back to back as acks arrive; the cooldown (3 s per side) starts when the burst ends.

Critical SOS window: after a button wake the AP is on, but `MODE_SET`, `CAPTURE_REQUEST`, `STREAM_CONTROL` and `FRAME_DONE` are ignored (no reply, no frame, no state change); only HELLO/HELLO_ACK, SOS_EVENT/SOS_ACK, TOF, STATUS, MODE_STATE and HAPTIC are served (§7 Q14). MODE_STATE then reports `override=2`. Triple press is ignored (§7 Q4). The window stays open while an SOS is active (at most 60 s) and closes 30 s after the last press or traffic (§7 Q12). Critical exit (≥8 %) switches the AP on again, at once if an SOS is active (§7 Q13).

Hysteresis, cooldown and battery thresholds are **firmware constants**, not wire parameters.
Battery thresholds are from the SRS; the exit hysteresis values are decided (§7 Q21): Low enters <15 %, exits ≥18 %; Critical enters <5 %, exits ≥8 % into Low (Low then exits at ≥18 %).

## 5. Safety invariants (unchanged by v2)

- The ToF reflex (<0.5 m on, 0.6 m off) runs in the safety task and is independent of Wi-Fi, handshake and battery override. It depends on the **user** mode only: off in Home, on in Saver and Full (never gated on the effective mode, so a battery override cannot turn it off).
- HAPTIC commands are dropped when the connection ends; the reflex continues.
- Buttons are sampled in the safety task, so the 3 s SOS hold works even if the network task is blocked.
- In OfflineReflex and CriticalStandby the safety task still ranges ToF (light sleep only between readings, never while a motor is active) and either button wakes it. The waking press is not reported as a gesture, and neither are further taps of the same tap sequence (a triple click while asleep only wakes); if it continues to 3 s, SOS_EVENT is sent.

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

## 7. Behavior decisions (v2.1)

Decided by the app-side owner on 2026-11-08; the firmware owner can object until 2026-11-13, after that they stand.
The SRS (`SRS_EYECON.pdf`, outside the repo) takes precedence over any line here. Revised on 2026-11-08 (D1-D9): Q4/Q5, Q6, Q7, Q10-Q14
below; points where the system now differs from the SRS are listed for the SRS owner in `srs_v1_1_notes.md`. "Qn" = question n in `device_protocol_v2_open_questions.md`.
**MUST** / **SHOULD** as in RFC 2119. No message layout changes. The firmware checklist is
`firmware_requirements_from_decisions.md`.

### 7.1 Handshake, liveness, bad input

- **Q9** The glasses MUST reset their 12 s idle timer on every WebSocket frame from the phone, ping and pong included. The glasses MUST send a WebSocket ping every 5 s and MUST close with code **1001** after 2 missed pongs or 12 s without any frame from the phone.
- **Q18** The glasses MUST ignore and log malformed phone frames (unknown type, too-short known type, empty message, text frame) and MUST NOT close the connection for them.
- **Q22** The glasses MUST ignore a second HELLO_ACK on the same connection, a FRAME_DONE for an unknown `seq`, and an SOS_ACK with no SOS pending. On HELLO_ACK `status=1` the glasses MUST close with code **4001**.

### 7.2 Modes

- **Q1** On MODE_SET with `userMode` > 2 the glasses MUST NOT change mode and MUST reply with the current MODE_STATE, `cause=4` (sync).
- **Q4** Triple press MUST cycle the **user mode** Home → Saver → Full → Home. In LowBattery the cycle is the same; the effective mode MUST stay capped at Saver and the user mode MUST be kept. In the Critical window triple press MUST be ignored.
- **Q5 (D1)** `override=1` MUST be reported only when the Low cap actually changes the effective mode (user Full → effective Saver). With user mode Home or Saver in LowBattery the glasses MUST report `override=0`. In Critical the glasses MUST always report `override=2`, `effectiveMode=0` (Home), and keep the user mode.
- **Q8** At boot the glasses MUST start in the last user mode saved in flash, or Saver if none. They MUST write the mode to flash only after it has been stable for 5 s. LowBattery and Critical MUST still cap the effective mode after boot.
- **Q20** MODE_STATE MUST carry `cause=3` both when an override starts and when it ends. When the override ends, the user mode MUST come back without a MODE_SET from the phone (in Full, the stream restarts).

### 7.3 Streaming and capture

- **Q2** The glasses MUST clamp out-of-range STREAM_CONTROL values (`fpsMax` 1–15, `jpegQuality` 0–63), and STREAM_STATE MUST echo the values really used.
- **Q3** Outside Full the glasses MUST accept and store STREAM_CONTROL, reply STREAM_STATE `active=0`, and apply the stored values when Full starts.
- **Q19** On a CAPTURE_REQUEST with invalid arguments (`requestId=0`, `resolution` > 2) or on a camera failure the glasses MUST send nothing and SHOULD count the event. The phone's capture timeout (2 s for recognition, 4 s for text reading) covers this case.
- **Q23** The phone MUST NOT send FRAME_DONE in Full (also not for on-demand frames). The glasses MUST ignore a FRAME_DONE for a `seq` they are not waiting for (no error, no state change).
- **Q24** In Full the glasses MUST send the capture reply frame as soon as it is ready; stream frames MAY come before and after it; the stream pause, if any, MUST be at most one frame period. The firmware owner states the measured value.

### 7.4 Battery and STATUS

- **Q7 (D3)** `batteryMv` MUST be the **filtered** cell voltage (pin voltage × 2 through the SRS 1:2 divider). `batteryPct` MUST be derived from the same filtered voltage (10 s median) with a LiPo table. Low (<15 %), Critical (<5 %) and the exits (18 %, 8 %) apply to this filtered percent. Starting table (1S LiPo, linear between points, to be calibrated on the real cell and under load):

  | V | 4.20 | 4.11 | 4.02 | 3.95 | 3.87 | 3.84 | 3.80 | 3.77 | 3.73 | 3.71 | 3.69 | 3.61 | 3.27 |
  |---|---|---|---|---|---|---|---|---|---|---|---|---|---|
  | % | 100 | 90 | 80 | 70 | 60 | 50 | 40 | 30 | 20 | 15 | 10 | 5 | 0 |

- **Q16** STATUS MUST be sent every 5 s and on a `flags` change; it MUST NOT be sent for a `batteryPct` change alone. The phone MUST NOT rely on an immediate percentage update.
- **Q21** The thresholds are confirmed: Low enters <15 %, exits ≥18 %; Critical enters <5 %, exits ≥8 % into Low.

### 7.5 Critical and the SOS window

- **Q11 (D4)** On entering Critical the glasses MUST send one STATUS and one MODE_STATE(`override=2`) best effort, then MUST switch the SoftAP off within a fixed 300 ms after the last MODE_STATE. If an SOS is active when Critical starts, the AP MUST stay on until the SOS is ACKed, failed, or the 60 s cap runs out, and then MUST go off within 300 ms.
- **Q12 (D5)** One clock. With no SOS the SOS window MUST close 30 s after the last press or traffic. While an SOS is active the 30 s idle timer MUST be paused, and the window MUST close at the latest 60 s after the SOS hold completed. The phone MUST retry the connection every 2 s (up to 60 s) while the last MODE_STATE it saw had `override=2`.
- **Q13 (D6)** When Critical exits (battery ≥8 %) the glasses MUST switch the AP on at once, always.
- **Q14 (D7)** In the Critical window the glasses MUST send only STATUS, MODE_STATE, TOF and SOS_EVENT: no BUTTON_EVENT, no STREAM_STATE, no FRAME. They MUST ignore MODE_SET, CAPTURE_REQUEST, STREAM_CONTROL and FRAME_DONE, and MUST serve HELLO/HELLO_ACK, SOS_ACK and HAPTIC (list in §4).

### 7.6 SOS

- **Q6 (D2, replaces the 30 s episode rule)**
  - *Glasses, no phone at hold completion:* if no phone is connected when the 3 s hold completes, the glasses MUST wait up to 5 s for a connection (handshake in progress, or a Wi-Fi blip). If none arrives they MUST play the "failed" haptic, place no call and keep nothing pending (SRS UC-02 2a). A hold completing during the handshake is sent after HELLO_ACK(ok).
  - *Glasses, drop after SOS_EVENT:* if the link drops after SOS_EVENT was sent but before SOS_ACK arrived, the SOS stays pending: after the next HELLO_ACK(ok) it MUST restart at attempt 1 with a new budget of 10 attempts. The overall cap is 60 s from the moment the hold reached 3 s; when it runs out, or when the new budget of 10 is spent on the new connection, the glasses MUST play the "failed" haptic and stop.
  - *Phone, duplicates:* an SOS_EVENT is a **duplicate** iff an SOS episode exists AND (its SOS_ACK has not been sent yet on the CURRENT connection OR fewer than 3 s have passed since it was sent). A duplicate MUST NOT place a second call and MUST receive the same SOS_ACK outcome again. Any other SOS_EVENT is a **new SOS** and MUST place a new call (SRS UC-02 4a: another 3 s hold calls again). A call still in progress counts as "ACK not sent yet". The phone MUST NOT use `attempt` to detect duplicates.
- **Q6 amendment (team decision 2026-12-26):** an SOS that starts after Offline-Reflex, before the phone is back, waits up to **60 s** for a connection (not 5 s); the cap from the hold is then 70 s so the 10 attempts still fit. While no phone is connected the glasses play three short ticks every 3 s; if the wait runs out they play the "failed" haptic. The phone announces an SOS_EVENT that arrives within 3 s of a new connection as pending, and calls after that sentence was spoken (at most 5 s later).
- **Q10 (D2)** The budget of 10 SOS_EVENT attempts is PER CONNECTION. After 10 attempts without SOS_ACK on a stable connection the glasses MUST stop sending, play the "failed" haptic (the outcome 2 pattern), return to normal operation and keep nothing pending (a later reconnect sends no SOS). If the connection drops before the SOS_ACK, the SOS resumes after the next HELLO_ACK at attempt 1 with a new budget of 10, inside the 60 s cap from the hold; when the cap runs out, or the new budget is spent on the new connection, the glasses MUST play the failed haptic and stop. The phone adds no timer of its own.

### 7.7 ToF

- **Q15** Except while the user mode is Home (then they MUST send none, §4), the glasses MUST send a TOF message for each side every 100 ms (20 messages/s in total), also when the value has not changed, and MUST use `status=2` on a sensor error. The radio budget together with the Full stream (10 fps JPEG) is measured on hardware.
- **Q17** A TOF message with `status` 1 or 2 MUST carry `mm = 0xFFFF`; a message with `status` 0 MUST NOT.

### 7.8 App-side decisions (capture timeout, battery warnings, STREAM_CONTROL, SSID case, MODE_SET reply)

- **D8** The app's object recognition capture timeout is 2 s, aligned with the SRS transfer target; text reading keeps 4 s. Not measured on hardware (see `srs_v1_1_notes.md`).
- **D9** In device mode the phone's battery warnings MUST follow the glasses' flags: STATUS `lowBattery` / `critical` and MODE_STATE `override`. The app's own 15 % / 5 % thresholds are only a fallback when the glasses send no flags.
- **D10 (2026-11-08, STREAM_CONTROL)** The app does not throttle the stream with STREAM_CONTROL in this iteration. Reason: on Android a foreground service and a wake lock keep the app running, so no throttling in the background is needed. iOS and the case where analysis cannot keep up are revisited in the second term. Difference from §2.2: the text there ("lets the phone throttle when inference falls behind or the app is backgrounded") describes what the message allows; it is unchanged, but the app does not use it yet. The firmware MUST still implement STREAM_CONTROL as specified (Q2, Q3). **Superseded in part by D10b.**
- **D10b (2026-12-11, STREAM_CONTROL from the app)** The app now sends STREAM_CONTROL itself, but only to set its requested rate, not to throttle: `paused=0`, `fpsMax` = requested (default 15; developer screen offers 5 / 10 / 15), `jpegQuality` = the value the glasses last reported in STREAM_STATE (if none arrives within 1.5 s of connecting: 12, the bench firmware default; the app does not choose a quality). Sent once per (re)connection, after the first STREAM_STATE, and once when the user changes the rate. Never sent during the Critical SOS window (the glasses ignore it there; a pending request goes out once the window closes) and never in reply to a later STREAM_STATE, so a lower effective rate (thermal 5 fps cap, drop streak) is shown, not fought: no loop. The choice is kept in memory only (persisting it would need a settings schema bump). Code: `mobile_app/lib/application/device/stream_rate_controller.dart`. Not run against real firmware yet.
- **D11 (2026-11-08, SSID case)** See §1: upper-case hex in the SSID; the app uses a typed SSID as is.
- **D12 (2026-11-08, MODE_SET reply)** The phone treats only a MODE_STATE with `cause=1` (phone) or `cause=4` (sync, Q1) as the reply to its MODE_SET. MODE_STATE with `cause=0` (boot), `2` (button) or `3` (override) is a normal state update, also while a MODE_SET is waiting. No reply within 2 s, or a lost connection while waiting, means the request failed. Open point for the firmware owner: the cause of the reply to a MODE_SET that requests the current mode is not stated; the app accepts `phone` or `sync`.

### 7.9 To be measured on hardware (firmware owner)

| Q | What | Starting value |
|---|---|---|
| 7 | Battery curve (mV → %) on the real cell, at rest and under load | table in §7.4 |
| 12 | SOS window length | 30 s after last press/traffic (idle timer paused while an SOS is active), closes at the latest 60 s after the hold |
| 15 | Radio budget: TOF 20 messages/s + Full 10 fps JPEG | not known |
| 24 | Stream pause during a capture in Full | at most one frame period |

### 7.10 Telefon tarafı canlılık (belge-kod farkı)

Bu bölüm **kodun bugün yaptığını** anlatır; bir gereksinim değildir. §1 "Keep-alive" satırı ve Q9 yalnız **gözlük tarafının** 12 sn / 2 kaçırılan pong kuralını tanımlar;
telefon tarafı için belgede yalnız "telefon her 5 sn'de ping atar" yazar. Aşağıdaki iki katman belgede **yoktur** (belge-kod farkı).

| Katman | Ne yapar | Kaynak |
|---|---|---|
| 1. `dart:io` WebSocket ping | Telefon her **5 sn**'de bir WebSocket ping çerçevesi gönderir. Eşten pong gelmezse `dart:io` bağlantıyı kapatır ve mesaj akışı biter; `WebSocketClientLink` bunu bağlantı kaybı sayar. Ping ve pong çerçeveleri **uygulama mesajı olarak akışa verilmez** (kanal yalnız veri mesajlarını iletir) | `mobile_app/lib/data/device/ws_channel.dart:27` (`pingInterval = 5 s`), `:37-45` (yalnız `List<int>` veri iletilir) |
| 2. `livenessTimeout` | El sıkışma tamamlanınca **12 sn** süreli bir zamanlayıcı kurulur; el sıkışmadan sonra gelen **her çözülebilen protokol mesajı** (STATUS, TOF, MODE_STATE, FRAME, ...) onu yeniden kurar. 12 sn boyunca hiç mesaj gelmezse bağlantı kayıp sayılır: kanal 1001 `connection lost` ile bırakılır, durum `listening` olur, geri çekilme ile yeniden bağlanılır | `mobile_app/lib/data/device/websocket_client_link.dart:43,118` (süre), `:413` ve `:444` (zamanlayıcıyı kuran çağrılar), `:449-454` (`_touchLiveness`), `:344-362` (`_loseConnection`) |

Sonuçlar (koddan çıkarıldı, gerçek cihazda **doğrulanmadı**):
- Gözlüğün telefona attığı WebSocket ping'i ve telefonun pong'u 2. katmanın zamanlayıcısını **sıfırlamaz**; yalnız protokol mesajları sıfırlar. Taşıma sağlam olsa bile uygulama mesajı gelmezse 12 sn sonra bağlantı düşer ve yeniden kurulur (karakterizasyon testi: `mobile_app/test/integration_sim/glasses_sim_liveness_characterization_test.dart`).
- Bağlantının sağlıklı kalması için gözlüğün **12 sn'den kısa aralıklarla** en az bir protokol mesajı göndermesi gerekir. §2.1 / Q16 STATUS'u **her 5 sn'de** zorunlu kılar (aralık payı 12 / 5 = 2,4 mesaj). `embedded_esp32/src/main.cpp:294` (`kStatusIntervalMs = 5000`, yalnız bağlıyken) bunu v1 ürün yazılımı için gösterir.
- **Belirsiz (firmware sahibine sorulacak, `docs/questions_for_firmware.md` #1):** v2 ürün yazılımının, ToF akışı kapalıyken (engel yok, Saver) ve Kritik SOS penceresinde STATUS'u **gerçekten** her 5 sn'de gönderdiği, ve herhangi bir sessiz dönemde iki mesaj arası **en uzun** boşluğun kaç sn olduğu belgede ve bu depoda doğrulanabilir değildir. STATUS gecikirse (ör. Wi-Fi yoğunluğu) 12 sn'lik kural sağlıklı bir bağlantıyı düşürebilir.
- Gözlük tarafının kuralı (Q9: telefondan gelen **her** çerçeve, ping / pong dahil, 12 sn'lik sayacı sıfırlar) telefon kuralıyla **simetrik değildir**: telefon ping / pong'u saymaz.

### 7.11 STATUS temperature extension — ÖNERİ, Cem onayı bekliyor

Status: **proposal, not agreed.** Not part of the v2.1 decisions above. Needed so the phone can show the glasses' die temperature and thermal level.

Today STATUS (§2.1) has no reserved or spare field. Compatible extension: the body stays at least 8 bytes (all existing fields and offsets unchanged); two optional bytes are appended:

| Offset | Field | Meaning |
|---|---|---|
| 8 | `i8 chipTempC` | die temperature, whole °C; `0x80` (−128) = unknown |
| 9 | `u8 thermalLevel` | 0 normal, 1 warming, 2 hot, 3 critical |

Rules:
- Decoders MUST accept a STATUS of 8 or more bytes and ignore bytes they do not know; the phone decoder already does (`device_protocol_v2.dart`, `_require` checks only a minimum length). A decoder that knows the extension treats a missing byte as "unknown".
- Glasses with the extension send STATUS immediately when `thermalLevel` changes (in addition to the 5 s cadence and the `flags` rule of Q16).
- Levels: the firmware owns the thresholds and hysteresis (`thermal_policy.h`); the phone MUST NOT recompute a level from the temperature.
- Level actions (bench firmware, **2026-12-11, provisional, needs Cem's review and a flash**; details and reasons in `docs/thermal_calibration.md` §1):

  | Level | Die temp (entry) | Action |
  |---|---|---|
  | 0 normal | < 70 C | stream at the requested fps |
  | 1 warming | ≥ 70 C | stream capped at 5 fps, JPEG quality unchanged |
  | 2 hot | ≥ 75 C | protection mode: stream off and camera off; `CAPTURE_REQUEST` ignored without reply |
  | 3 critical | ≥ 80 C | same as hot (die still rising) |

  In every level the AP, WebSocket, STATUS, BUTTON_EVENT and SOS stay up. Falling: one level at a time, 4 C below the entry threshold, held ≥ 30 s (unchanged). STREAM_STATE reports the rate and quality really used. Before 2026-12-11: 60 / 66 / 71 C, warming without action, camera off only at critical.
- `flags` bit3 `cameraReady` is 0 while the camera is off.

Open for Cem: byte offsets, whether `thermalLevel` should be carried in `flags` instead, and whether the extension belongs in `protocol_vectors.json` (not added; the shared vector file is unchanged).
