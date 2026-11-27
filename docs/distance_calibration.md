# Image-based distance estimate: calibration

Status: **uncalibrated.** `ImageDistanceEstimator.glassesFocalNorm` is a placeholder (1.155) taken from the 60° horizontal field of view the app has always assumed for the phone. Nothing below is a measurement.

## 1. What the estimate is

`mobile_app/lib/domain/services/image_distance_estimator.dart` (pure Dart, no ports changed).

`distance = focalNorm × typicalHeight / boxHeightFraction`, with `focalNorm = f_px / imageHeight_px`.

- Used **only** when no usable ToF reading covers the object (the glasses today: no ToF fitted). A usable ToF always wins. The phone environment keeps its own box-derived readings and does not use this class.
- Output is a **band** (under 1 m, 1–2 m, 2–4 m, over 4 m) and a confidence. Only medium-confidence bands are spoken, always as "yaklaşık … metre", never as a single number, and it never says a way is free.
- Classes with a table height: person 1.7 m, chair 0.9 m, dining table 0.75 m, car 1.5 m. Others give no estimate.
- No estimate when the box touches the top or bottom edge (cut off) or is under 4 % of the frame height; low confidence (not spoken) when it touches a side edge or lies within 15 % of a band limit.
- Consequence: a tall object near the camera (a person closer than about 2 m) fills the frame, is cut off and gets **no** estimate. The nearest bands are only reachable for lower objects.
- Heights are typical values chosen by the team, not measured; real people and chairs differ by 20–30 %.

## 2. Camera field of view (for a sanity check only)

| Camera | FOV | Source | Caveat |
|---|---|---|---|
| OV3660 sensor | 1/5" 3 MP sensor; the OmniVision datasheet describes the sensor, not the lens | [OV3660 datasheet (preliminary v1.3)](https://stg.robu.in/wp-content/uploads/2022/09/1359733-OV3660_CSP3_DS_1.3_sida.pdf) | No FOV in the sensor datasheet. |
| OV3660 on M5Stack Stamp-AddOn Cam3660 | 60° (f = 2.97 mm, F2.0) | [M5Stack Cam3660](https://docs.m5stack.com/en/products/sku/A182) | **A different board and lens.** Not our camera. |
| XIAO ESP32S3 Sense lens | **not found** | – | Measure it (below). |

Check: for a measured `f_norm`, the vertical FOV is `2·atan(0.5 / f_norm)`. For example `f_norm = 1.155` gives 46.8° vertical (about 60° horizontal at 4:3). If your measured value implies something very different from the lens you expect, re-measure before trusting it.

## 3. Calibration procedure (user)

Equipment: the glasses with the bench firmware, a PC joined to the glasses' Wi-Fi, an object of known height `H` (a bottle or box, measured with a ruler), a tape measure, a plain background.

1. Put the camera at a fixed height, level, and measure distances from the **lens**, not the board edge.
2. `python tools/device_test/calibrate_distance.py capture --distances 0.5 1 1.5 2 3` (needs `pip install websockets`). Place the object upright at each distance when asked. The JPEGs land in `scratch/distance_calib/`.
3. Open each JPEG and read the object's height in pixels, top edge to bottom edge. Write it into the table.
4. `python tools/device_test/calibrate_distance.py compute --real-height-m <H> --measure 0.5=<px> 1=<px> ...`. It prints each pair's `f_px`, the median and `f_norm = f_px / 480`.
5. If the pairs disagree by more than a few percent, re-measure (lens distortion, tilt, wrong distance). Do not average away a bad pair silently.
6. Put the median `f_norm` into `ImageDistanceEstimator.glassesFocalNorm`, run the tests, and note the date and the orientation setting (`flip`) used.
7. Repeat for the phone camera if its estimate will be used (`phoneFocalNorm`).

Measurement table (empty on purpose):

| Distance D (m) | Object height H (m) | Object height h (px, 640×480) | f_px = h·D/H | f_norm = f_px/480 |
|---|---|---|---|---|
| 0.5 | | | | |
| 1.0 | | | | |
| 1.5 | | | | |
| 2.0 | | | | |
| 3.0 | | | | |

Median f_norm: ________  Vertical FOV from it: ________ °  Date / who / flip setting: ________

## 4. Not verified

- No device measurement was made for this feature. The estimator was exercised on synthetic boxes only.
- Whether the bands are useful to a walking user, and whether the "yaklaşık" wording is understood, needs testing with people.
