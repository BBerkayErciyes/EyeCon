# Protocol v2: open questions for the firmware owner

Audience: the person who writes the ESP32 firmware v2. Source: `docs/device_protocol_v2.md` (the spec) and the
PC mock in `tools/mock_esp32/`. The mock had to pick a behaviour wherever the spec says nothing. Those picks are
guesses, not decisions.

How to use this list: fill in the **Decision** column. Afterwards the spec is updated, then the mock and the app
are changed to match. Nothing here changes the spec yet.

"Impact if wrong": **app** = the phone code or its tests break, **firmware** = you rebuild a part of v2,
**both** = both sides change.

## A. Blocks firmware v2 implementation (answer before coding)

| # | Topic | What the spec says | What the mock does now | Proposed answer | Impact if wrong | Decision |
|---|---|---|---|---|---|---|
| 1 | Invalid MODE_SET (`userMode` > 2) | "The glasses answer with MODE_STATE." Nothing on invalid values. | Ignores it, no reply. The app then waits 2 s and reports failure. | Do not change mode. Reply with the current MODE_STATE (`cause=sync`). | both | |
| 2 | STREAM_CONTROL out of range | `fpsMax` 1–15, `jpegQuality` 0–63. Nothing on values outside. | Clamps to the range and echoes the clamped values in STREAM_STATE. | Clamp, and echo the values really used in STREAM_STATE. | both | |
| 3 | STREAM_CONTROL outside Full | "Full only." Nothing on what happens in Home or Saver. | Stores the values, replies STREAM_STATE with `active=0`, sends no frames. Values apply when Full starts. | Same: accept, store, reply `active=0`. | both | |
| 4 | Triple-press mode order | "Triple is also acted on by firmware (mode cycle)." No order. | Home → Saver → Full → Home, then MODE_STATE `cause=button`. | Same order (matches the mode numbers). Say what triple does in LowBattery (skip Full?) and in the Critical window (nothing?). | both | |
| 5 | Effective mode in Critical | Critical row: camera off. `effectiveMode` value not given. | `effective = 0` (Home), `override = 2`. User mode is kept. | Home (0), `override=2` tells the phone why. | app | |
| 6 | SOS retransmission across reconnects | Retransmit every 1 s until SOS_ACK, max 10 attempts. Silent on a drop in between. | The retransmit timer belongs to the connection. A drop stops it and it is never resumed. | A pending SOS survives the drop. After the next HELLO_ACK it restarts at attempt 1 with a new budget of 10. The phone must not use the attempt number to detect duplicates. Also say what happens to a hold that reaches 5 s while the handshake is still running. | both | |
| 7 | Battery % to millivolts | `batteryPct` (255 unknown), `batteryMv` (0 unknown). No mapping. Thresholds are in % only. | `mV = 3300 + 9 × %`. Made up. | Firmware reports the measured ADC voltage in mV and a percentage from a LiPo curve you choose. Give the curve (or the table) so the mock can copy it. | firmware | |
| 8 | User mode on `cause=boot` | The phone restores `lastUserMode` after `cause=boot`. The mode the glasses boot into is not given. | Saver. Owner marked it a placeholder. | Boot into the last mode saved in flash; if none, Saver (or Home, if the SRS wants lowest power). | both | |
| 9 | Idle timeout and transport pings | "Drops client after 2 missed pongs (or no traffic for 12 s)." Not said whether a ping or pong counts as traffic. Close code not given. | No idle timeout. Answers pings only. | Any WebSocket frame, including ping and pong, resets the 12 s timer. Without this the phone (which sends no regular app messages) would be dropped every 12 s. Close with 1001. | both | |
| 10 | SOS after 10 attempts without ACK | "Max 10 attempts." Nothing about what comes after. The app has no SOS_ACK timeout of its own (the SOS_ACK is one-way). | Stops sending and logs `sos_gave_up`. | Glasses play the "failed" haptic (same as outcome 2) and go back to normal. The app needs no new timer. Confirm. | both | |
| 11 | Critical: when the AP goes off | "SoftAP off at once." Not said whether STATUS / MODE_STATE(override=2) are sent before. | Sends STATUS and MODE_STATE(override=2), then closes after `criticalDropDelayMs` (scenario value, default 0). | Send one STATUS + MODE_STATE best effort, then AP off within a fixed time (pick a constant, for example 200 ms). | both | |
| 12 | Critical: SOS window length | "A button press opens an SOS-only window (AP on)." No length, no end condition. | The window never closes by itself. | Window stays up while an SOS is active, and closes after N seconds without traffic. You pick N. | firmware | |
| 13 | Critical: how the AP comes back | Hysteresis: Critical exits at ≥ 8 %. Silent on turning the AP on again. | AP on again as soon as the battery is ≥ 8 %. | Same. | firmware | |
| 14 | Critical: which phone messages are served | MODE_SET and CAPTURE_REQUEST are ignored. SOS, TOF, STATUS, MODE_STATE, HAPTIC are served. STREAM_CONTROL, FRAME_DONE, HELLO_ACK are not named. | STREAM_CONTROL ignored, FRAME_DONE ignored, handshake works as normal. | Same; write it into the spec list. | both | |
| 15 | TOF rate and layout | "Unchanged from v1. Sent in all modes." No rate. One message per side. | 50 ms per side, left then right (40 messages/s). 50 ms is the firmware's `kTofPeriodMs`. Also sent in the Critical window. | Send each side's new reading at the sensor period (50 ms). Say whether TOF is sent when there is no new reading. Check that 40 messages/s plus 10 fps JPEG fits the radio. | both | |

## B. Documentation fixes only (behaviour is clear enough; write it down)

| # | Topic | What the spec says | What the mock does now | Proposed answer | Impact if wrong | Decision |
|---|---|---|---|---|---|---|
| 16 | Immediate STATUS on battery change | "Every 5 s and immediately when `flags` change." A change of `batteryPct` alone is not a flag change. | Sends STATUS on every manual battery change. | Only on flag change, as written. The app must not rely on an instant percentage. | app | |
| 17 | TOF status with no reading | `0xFFFF` = no reading. Status enum is "unchanged from v1" (0 valid, 1 out of range, 2 invalid). The two are not linked. | `none` sends status 1 and `0xFFFF`; `invalid` sends status 2 and `0xFFFF`. A number is always status 0. | Status 1 or 2 always carries `0xFFFF`. Status 0 never does. | app | |
| 18 | Bad frames from the phone | Unknown type: ignore. Known type too short: "reported, connection stays open." Empty message and text frames are not mentioned. | Logs the error, keeps the socket open, ignores text frames and empty messages. | Same. Say it also applies to empty and text frames, and that the glasses never close for these. | firmware | |
| 19 | CAPTURE_REQUEST with bad arguments, or capture failure | `requestId` ≥ 1, `resolution` 0–2. Nothing on `requestId=0`, `resolution` > 2, or a camera error. | Ignores bad requests, no reply, no frame. `capture_no_reply` models a camera that never answers. | Ignore bad requests and count them. On a camera error also send nothing; the app's 4 s timeout covers it. | both | |
| 20 | `cause` when an override starts or ends | `cause=3` is "override". Not said for the end of an override. | `cause=3` for both. After recovery the user mode comes back (stream restarts in Full). | `cause=3` for both. The user mode returns automatically. | app | |
| 21 | Battery exit thresholds | Spec calls the exit values (18 %, 8 %) a proposal and "firmware constants". | Uses them. Critical exit goes to Low until ≥ 18 %. | Confirm 18 % and 8 %, and the Critical → Low step. | firmware | |
| 22 | Unexpected phone messages | Not covered: second HELLO_ACK, FRAME_DONE for an unknown `seq`, SOS_ACK with no SOS pending (for example late, after attempt 10). | All ignored and logged. A HELLO_ACK with `status=1` closes with 4001. | Ignore all of them. On `status=1` the glasses close with 4001 too. | both | |
| 23 | FRAME_DONE for on-demand frames in Full, and for streamed frames | "Saver and on-demand frames only. Ignored in Full." Not said whether an on-demand frame requested while in Full is acknowledged, or whether a late FRAME_DONE for a streamed frame is harmless. | The app sends no FRAME_DONE in Full (also not for on-demand frames). It decides when the frame arrives, so a mode change during analysis does not change it. The mock ignores FRAME_DONE in Full and logs "unknown seq" for others. | In Full never send. Firmware ignores FRAME_DONE for a `seq` it is not waiting for (no error, no state change). | both | |
| 24 | Button press (CAPTURE_REQUEST) while the Full stream runs | Allowed in every mode except Critical; "in Full, the stream pauses briefly while the resolution is switched." Not said whether stream frames and the reply may interleave, or how long the pause is. | The mock keeps streaming and sends the reply frame (`reason=2`, `requestId`) in between. The app analyses the reply first: it waits for the analysis in flight, drops waiting stream frames, and treats only a second capture as "busy". | Reply frame is sent as soon as ready; stream frames around it are allowed; the pause (if any) is at most one frame period. Please state the real behaviour and pause length. | both | |

## Mock gaps, not spec questions

- The mock does not model Saver bursts (`reason=0`, burst flags, per-side ToF trigger, cooldown). Only on-demand and
  Full frames are produced.
- A "drop" is a WebSocket close frame (code 1011). A real Wi-Fi loss or AP-off looks different (no close frame, a
  half-open socket). dart:io cannot send a TCP reset.
- FRAME headers always carry `0xFFFF` for the two ToF distances.

## Blocks firmware v2 implementation

Questions 1 to 15 (section A). Questions 16 to 24 can be settled while coding, but still need a line in the spec.
