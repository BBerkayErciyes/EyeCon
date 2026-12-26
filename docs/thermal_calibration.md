# Thermal limits and calibration (v2 bench)

Status: **the thresholds are TEMPORARY.** Nothing in this file is a measured result unless a table cell says so; empty cells are for the person with the IR thermometer.

## 1. What the firmware does

`embedded_esp32/hw_bench/glasses_v2_bridge/src/thermal_policy.h` and `embedded_esp32/v2_softap_bench/src/thermal_policy.h` (same thresholds; all constants in that one header each). Dart mirror for tests: `mobile_app/test/support/thermal_policy_reference.dart`. Input: ESP32-S3 on-die sensor, 1 Hz, median of the last 3 samples, whole °C.

**2026-12-11: PROVISIONAL values from the requested behaviour, not from a measurement. Needs Cem's review and a flash** (commit 0a52f0e; not flashed, not run on hardware). They stay provisional until the IR table in §4 is filled.

| Level | Die temp (entry) | Action |
|---|---|---|
| NORMAL (0) | < 70 | stream at the fps the phone requested (default 15) |
| ISINIYOR / WARMING (1) | 70 – 74 | stream capped at 5 fps (`kWarmingFps`); JPEG quality unchanged (`kWarmingQualityAdd = 0`) |
| SICAK / HOT (2) | 75 – 79 | **protection mode**: continuous stream off **and** camera off (`esp_camera_deinit`); `CAPTURE_REQUEST` gets no reply |
| KRİTİK / CRITICAL (3) | ≥ 80 | same action as HOT; kept as its own level so STATUS and the logs show the die is still rising in protection mode |

In every level the SoftAP, the WebSocket, STATUS (with `chipTempC` / `thermalLevel`), BUTTON_EVENT and the whole SOS path stay alive. The camera is re-initialised when the level falls below HOT (`thermal::cameraOffAt`).

Why HOT already switches the camera off (and CRITICAL is not a separate action): §5 showed that stopping only the stream did not stop the heating (66 → 71 C in 112 s with the stream off), so a "stream off, camera on" level would not protect anything. Keeping 4 levels leaves the STATUS wire format and the per-level hysteresis unchanged (protection ends below 71 C after 30 s).

Known conflict, not changed: the motor over-temperature trip `kTripTempC = 70` in `glasses_v2_bridge/src/main.cpp` (hard motor stop until restart) now coincides with the WARMING entry. For Cem to decide.

Phone side (2026-12-11): the app reacts only to `thermalLevel` from STATUS (never computes a level). It speaks once per entry, with a 60 s cooldown for the same sentence (protection mode is never held back), priority `high` and interruptible, so SOS (`critical`) always goes first:
- WARMING: "Gözlük ısındı, görüntü hızı düşürüldü."
- HOT/CRITICAL: "Gözlük aşırı ısındı. Koruma modu: kamera kapatıldı. Soğuyunca otomatik devam eder." The home card shows "Koruma modu … Gözlük bağlı" (no "bağlantı koptu": the link stays up).
- Leaving protection: "Gözlük soğudu, kamera tekrar açıldı."; WARMING → NORMAL: "Gözlük soğudu, görüntü hızı normale döndü."
- Old firmware without the STATUS extension: nothing changes.

History: before 2026-12-11 the thresholds were 60 / 66 / 71 and WARMING had no action (2026-12-08). The measurements in §5 were taken with 60 / 66 / 71 and the old WARMING cap.

Rising is immediate. Falling is one level at a time, only when the temperature is 4 °C below that level's entry threshold **and** the level has been held for at least 30 s.

## 2. Why the numbers are temporary

- The sensor reads the **die**, not the surface the wearer touches. The die is hotter than the case; by how much on this build, and what reaches the skin side, has not been measured.
- Espressif's limits are **ambient** limits, a different quantity from the die temperature. They are not a die limit and cannot be compared with the table above directly.
- On the bench (2026-11-27, camera + SoftAP + streaming) the die read 64–65 °C, then 74 °C a few minutes later. With 60 / 66 / 71 a normal Full stream can therefore reach HOT or CRITICAL. Whether that is acceptable is a product decision, not something the code can settle.

## 3. Sources (checked 2026-11-27)

| Item | Value | Source | Caveat |
|---|---|---|---|
| ESP32-S3-WROOM-1 / R8 and R16V modules, ambient | −40 … 65 °C; up to 85 °C with PSRAM ECC (PSRAM size −1/16) | [ESP32-S3-WROOM-1 datasheet](https://www.espressif.com/sites/default/files/documentation/esp32-s3-wroom-1_wroom-1u_datasheet_en.pdf) | Ambient around the module, not die. Found through a search summary; confirm the table in the PDF. |
| ESP32-S3-PICO-1 N8R8 | −40 … 65 °C | [ESP32-S3-PICO-1 datasheet](https://www.espressif.com/sites/default/files/documentation/esp32-s3-pico-1_datasheet_en.pdf) | Same caveat. |
| Chip-level ESP32-S3 entry for R8 parts | **not confirmed** | [ESP32-S3 Series Datasheet](https://www.espressif.com/sites/default/files/documentation/esp32-s3_datasheet_en.pdf), Table 1-1 | Read it directly before relying on it. |
| Seeed XIAO ESP32S3 Sense working temperature | −20 … 65 °C (one industrial datasheet) vs −40 … 65 °C (retailer/press pages) | [Seeed wiki](https://wiki.seeedstudio.com/xiao_esp32s3_getting_started), distributor datasheets | No official Seeed figure found; the two sources disagree. Our board is this one. |
| ESP32-S3 die junction limit | **not found** | – | Needs the datasheet's Absolute Maximum / Recommended Operating Conditions. |
| Skin-contact surface limit | **not verified.** 43 °C is quoted for the patient-contact surface in IEC 60601-2-37 (ultrasound equipment), which is not a general wearable rule. IEC 60601-1 (3rd ed.) gives limits by surface material and contact duration in its tables 23/24; the values were not retrieved. | [IEC 60601-2-37 amendment (iTeh catalogue)](https://standards.iteh.ai/catalog/standards/iec/af4cf197-499a-4f0c-9165-393f4e647465/iec-60601-2-37-2001-amd1-2004) | The "about 43 °C for long contact" figure in the task description is NOT confirmed by a source here. Read IEC 60601-1 tables 23/24 (or the standard your reviewer names) before fixing a target. |

## 4. Calibration plan (to be done by the user)

Equipment: IR thermometer (note its emissivity setting and accuracy), a stable room (note air temperature), the board running the bench stream at 10 fps Full mode. Do not rely on one reading: take three and write the middle one.

Steps:
1. Start the bench; watch `[temp]` lines on the serial port (`NNC median level=...`).
2. For each die value in the table, let it hold for 2 minutes, then measure the board surface and the wrist-side surface (the position the glasses touch). Do it again for the final enclosure, closed.
3. Fill the table. Do not copy values from any other board.
4. Choose the surface target from a **verified** standard (see the skin-contact row above), then derive the die thresholds from this table and edit `thermal_policy.h` and `test/support/thermal_policy_reference.dart` together.

Fill-in table (all cells empty on purpose; °C):

| Die value | Open frame: board surface | Open frame: skin-side surface | Closed enclosure: outside surface | Closed enclosure: skin-side surface | Air temp | Date / who |
|---|---|---|---|---|---|---|
| 55 | | | | | | |
| 60 | | | | | | |
| 65 | | | | | | |
| 70 | | | | | | |

Surface target for long skin contact: **(not set; needs a verified source)** — open frame: ____ °C, closed enclosure: ____ °C.


## 5. Measured on the bench, 2026-11-27 (die temperature only)

What this is: the chip's own die sensor read over serial (`[temp]`, `[thermal]`, `[stat]`), with the board open on a desk, camera on, SoftAP up, phone connected and streaming. Whole degrees, 1 Hz, median of 3. **No surface temperature was measured** (no IR thermometer), so nothing here sets or checks a skin-contact limit. Air temperature was not recorded.

Cold start, board unplugged for 5 minutes beforehand (boot reading 27.2 C):

| Event | Time after boot | Die |
|---|---|---|
| Boot | 0 s | 27 C |
| Phone joined, stream on (about 10 fps) | 22 s | about 46 C |
| NORMAL to WARMING (stream drops to 5 fps) | 75 s | 60 C |
| WARMING to HOT (continuous stream off) | 160 s | 66 C |
| HOT to CRITICAL (camera off) | 272 s (4 min 32 s) | 71 C |

Other observations (each is one run, not a statistic):

- In HOT the stream was already off, yet the die kept rising: 66 C at 16:32:22 to 71 C at 16:34:14 (112 s). Stopping the stream alone did not stop the heating; the radio, CPU and the powered camera stay on.
- In CRITICAL (camera off) the die only fell from 71 to 70 C in 4 minutes. It left CRITICAL at 66 C after 5 min 19 s (first run: after 46 s, with a jumpy reading 71, 65, 60, 62, 64).
- The firmware re-initialised the camera on leaving CRITICAL and the die started climbing again at once. With these thresholds the loop HOT, CRITICAL, HOT repeats; it does not settle.
- Warm restart: unplugged 59 s from 69 C, the boot reading was 42.2 C. WARMING came 22 s after that boot.
- Unplugged for 5 minutes from about 70 C: boot reading 27.2 C (near room temperature; room not measured).
- Idle first run (no client): 55 C at boot rising to 60 C (WARMING) after about 30 s.

Consequence (a finding, not a decision): with 60 / 66 / 71 C on the die, a normal streaming session reaches HOT in under 3 minutes and CRITICAL in under 5 on this board and this setup. Whether the thresholds, the stream policy or the cooling should change is for the team; the surface target below is still blank on purpose.

### Open risk: HOT and CRITICAL can alternate (2026-11-27)

Observed on the bench (section 5): the firmware leaves CRITICAL after the die has fallen only a few degrees (to 66 C, with the 30 s hold), re-initialises the camera at once, and the die starts rising again, so the level can go HOT, CRITICAL, HOT repeatedly. Camera-off also cooled the die very slowly (71 to 70 C in 4 minutes), so the loop is slow but real. This is an **open risk**, not yet addressed. No threshold, level behaviour or cooling was changed.

Proposed direction (**proposal only; not implemented and not approved**): leave CRITICAL later and at a lower die temperature, i.e. a longer cool-down hold and a lower exit threshold than today's (entry 71 C, exit 67 C after 30 s). The numbers are to be chosen together once the **skin-surface temperature has been measured**; raising thresholds on the die reading alone is not safe, because the die is not the surface the wearer touches.

### Backlog (2026-12-08, no code yet)

- **Idle heating with no phone (`client=0`), camera on vs standby.** On 2026-12-08 the die went from 44 to 60 C in about 3.5 min with no client and no stream (about 0.08 C/s), but part of that run had an I2C recovery loop and later a phone connection, so it is not a clean number. Experiment: from the same cold start (unplugged 5+ min), run idle twice with the 1 Hz CSV of `glasses_v2_bridge_thermalbench`: once camera on, once camera in standby while `client=0` (woken on connect). Compare slope and plateau. Expectation only (not measured): a 20-40 % lower slope, since on 2026-11-27 camera-off barely cooled the die (radio and CPU stay on). Cost to check: first frame delay after wake-up.
