# Thermal limits and calibration (v2 bench)

Status: **the thresholds are TEMPORARY.** Nothing in this file is a measured result unless a table cell says so; empty cells are for the person with the IR thermometer.

## 1. What the firmware does

`embedded_esp32/v2_softap_bench/src/thermal_policy.h` (all constants in that one header). Input: ESP32-S3 on-die sensor, 1 Hz, median of the last 3 samples, whole °C.

| Level | Die temp (entry) | Action |
|---|---|---|
| NORMAL (0) | < 60 | none |
| ISINIYOR / WARMING (1) | 60 – 65 | stream capped at 5 fps, JPEG quality number +8 (lower quality) |
| SICAK / HOT (2) | 66 – 70 | continuous stream off; `CAPTURE_REQUEST` still answered |
| KRİTİK / CRITICAL (3) | ≥ 71 | camera off (`esp_camera_deinit`); AP and WebSocket stay up; STATUS keeps going |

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
