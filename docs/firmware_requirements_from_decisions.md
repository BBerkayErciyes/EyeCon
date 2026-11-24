# Firmware v2 requirements from the 2026-11-08 decisions

Audience: the ESP32 firmware owner. Source: the decisions in `device_protocol_v2_open_questions.md` and the
normative text in `device_protocol_v2.md` §7 "Behavior decisions (v2.1)". "Qn" = question n there.

- Objection deadline: **Friday 2026-11-13**. After that the decisions stand.
- If the SRS contradicts a line here, the SRS wins.
- The wire format does not change (`protocol_vectors.json` stays valid). Only behaviour is added.

Tick a line when the firmware does it and a test or a hardware run shows it.

## Handshake and liveness

- [ ] Send a WebSocket ping every 5 s. (Q9)
- [ ] Reset the 12 s idle timer on **every** WebSocket frame from the phone, ping and pong included. (Q9)
- [ ] Close with code **1001** after 2 missed pongs or 12 s without any frame from the phone. (Q9)
- [ ] HELLO_ACK `status=1` → close with code **4001**. (Q22)
- [ ] Ignore a second HELLO_ACK on the same connection. (Q22)
- [ ] Malformed phone frames (unknown type, too-short known type, empty message, text frame): ignore and log, **never** close. (Q18)
- [ ] Ignore FRAME_DONE for an unknown `seq` and SOS_ACK when no SOS is pending. (Q22)

## Modes

- [ ] MODE_SET with `userMode` > 2: do not change mode, reply with the current MODE_STATE, `cause=4` (sync). (Q1)
- [ ] Triple press cycles the **user mode** Home → Saver → Full → Home, then MODE_STATE `cause=button`. (Q4)
- [ ] LowBattery: triple still cycles the user mode; effective mode capped at Saver, user mode kept. `override=1` **only** when the cap really changes the effective mode (user Full -> effective Saver); user Home/Saver in Low: `override=0`. (Q4, Q5, D1)
- [ ] Critical window: triple press ignored. (Q4)
- [ ] Critical: always `override=2`, `effectiveMode=0` (Home), user mode kept. (Q5, D1)
- [ ] Boot: start in the last user mode saved in flash; if none, Saver. (Q8)
- [ ] Write the mode to flash only after it has been stable for 5 s. (Q8)
- [ ] After boot, LowBattery/Critical still cap the effective mode. (Q8)
- [ ] MODE_STATE `cause=3` at the **start and the end** of an override; when the override ends the user mode returns by itself (Full restarts the stream). (Q20)

## Streaming and capture

- [ ] STREAM_CONTROL out of range: clamp (`fpsMax` 1–15, `jpegQuality` 0–63); STREAM_STATE echoes the values really used. (Q2)
- [ ] STREAM_CONTROL outside Full: accept, store, reply STREAM_STATE `active=0`; apply the values when Full starts. (Q3)
- [ ] CAPTURE_REQUEST with `requestId=0` or `resolution` > 2: no reply, no frame, count it. (Q19)
- [ ] Camera failure on a capture: no reply, count it (the app times out after 2 s for recognition, 4 s for text reading). (Q19)
- [ ] FRAME_DONE for a `seq` you are not waiting for: ignore (no error, no state change). The app never sends FRAME_DONE in Full. (Q23)
- [ ] Capture in Full: send the reply frame (`reason=2`, `requestId`) as soon as it is ready; stream frames may come before and after it; stream pause at most one frame period. (Q24)

## Battery, STATUS and Critical

- [ ] `batteryMv` = **filtered** cell voltage in mV (pin voltage x 2 through the SRS 1:2 divider). (Q7, D3)
- [ ] `batteryPct` from the LiPo table (linear between points), derived from the **same filtered voltage** (10 s median). (Q7, D3)
- [ ] Starting table, 1S LiPo: 4.20 V=100, 4.11=90, 4.02=80, 3.95=70, 3.87=60, 3.84=50, 3.80=40, 3.77=30, 3.73=20, 3.71=15, 3.69=10, 3.61=5, 3.27=0 %. (Q7)
- [ ] STATUS every 5 s and on a `flags` change only; **not** on a `batteryPct` change alone. (Q16)
- [ ] Thresholds apply to the **filtered** percent: Low <15 % / exit ≥18 %; Critical <5 % / exit ≥8 % into Low. (Q21, D3)
- [ ] Entering Critical: one STATUS + one MODE_STATE(`override=2`) best effort, then SoftAP off within a fixed **300 ms** after the last MODE_STATE. (Q11)
- [ ] If an SOS is active when Critical starts: the AP stays on until the SOS is ACKed, failed, or the 60 s cap; then off within 300 ms. (Q11, D4)
- [ ] In Critical ignore MODE_SET, CAPTURE_REQUEST, STREAM_CONTROL, FRAME_DONE; serve HELLO/HELLO_ACK, SOS_ACK, HAPTIC. (Q14)
- [ ] In the Critical window send **only** STATUS, MODE_STATE, TOF and SOS_EVENT: no BUTTON_EVENT, no STREAM_STATE, no FRAME. (Q14, D7)
- [ ] Critical exit (≥8 %): AP on again **at once, always**. (Q13, D6)

## SOS

- [ ] 5 s hold completes with **no phone connected**: wait up to 5 s for a connection (handshake in progress, Wi-Fi blip); if none: failed haptic, no call, nothing pending. (Q6, D2, SRS UC-02 2a)
- [ ] A hold that reaches 5 s during the handshake is sent after HELLO_ACK(ok). (Q6)
- [ ] Link drops **after SOS_EVENT was sent but before SOS_ACK**: the SOS stays pending; after the next HELLO_ACK(ok) restart at attempt 1 with a new budget of 10 attempts (1 s apart). (Q6, D2)
- [ ] Overall cap: 60 s from the moment the hold reached 5 s; when it runs out (also while disconnected): failed haptic (outcome 2 pattern) and stop. (Q6, Q10, D2)
- [ ] The budget of 10 attempts is **per connection**: 10 attempts without SOS_ACK on a stable connection: stop sending, failed haptic, back to normal, nothing pending (a later reconnect sends no SOS). The new budget after a resume (attempt 1) ends the same way when spent. (Q10, D2)
- [ ] Critical SOS window (opened by a button press): while an SOS is active the 30 s idle timer is **paused**; the window closes at the latest 60 s after the hold completed. With no SOS: 30 s after the last press/traffic. (Q12, D5)
- [ ] For information: the phone does not use `attempt` to find duplicates. An SOS_EVENT is a duplicate (same SOS_ACK again, no second call) iff its SOS_ACK has not been sent yet on the current connection or was sent less than 3 s ago; otherwise it is a new SOS and the phone calls again (another 5 s hold = another call, SRS UC-02 4a). The phone retries the connection every 2 s after it saw `override=2`. (Q6, Q12, D2)

## ToF

- [ ] TOF for each side every **100 ms** (20 messages/s total), also when the value is unchanged. (Q15)
- [ ] TOF is sent in every mode while a client is connected, including the Critical SOS window. (Q15, Q14)
- [ ] Sensor error → `status=2`. (Q15)
- [ ] `status` 1 or 2 → `mm = 0xFFFF`; `status` 0 → never `0xFFFF`. (Q17)

## Measure on hardware and report the real value

| Q | What to measure | Starting value |
|---|---|---|
| 7 | Battery curve on the real cell, at rest and under load (Full stream) | table above |
| 12 | SOS window length: is 30 s after the last press/traffic (idle timer paused while an SOS is active, 60 s after the hold at the latest) enough to reconnect and send? | 30 s / 60 s |
| 15 | Radio budget: TOF 20 messages/s together with Full 10 fps JPEG (frames dropped, `framesDropped`, fps received) | not known |
| 24 | Stream pause when a capture request arrives in Full | at most one frame period |
