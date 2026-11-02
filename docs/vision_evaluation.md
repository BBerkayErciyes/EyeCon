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
| Raw candidates | `modelConfidence` 0.20 | Everything the model returns at or above this is a *candidate*. Fusion, the vision-only fallback, haptics and "Eşya Bul" work on candidates, unchanged by the two thresholds below. |
| Overlay (display only) | `overlayMinConfidence` 0.40 | Boxes below it are not drawn; the confidence percentage is written only on drawn boxes. Developer switch **Tüm tespitleri göster** (not persisted, default off) draws all raw candidates faintly, without percentage. Must satisfy `model <= overlay <= medium <= high` (tested for the Dart defaults and the JSON). |
| Confidence tiers | `highConfidence` 0.60 (+ `classHighConfidence`: person 0.55, tv/refrigerator 0.60, ... — unchanged, still waiting for the evaluation data), `mediumConfidence` 0.40, `mediumStyle` | `>= high`: the class is spoken ("sandalye"). `medium..high`: "muhtemelen sandalye" (`hedged`) or just "engel" (`generic`). Below medium: no class name and the detection is not an obstacle (ToF-only obstacles are unaffected and still say "engel"). |
| Class allow / deny lists | `obstacleClasses`, `ignoredClasses` | A class outside the allowlist (e.g. `microwave`) is never *named*. With confidence `>= genericMinConfidence` (0.45) it is still reported as a generic "engel" and still drives the distance estimate and vibration in phone mode; it is not silently dropped. It stays drawn on the overlay and findable in **Eşya Bul**. |
| Temporal smoothing | `smoothingWindow` 3, `smoothingRequired` 2, `instantConfidence` 0.60 | A class must be seen in 2 of the last 3 frames; a very confident detection passes at once. |
| Danger bypass | `dangerBypassMm` 500 | A detection whose estimated distance is `<= 500 mm` (phone mode, from the box) skips smoothing. With glasses the ToF reading already produces the Danger obstacle independent of any class confirmation. |
| Fusion thresholds | `mediumConfidence`, `visionOnlyMinConfidence`, `dangerBypassMm` | `FusionConfig` is derived from the policy. |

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

## 5. Model comparison harness (C1)

Compares the same photo set across model variants. **Nothing in the app uses these variants yet**; the default model is unchanged
(`yolo26n_int8.tflite`).

| Variant | Source | Status on this PC (Windows) |
|---|---|---|
| `n_int8` | `weights/yolo26n_int8.tflite` (current app model, 2.93 MB) | available |
| `n_pt` | `yolo26n.pt` PyTorch float (5.54 MB), reference | available |
| `s_pt` | `yolo26s.pt` PyTorch float (20.42 MB), reference | available (downloaded) |
| `n_fp32`, `n_w8a32`, `s_fp32`, `s_int8`, `s_w8a32` (+ experimental `n_fp16`, `s_fp16` = `*_float16.tflite`) | `scripts/colab_export.py` on Colab -> `weights/variants/*.tflite` | **not exported yet**: Ultralytics' LiteRT export only runs on Linux x86 / macOS, and the Colab script has not been run |

So those *TFLite* files and their sizes are still to be produced on Colab (or Linux/macOS):

```
# in Colab (see ai_vision_models/COLAB.md for the exact steps, including the mandatory Restart session):
!pip install -q ultralytics==8.4.183 "litert-torch>=0.9.0" "ai-edge-litert>=2.1.4"
%run colab_export.py                # n and s: float32, int8 (300+ image calibration), w8a32, experimental float16
# copy the downloaded variants back to ai_vision_models/weights/variants/
```
(WSL2 Ubuntu exists on this PC but has no `pip` and needs `sudo` to install it, so I did not set it up. Ultralytics 8.4.183 does not export a separate FP16 file (LiteRT runs the FP32 model in FP16 at runtime), so `*_float16.tflite` is an experimental conversion; the PyTorch float rows are the accuracy reference meanwhile.)
For the INT8 variants, `--indoor indoor_photos.zip` adds your own scenes to the 300+ COCO calibration images, which may reduce the score compression; `w8a32` (weight-only INT8) needs no calibration at all.

### Photo set and labels

Put your indoor photos in `ai_vision_models/photos/` (git-ignored) and copy `photos/labels.template.csv` to `photos/labels.csv`:

```csv
image,classes_present
kitchen_1.jpg,refrigerator;microwave;sink
hallway_2.jpg,
```
`classes_present` = COCO classes actually in the photo (`;`-separated, empty = nothing relevant). Lines starting with `#` are ignored.

### Run

```
cd ai_vision_models
python scripts/compare_models.py --images photos --labels photos/labels.csv --write-doc ../docs/vision_evaluation.md
```
Options: `--variants n_int8,s_pt`, `--thresholds 0.20,0.25,...`, `--ref-threshold 0.35`, `--target-precision 0.90`, `--min-support 5`.
It runs every available variant once at the lowest threshold, then sweeps the thresholds in memory, and rewrites the block between
the `RESULTS` markers below with: variant sizes and PC latency; precision / recall / FP per image per threshold; per-class
precision/recall/FP; the confidence distribution of false positives (quartiles and 0.1-wide bins); and a recommended
`classHighConfidence` per variant (lowest threshold with precision >= target, only for classes with >= `min-support` photos).

Evaluation is at (photo, class) presence level: a class counts as found if any detection of it passes the threshold; there is no box
matching or object counting. That keeps labelling to a class list but means two chairs and one are not distinguished.

Smoke test on two stock images (bus.jpg, zidane.jpg; mechanics only, **not evidence about indoor accuracy**): `n_int8` recall drops
1.00 -> 0.75 at threshold 0.50 while both float models keep 1.00 (INT8 score compression again); PC medians n_int8 226 ms,
n_pt 100 ms, s_pt 173 ms (PC CPU, includes pre/post-processing).

## 6. Model profile, in-app benchmark, capture resolution (C3/C4)

**Profiles** (`assets/config/detection_policy.json` -> `modelProfiles`): `fast` = `assets/models/yolo26n_int8.tflite` (default, unchanged),
`balanced` = `assets/models/variants/yolo26s_int8.tflite` (file not bundled; produce it with `ai_vision_models/COLAB.md` and copy it to
`mobile_app/assets/models/variants/`). Each profile may override the thresholds (`overrides`: `mediumConfidence`, `highConfidence`,
`instantConfidence`, ...), because a different model has a different score scale. The choice is stored in the settings database and is
changed in **Geliştirici: model ve ölçüm** on the home screen (phone and mock environments; locked while the assistant runs). If the
selected file is missing the app reports "Görüntü analiz modeli yüklenemedi"; switch back to `fast`.

**Capture resolution:** the same panel selects `Orta` (default, `ResolutionPreset.medium`) or `Yüksek` (`high`), stored in the settings.
Frames are still made upright before inference (`[FRAME]` shows the size).

**`[BENCH]` procedure** (release build, assistant stopped, screen on, phone cool; repeat 2-3 times and take the median run):

1. Profile `fast`, press **Benchmark: model (30 kare)** -> inference/total p50, p95 on the fixed 640x480 bus frame (no camera).
2. Switch to `balanced` (after copying the `s` file), repeat. Same for FP16 files by renaming/pointing the profile path.
3. **Benchmark: kamera (30 kare)** with `Orta`, then with `Yüksek`: each frame is really captured, made upright and run through the model.
   Compare `yakalama` (capture) p50/p95, `çıkarım`/`toplam` p50/p95, `kare=WxH` and average KB, and the quality line
   (mean top confidence and mean detections; point the camera at the same static scene both times).
4. Output lines (also in `adb logcat -s flutter | findstr BENCH`):
   `[BENCH] <label> kare=N atlanan=K`, `... çıkarım p50= p95= | toplam p50= p95= | yakalama p50= p95= (ms)`,
   `... kalite: ort. en yüksek güven= ort. tespit= kare= ort. KB`, `... bellek: rss= tepe=`.
   The first 3 frames are warm-up and are not counted. Memory is the process RSS (`ProcessInfo`), which includes the Flutter engine.

Measured results on the phone: **pending** (needs the device). Fill this table:

| Date | Phone | Profile / model file | Resolution | capture p50/p95 | inference p50/p95 | total p50/p95 | top conf | RSS |
|---|---|---|---|---|---|---|---|---|
| | Redmi Note 9 | fast (yolo26n INT8) | medium | | | | | |
| | Redmi Note 9 | fast (yolo26n INT8) | high | | | | | |
| | Redmi Note 9 | balanced (yolo26s INT8) | medium | | | | | |

**Proposed rule for choosing a profile automatically (NOT implemented; the user picks the profile manually for now):** on first run,
if the phone has >= 6 GB RAM and a quick `[BENCH]` of `balanced` on the fixed frame gives total p95 <= 250 ms (about 1.5x the current
`fast` p50 of 160 ms on the Redmi Note 9, within the 600 ms frame period with headroom for fusion/TTS), suggest `balanced`, keep
`fast` otherwise; never switch silently and re-measure after OS updates. Needs the real numbers above before choosing the threshold.

<!-- RESULTS:START -->
## Model comparison (auto-generated)

_Pending: no user photo set yet. Run the command above._
<!-- RESULTS:END -->

### Comparing runs: `[DETECT]` and `[METRICS]` threshold lines

Every run logs the active thresholds so results can be compared across settings:
`[DETECT] eşikler: model=0.20 overlay=0.40 medium=0.40 high=0.60 sınıfa-özel-high={...} genel-engel=0.45 görüntü-yalnız=0.45 doğrulama=2/3 anlık=0.60 tehlike<=500mm orta-stil=hedged`
once at start, one `[DETECT] #<frame> ham=N overlay=N >=medium=N >=high=N engel=N en-yüksek=class@conf,... | ov=0.40 med=0.40 hi=0.60`
line per analysed frame, and the same threshold string as `[METRICS] eşikler: ...` in the end-of-run summary.
