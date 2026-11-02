# YOLO quality: evidence, policy and evaluation procedure

## 1. What was measured (PC, `ai_vision_models/`, same frames for every row)

Source frames: the two stock Ultralytics images (`bus.jpg`, `zidane.jpg`) and `mobile_app/assets/benchmark/bus_640x480.jpg`.
`conf >= 0.20`. Top detections shown.

| Frame | Float `yolo26n.pt` | INT8 `yolo26n_int8.tflite` |
|---|---|---|
| bus.jpg, upright | bus .88, person .87/.86/.85/.66 | bus .69, person .69/.69/.69/.50 |
| bus.jpg, **rotated 90°** | person .51/.33/.23/.21, **clock .30** | person .55/.31, **train .23** |
| bus_640x480, upright | person .89/.87/.87/.75, bus .89, stop sign .20 | bus .69, person .69 x4, .65 |
| bus_640x480, **rotated 90°** | person .42, bus .35, **truck .24** | **truck .45**, person .35, **stop sign .31**, person .23 |
| zidane.jpg, upright | person .89/.85, tie .58 | person .69/.69, tie .45 |

Findings:

1. **Orientation matters a lot.** A sideways frame loses most detections and *invents* classes (clock, train, truck, stop sign) at
   useful confidences. The `ultralytics_yolo` Android plugin decodes the JPEG with `BitmapFactory.decodeByteArray` and never reads
   EXIF (no `ExifInterface` in the plugin source), so a portrait JPEG whose upright orientation lives only in EXIF reaches the model
   sideways. This is fixed in the app (frames are rotated to upright pixels before YOLO and ML Kit; see `README.md`).
2. **INT8 scores are compressed, not wrong.** The INT8 model tops out at ~0.69 where float gives ~0.88-0.89 (ratio ~0.78). Ranking and
   box sets are very close on these frames (INT8 missed none of the float's main objects). Weak detections are lower (tie .45 vs .58),
   so thresholds must be set on the INT8 scale. Note kept in `detection_policy.json` and `DetectionPolicy`.
3. **Speed (PC CPU, 100 runs, dummy 640x640, `scripts/benchmark.py`):** INT8 88.9 ms (11.2 FPS), float 72.0 ms. The INT8 export is
   *not* faster on a PC CPU; its value is on the phone (the Redmi Note 9 CPU measurement is in the main README). Do not switch to
   float without measuring on the phone.
4. These frames contain no indoor false positives, so they cannot show the microwave/person problem. That needs your photos (§3).

## 2. What changed (all thresholds live in one place)

`mobile_app/assets/config/detection_policy.json` is the single source (`DetectionPolicy` in Dart has identical compiled defaults, a test
fails if they differ; `evaluate_photos.py` reads the same file).

| Mechanism | Setting | Effect |
|---|---|---|
| Class allowlist / denylist | `obstacleClasses`, `ignoredClasses` | `microwave`, `oven`, `clock`, ... are never announced as obstacles. They are still detected, drawn on the overlay and findable in **Eşya Bul**. Denylist wins over allowlist. |
| Per-class confidence | `classMinConfidence`, `defaultMinConfidence` | e.g. person 0.45, tv/refrigerator 0.50, others 0.35 (INT8 scale). |
| Temporal smoothing | `smoothingWindow` 3, `smoothingRequired` 2, `instantConfidence` 0.60 | A class must be seen in 2 of the last 3 frames; a very confident detection passes at once. |
| Fusion thresholds | `defaultMinConfidence`, `visionOnlyMinConfidence` | `FusionConfig` is derived from the policy. |

Applied in `PolicyDetector` (wraps the model): `DetectionResult.detections` stays raw (overlay, Eşya Bul),
`obstacleDetections` is what fusion and the phone distance estimator use. At ~1.6 frames/s, 2-of-3 delays a first announcement by
about 0.6-1.2 s unless the detection is confident; lower `smoothingRequired` to 1 to disable.

## 3. Procedure with your ~20 photos

Take the photos with the phone held upright, the way it will be used (the script rotates a copy to show the orientation effect, so
store them upright).

1. Make a folder, e.g. `ai_vision_models/photos/`, and put the photos in. Include: rooms with a microwave/oven in view, people far
   and near, empty hallways/rooms, a chair/table/sofa, and 3-4 scenes where an object is *not* an obstacle you care about.
2. For a short video-like sequence (to test the 2-of-3 rule) name three consecutive shots `kitchen__01.jpg`, `kitchen__02.jpg`,
   `kitchen__03.jpg`; single photos are single frames (only confident detections pass a single frame).
3. Write `photos/labels.csv` — the COCO classes *actually present* in each photo (empty = nothing relevant):

   ```csv
   image,classes
   kitchen__01.jpg,microwave;refrigerator
   kitchen__02.jpg,microwave;refrigerator
   kitchen__03.jpg,microwave;refrigerator
   hallway_1.jpg,person
   empty_room_1.jpg,
   ```
   A detected class that is not listed for that photo is a **false positive** (FP); a listed class that is detected is a true positive.
   Note that `microwave` listed as present is a TP for the *old* behaviour but is intentionally not announced by the *new* one, so it
   shows up as a lower "TP new": that is the allowlist working, not a regression.
4. Run (from `ai_vision_models/`, Python env with `ultralytics`, `opencv-python`, `tensorflow`):

   ```
   python scripts/evaluate_photos.py --images photos --labels photos/labels.csv --model both --rotations 0,90
   ```
   Output per model and rotation: FP and TP per class, old (`conf >= 0.25`, all classes) vs new (policy), plus totals.
5. Compare `--model int8` and `--model float` rows to see whether INT8 itself adds false positives; if float is clearly better on
   your photos, report it before changing the export (speed on the phone must be re-measured).
6. Tune only `detection_policy.json` (no code change), re-run, and record the before/after FP totals here.

### Recorded results

| Date | Photos | Model | FP old | FP new | TP old | TP new | Notes |
|---|---|---|---|---|---|---|---|
| (pending: user photos) | | | | | | | |

Demo run on the two stock images (no indoor FPs, mechanics only): INT8 rotation 0°: FP 0 -> 0, TP 4 -> 3 (the `tie` is not an obstacle
class); float rotated 90°: FP 1 (clock) -> 0.

## 4. On-device `[FRAME]`/`[OCR]` logs to collect

`adb logcat -s flutter | findstr "[FRAME] [OCR]"` while running a release build. Expect `exif=6 ... döndürülen=90° dik=WxH` on the
first frames if the camera plugin reports orientation via EXIF, or `exif=- ... döndürülen=0° ` if it already rotates pixels; either way
`dik=` must be portrait (height > width). Please send a few lines if anything differs.
