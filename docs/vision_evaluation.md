# YOLO quality: evidence, policy and evaluation procedure

> Labelled photo set (2026-11-08): photos are labelled with `docs/photo_labeling_guide.md` (Turkish) and evaluated per app
> profile with `tools/model_eval/` (see its `README.md`; PC only, no phone latency).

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

## 6. Model profile, variant, in-app benchmark, confidence scale, capture resolution

### 6.1 Profile and variant (model x precision without renaming files)

**Profiles** (`assets/config/detection_policy.json` -> `modelProfiles`, decision log in section 7):

| Profile | Model file | Speed (Redmi Note 9) | Chosen |
|---|---|---|---|
| `fast` | `variants/yolo26n_int8.tflite` (INT8, 300+ image calibration) | ~145 ms | automatically in **Saver** and under the **low-battery** override |
| `balanced` (default) | `variants/yolo26n_w8a32.tflite` (weight-only int8, float32 activations) | ~195 ms | automatically in **Home** and **Full** |
| `accurate` | `variants/yolo26s_w8a32.tflite` | ~400 ms | **manual only**: never chosen automatically |
| `eyecon89` | `variants/yolo26n_eyecon89_w8a32_try4.tflite` (89 classes, w8a32) | not measured on phone | **manual only** (trial): never chosen automatically, see "EyeCon 89-class `try4`" below |
| `eyecon89_try6` | `variants/yolo26n_eyecon89_w8a32_try6.tflite` (89 classes, w8a32, trained 2026-12-12, sha256 `6255535c...`) | not measured on phone | **manual only** (trial); iOS: `yolo26n_eyecon89_try6.mlpackage.zip` (local, not in repo) |
| `eyecon89_try7` | `variants/yolo26n_eyecon89_w8a32_try7.tflite` (89 classes, w8a32, trained 2026-12-13, sha256 `73712d79...`) | not measured on phone | **manual only** (trial); iOS: `yolo26n_eyecon89_try7.mlpackage.zip` (local, not in repo) |

`try6` and `try7` have the same 89 classes in the same order as `try4` (checked in the embedded `metadata.json`), so the label list is unchanged and both
reuse the `eyecon89` class settings (`trainedClasses`, `barrier_bollard`/`trash_bin` 0.60). No COCO gate or phone numbers yet. **The dataset licence
review below still applies to `try6`/`try7`** (same eyecon89 data). On iOS the selector lists all 6 profiles; try6/try7 use their own Core ML zips like try4 (export settings: `docs/ios_build.md`,
imgsz 640, same 89 classes in the same order). If a zip is missing from the app bundle, iOS logs `[MODEL] iOS: ...` and loads the baseline COCO model.

**EyeCon 89-class `try4` (profile `eyecon89`, manual only).**

Same export as the baseline `yolo26n_w8a32` (Ultralytics 8.4.183, w8a32, imgsz 640, `end2end=false`), 2.9 MB, tracked in git like the
other profile models. Classes: 0-79 COCO, 80 `stairs_up`, 81 `stairs_down`, 82 `curb`, 83 `pole`, 84 `sign`, 85 `pothole`,
86 `open_manhole`, 87 `barrier_bollard`, 88 `trash_bin`. The default stays `balanced`; `eyecon89` is picked only in the developer panel.

**COCO gate: passed.** COCO mean mAP50 0.559 (baseline) -> 0.530 (`try4`).

New classes, validation mAP50 (reported by the teammate):

| Index | Class | Spoken | mAP50 | `high` (eyecon89) |
|---|---|---|---|---|
| 80 | `stairs_up` | merdiven yukarı | 0.936 | 0.60 |
| 81 | `stairs_down` | merdiven aşağı | 0.895 | 0.60 (hazard) |
| 82 | `curb` | kaldırım kenarı | 0.769 | 0.60 |
| 83 | `pole` | direk | 0.752 | 0.55 |
| 87 | `barrier_bollard` | bariyer | 0.852 | 0.60 |
| 88 | `trash_bin` | çöp kutusu | 0.853 | 0.60 |

**Per-profile classes.** The global `untrainedClasses` still lists all five classes 84-88 (the other profiles' models never output them).
`modelProfiles.eyecon89.trainedClasses` (`barrier_bollard`, `trash_bin`) takes them out of `untrainedClasses` and into `obstacleClasses`
**for this profile only**, with its own `classHighConfidence` (0.60, conservative until campus tests). `sign`, `pothole` and `open_manhole`
had no training data and stay dropped for every profile (`test/domain/hazard_classes_test.dart`).

**Caveats.**
- The validation split is image-level, so the numbers above are probably optimistic; thresholds stay conservative until campus testing.
- `sign`, `pothole`, `open_manhole` are untrained.
- **Licences:** all 20 training sources are Roboflow datasets whose original licences were not verified; most say CC BY 4.0, Ming Chuan
  has no licence name, the lowbollard licence page could not be read. **Attribution and licence review is needed before any release.**
- Not measured on a phone yet (latency, `[DETECT]` lines); not tried on iOS (the Core ML zip is local, see `docs/ios_build.md`).

**EyeCon 89-class variant `yolo26n_eyecon89_w8a32_try2` (not in the repo): status REJECTED for demo; superseded by `try4` above.** The model file is **not tracked** (a local,
gitignored copy only); this branch carries the infrastructure for a custom-class model, no model. Do not use `try2` as a default or a demo model.

COCO regression of `try2` against the baseline `yolo26n_w8a32` (reported by the teammate, mAP50 per class):

| Class | Baseline | try2 | Change |
|---|---|---|---|
| person | 0.756 | 0.630 | -17 % |
| chair | 0.442 | 0.158 | -64 % |
| laptop | 0.734 | 0.289 | -61 % |
| backpack | 0.209 | 0.087 | -58 % |
| car | 0.578 | 0.090 | -84 % |
| bicycle | 0.502 | 0.045 | -91 % |
| traffic light | 0.441 | 0.091 | -79 % |
| **mean (80 COCO classes)** | **0.563** | **0.278** | **-51 %** |

**Gate for `try3` (decision on 12 Dec):** person, chair, laptop and backpack must each reach **>= 90 % of the baseline mAP50** 
(the acceptance rule further down still applies as well). Otherwise the baseline stays the default.

**How a new model is added (data, not code).** Drop the file into `assets/models/variants/` (it is a variant, no profile points at it), then edit only
`assets/config/detection_policy.json`: `obstacleClasses` and `classHighConfidence` (trained classes), `untrainedClasses` (classes the model has names for
but never trained: dropped before everything else), `hazardClasses` (vision-only drops). Classes trained only in one profile's model go into that
profile's `trainedClasses` and `classHighConfidence` (see `eyecon89`). The compiled Dart defaults are COCO-only and need no change
(`test/domain/hazard_classes_test.dart` runs every rule on the JSON as the app loads it). A new class still needs its Turkish name in
`obstacle_announcement_formatter.dart` and in `tools/model_eval/coco_classes.py`.

Details of `try2` (kept for reference; the validation numbers below were probably inflated):

- Selectable only in the developer variant selector; no profile, power mode or default points at it.
- Same export as the baseline `yolo26n_w8a32`: 640x640, `end2end=false`, w8a32, ultralytics 8.4.183, 2.9 MB. Output tensor read with
  `ai-edge-litert` on the PC: **`[1, 93, 8400]`** (baseline `[1, 84, 8400]`), so the plugin takes the same non-end2end path (decode with `numClasses = features - 4`, then NMS).
- Plugin NMS (`ultralytics_yolo` 0.6.16, `native-lib.cpp`) is **class-agnostic**: each anchor keeps only its best class, then boxes are
  suppressed by IoU (0.45) across all classes, up to 20 boxes. Overlapping objects of different classes can hide each other. Not measured on real scenes yet.

**Trained classes (80-83).** Validation of `try2` as reported by the teammate (P / R / mAP50). **Probably inflated**, see the warnings below.

| Index | Class | Spoken | P | R | mAP50 | Placeholder `high` |
|---|---|---|---|---|---|---|
| 80 | `stairs_up` | merdiven yukarı | 0.938 | 0.927 | 0.960 | 0.60 |
| 81 | `stairs_down` | merdiven aşağı | 0.946 | 0.881 | 0.946 | 0.60 (hazard, see below) |
| 82 | `curb` | kaldırım kenarı | 0.863 | 0.751 | 0.841 | 0.60 |
| 83 | `pole` | direk | 0.903 | 0.833 | 0.911 | 0.55 |

**Untrained classes (84-88): `sign`, `pothole`, `open_manhole`, `barrier_bollard`, `trash_bin`.** They saw **no training data**. Whatever the model outputs for
them is noise. `untrainedClasses` in `detection_policy.json` drops them before everything else: no announcement, no generic "engel", no haptics, no box,
no recognition summary (`PolicyDetector` removes them from the raw list too; `test/domain/hazard_classes_test.dart`). Their Turkish names stay in the code, marked UNTRAINED.
Allowlist, thresholds and hazard handling for `pothole` and `open_manhole` wait for training data.

**Hazard rule (only `stairs_down`; a ToF sensor cannot see a drop, so it is a vision-only obstacle).**
Danger needs confidence >= the class high threshold **and** box centre in the lower half of the frame **and** the class seen in 2 of 3 frames
(or confidence >= 0.80 at once); anything else is Warning, hedged ("muhtemelen") below the high threshold. Spoken form has no distance
("Dikkat! Önde merdiven aşağı"). A missing detection is never spoken as "safe". The COCO-only models never output these classes, so the rule is inert for them.

**Known weaknesses of these numbers and of the data (reported by the teammate):**

- **Leakage warning.** The Roboflow sets were split at image level, so near-duplicate frames (augmentations, video frames) can sit in both train and val.
  The metrics above are probably inflated; the placeholder thresholds were raised for that reason, not derived from them.
- **Close-up domain gap.** The new images are mostly close-ups of a stair, curb or pole; a walking user sees them at a distance and at a shallow angle.
- **COCO regression is not measured.** Only 128 COCO images were mixed into training, so person, chair, laptop and backpack may have got worse.
- **Unlabeled objects.** People and cars appear in the new sets without boxes, which can teach the model to suppress them.
- **`curb` boxes were converted from segmentation masks** (looser, shape-dependent boxes).
- **`pole` has a single source dataset.**

**Acceptance rule before this model may become a default or a demo model:** (1) COCO regression on the same held-out set as the baseline: **person, chair, laptop and
backpack recall each within 5 points of `yolo26n_w8a32`**; (2) on-phone A/B against the baseline (p50 latency and `[DETECT]` lines, profile build);
(3) a walking test with the glasses. The placeholder entries in `detection_policy.json` (`obstacleClasses`, `classHighConfidence`) and `typicalObjectWidthsM` stay
marked PLACEHOLDER until PR curves exist.

`yolo26s_int8` is in no profile any more but stays in the developer variant selector. The old default `assets/models/yolo26n_int8.tflite`
(8-image coco8 calibration, sha `34dd4c3b...`) is no longer bundled; the identical file is kept as an archive in
`ai_vision_models/weights/yolo26n_int8.tflite` (used by `compare_models.py` as `n_int8`).

**Automatic choice** (`powerModeProfiles` in the JSON, `DetectionPolicy.profileForMode`): `lowBattery` (battery override) wins over the mode;
otherwise `home`/`full` -> `balanced`, `saver` -> `fast`. The JSON cannot make it pick `accurate` or any `eyecon89*` profile (`ModelProfile.isManualOnly`;
the value is ignored and tested). The panel switch
**Otomatik (güç moduna göre)** (stored in the settings DB, schema v4 `model_profile_auto`, default on) turns this off; then the three
segments become active and the pinned profile (any of the three) is used. The resolved profile is **latched when the assistant starts**
(mode taken from the stored last user mode and the current override) and released on stop: a mode change or low battery *while running* does not swap
the model under the live pipeline; it applies on the next Start. `[DETECT] model:` prints `profil <name> [otomatik: mod=<mode>|elle]`.

Each profile may override thresholds (`overrides`), because a different model has a different score scale (none do today). To revert the
whole decision, change the `modelPath` lines (and `defaultModelProfile` / `powerModeProfiles`) in the JSON; the four profile files are
the only variant files tracked by git (`.gitignore` exceptions), the rest of `variants/` stays local.

**Variant selector** (same panel, "Model dosyası (varyant)"): lists the `.tflite` files that are *actually bundled* in
`assets/models/variants/` (read from the app's `AssetManifest`, so nothing is hard-coded), each as `name · size MB`, plus the model's own
metadata (input size, `int8`/`w8a32`, calibration file, exporter version). The first entry, "Profil varsayılanı", keeps the profile's model.
Picking a file overrides the profile's model and is stored in the settings (schema v3, column `model_variant`; `null` = profile default).
If the stored file is no longer in the bundle the selector says so; pick the profile default again. The default model and the profile defaults
are unchanged.

`pubspec.yaml` declares the whole `assets/models/variants/` directory, so any file copied there is bundled on the next build and the folder may
also be empty. Verified: `flutter build apk --debug` with only `yolo26n_int8`, `yolo26n_w8a32`, `yolo26s_int8`, `yolo26s_w8a32` in it packs
exactly those four files (2.9 + 2.9 + 10.2 + 10.1 MB) next to the default model. The variant files are git-ignored.

The active model file is written to the logs:
`[DETECT] model: <key> (dosya: <asset path>, güven ölçeği x.xx, kapalı|AÇIK)` once per run, `v=<key> ... ölçek=x.xx` on every `[DETECT] #` line,
`[METRICS] model: ...` in the summary and `varyant=<key>` in the `[BENCH]` lines. `<key>` is the path under `assets/models/` without `.tflite`:
e.g. `variants/yolo26n_w8a32` (the selector shows the short name and size). Before 2026-11-02 the key `yolo26n_int8` meant the old 8-image default; it no longer exists in the app.

### 6.2 `[BENCH]` output

Procedure (release build, assistant stopped, screen on, phone cool; repeat 2-3 times and take the median):

1. Pick the variant, press **Benchmark: model (30 kare)**: inference/total p50, p95 on the fixed 640x480 frame (no camera).
2. Repeat for every variant you want to compare (n/s x int8/w8a32/...). No renaming or rebuilding between variants.
3. **Benchmark: kamera (30 kare)** with `Orta`, then `Yüksek`: real capture + upright + model. Point at the same static scene.

Lines (also in `adb logcat -s flutter | findstr BENCH`):

```
[BENCH] model (sabit kare) profil=fast çözünürlük=- kare=30 atlanan=0 sıra=tek
[BENCH] varyant=yolo26n_int8 giriş=640x640 kaynak=model güven-ölçeği=1.00 (kapalı)
[BENCH] model: asset=assets/models/yolo26n_int8.tflite dosya=<mutlak yol> boyut=2930728 B sha256=<64 hex> kalibrasyon=coco8.yaml exporter=8.4.183
[BENCH] çıkarım p50=.. p95=.. ms | toplam p50=.. p95=.. ms [| yakalama p50=.. p95=.. ms]
[BENCH] kalite: ort. en yüksek güven=0.69 [(ölçekli x1.15=0.79)] ort. tespit=.. kare=WxH ort. .. KB
[BENCH] bellek: rss=.. MB tepe=.. MB
[BENCH] özet-başlık: varyant | sha256 | giriş | kaynak | sıra | çıkarım p50/p95 ms | yakalama p50/p95 ms | ort. en yüksek güven | rss MB
[BENCH] özet: yolo26n_int8 | 34dd4c3b0d48 | 640x640 | kamera medium | tek | 150/190 | 420/510 | 0.79 | 410
```

`sha256` in the summary is the first 12 hex digits of the file the plugin actually loaded; two rows with different variants must never share it
(see 6.6). `sıra` is `tek` for a single run, or `ileri|ters k/N t+Ns` inside an all-models run.

The last two lines are the copyable table: paste the `özet-başlık` once, then one `özet` row per run. The first 3 frames are warm-up and not
counted. `giriş` is the model's input size read from its embedded metadata (`bilinmiyor` if absent). `rss` is the process RSS (includes the
Flutter engine). The benchmark uses the raw model, so `ort. en yüksek güven` is unscaled; when the scale is on, the scaled value is shown too.

Phone results: **pending** (needs the device). Fill:

| Date | Variant | Source | Input | inference p50/p95 | capture p50/p95 | top conf | RSS MB |
|---|---|---|---|---|---|---|---|
| | variants/yolo26n_int8 (fast) | model | 640x640 | | - | | |
| | variants/yolo26n_w8a32 (balanced) | model | 640x640 | | - | | |
| | variants/yolo26s_int8 | model | 640x640 | | - | | |
| | variants/yolo26s_w8a32 (accurate) | model | 640x640 | | - | | |
| | variants/yolo26n_w8a32 (balanced) | kamera medium / high | 640x640 | | | | |

### 6.3 Variants measured on the PC (reference numbers)

Top class score on the same sample image (`bus.jpg`), `ai_edge_litert`, plugin-layout check (`colab_export.py`), run on this PC with the files
copied to `variants/` (the Colab run reported 0.87 / 0.93 / 1.00 against the float32 `.tflite`; this table is against the float `.pt`):

| File | Size | Layout | Top score | vs float `.pt` | Calibration |
|---|---|---|---|---|---|
| float `.pt` yolo26n / yolo26s | 5.5 / 20.4 MB | - | 0.881 / 0.923 | 1.00 | - |
| current app model `yolo26n_int8` | 2.93 MB | uyumlu-ham | 0.692 | 0.78 | `coco8.yaml` (8 images) |
| `variants/yolo26n_int8` | 2.93 MB | uyumlu-ham | 0.786 | 0.89 | 300+ images (`calib.yaml`) |
| `variants/yolo26n_w8a32` | 2.88 MB | uyumlu-ham | 0.900 | 1.02 | none (weight-only) |
| `variants/yolo26s_int8` | 10.24 MB | uyumlu-ham | 0.859 | 0.93 | 300+ images |
| `variants/yolo26s_w8a32` | 10.09 MB | uyumlu-ham | 0.932 | 1.01 | none |

So the calibration set alone lifted the `n` INT8 ceiling from 0.69 to 0.79, and the weight-only `w8a32` has no score compression. One image is
a very small sample; the scale proposals below come from the user's Colab ratios and must be re-measured on the photo set (6.4).

### 6.4 Confidence scale (`confidenceScale` in `detection_policy.json`)

**Decision (2026-11-02): off for every variant, and every value is 1.0.** The on-device `[COMPARE]` runs show that INT8 does not compress scores
by a constant factor (`n_int8` vs `n_w8a32`, same scene):

| Object | `n_int8` | `n_w8a32` | w8a32 / int8 |
|---|---|---|---|
| laptop | 0.79 | 0.91 | 1.15 |
| left bottle | 0.79 | 0.80 | 1.01 |
| right bottle | 0.50 | 0.85 | 1.70 |
| mouse | 0.50 | 0.85 | 1.70 |

The ratio runs from 1.0x to 1.7x *per object*, and the objects that INT8 compresses most are the weak (low-score) ones. A single multiplier
would leave the 0.79 objects almost right and still miss the 0.50 ones, or over-correct the first group. The earlier proposals (1.27 / 1.15 /
1.08, derived from one `bus.jpg` frame) are withdrawn; the mechanism below stays in the code for experiments only. The new fast model also
makes the old 1.27 moot (the 8-image default is gone). The per-file `classHighConfidence` approach or simply using `w8a32` is the way forward.

The rest of this section describes the mechanism. INT8 variants report lower scores than float for the same detection, so one threshold does not mean the same thing across files. The scale maps
them back: `score' = min(1, score x scale)`, applied to **all** detections (overlay, `[DETECT]`, announcements, fusion) right after the model
and before any threshold, via a wrapper that exists only when the scale differs from 1.0.

```json
"confidenceScale": {
  "enabled": false,                       // master switch; the developer-panel switch overrides it per session
  "default": 1.0,                         // models not listed
  "variants": { "variants/yolo26n_int8": 1.0, "variants/yolo26s_int8": 1.0, "variants/yolo26n_w8a32": 1.0, ... }   // all 1.0 since the 2026-11-02 decision
}
```

* **Off by default.** With `enabled: false` and the panel switch ("Güven ölçeğini uygula") off, every variant uses 1.0, so behaviour is
  byte-for-byte the same as before. The switch is not persisted; it is locked while the assistant runs (the model is rebuilt when it changes).
* **Keys are the path under `assets/models/`, without `.tflite`**: `yolo26n_int8` is the **default model** (calibrated on 8 images) and
  `variants/yolo26n_int8` is the same-named **variant file** (300+ image calibration). They are different models with different score
  levels, so they get different scales (a key of just the file name would have applied one file's scale to the other). The same key is what the
  logs print (`[DETECT] model:`, `v=`, `[BENCH] varyant=`).
* **Withdrawn proposals (historical)** = 1 / measured ratio: variants n int8 0.87 -> **1.15**, s int8 0.93 -> **1.08**, w8a32 1.00 -> **1.0** (Colab, against
  float32 `.tflite`); default model 0.692 / 0.881 = 0.785 -> **1.27** (measured here against the float `.pt`). All from one sample image;
  `float16` and `float32` stay 1.0. The panel shows the proposed value for the active model next to the switch.
* **Limit:** the model's own `modelConfidence` (0.20) cut happens *before* the scale, so a scale above 1 does not revive detections the model
  already dropped (an INT8 score of 0.18 would have scaled to 0.21 but is never seen). Lower `modelConfidence` for that variant via a
  `modelProfiles.*.overrides` entry if needed.
* **Do not enable the scale and retune `classHighConfidence` at the same time**: the per-class table from `compare_models.py` is per file; pick
  one approach per file (scale the scores, or set per-file thresholds).

**How to calibrate** (once you have the photo set, `ai_vision_models/photos/` + `labels.csv`, and the variants in `weights/variants/` named as in
`compare_models.py`; `n_int8` is the archived 8-image `weights/yolo26n_int8.tflite` (no longer in the app), `n_int8c` is the calibrated `weights/variants/yolo26n_int8.tflite`, which is the `fast` profile model):

```
cd ai_vision_models
python scripts/compare_models.py --images photos --labels photos/labels.csv --variants n_fp32,n_int8,n_int8c,n_w8a32,s_fp32,s_int8,s_w8a32 --write-doc ../docs/vision_evaluation.md
```

The report has a section "Önerilen güven ölçeği": scale = 1 / median(variant score / reference score) over every (photo, class) found by both
(each >= 0.30), the number of pairs, the reference used (`*_fp32` `.tflite`, else the `.pt`), and a ready JSON block. Rows with fewer than 10
pairs are marked "HAYIR (az veri, kullanmayın)". Copy the JSON values into `confidenceScale.variants`, rebuild, switch the scale on in the
panel, and verify with `[DETECT]` (`ölçek=`) and `[BENCH]` (`ölçekli`) that an INT8 file now reaches the same `>=medium`/`>=high` counts as
float32 on the same scene. Only then consider `enabled: true`.

### 6.5 Capture resolution and automatic profile choice

The panel also selects `Orta` (default, `ResolutionPreset.medium`) or `Yüksek` (`high`); frames are still made upright before inference
(`[FRAME]` shows the size).

**Choosing a profile automatically:** done by power mode (6.1, decision in section 7): Saver and low battery -> `fast`, Home and Full ->
`balanced`, `accurate` only by hand. A hardware-based rule (RAM / quick `[BENCH]` on first run) is still not implemented and not needed
for this phone; revisit only if another device class is supported.

### 6.6 Which file was really loaded; all-models run; same-frame comparison

**Bug found (identical `[BENCH]` for the default and `variants/yolo26n_int8`, top conf 0.69, 6.0 detections).** The two files differ on disk
(sha256 `34dd4c3b...` vs `e49c16c7...`, 2 930 728 vs 2 931 009 bytes, different calibration data) but `ultralytics_yolo` 0.6.16 copied
every `assets/...` model to `<documents>/<file name>` (`yolo_model_resolver.dart`, `_copyFlutterAssetToDocuments`) and **reused that copy
without looking at its content**. Whichever same-named file loaded first won, and it also survived app updates. The app now stages the file
itself (`ModelFileStager`): `<app support>/eyecon_models/<sha256[0..16]>_<name>.tflite`, content-addressed, and hands the plugin that
absolute path, so the plugin's asset cache is never involved (it also removes the old `<documents>/<name>.tflite` copy). Different content
means a different path, so two files can never be confused (the GPU program cache key `name_length` is unique too). Files from older app
versions stay in that folder (a few MB each; clear app data to drop them).

Every model load is logged and shown in `[BENCH]`:

```
[MODEL] yüklendi: varyant=variants/yolo26n_int8 asset=assets/models/variants/yolo26n_int8.tflite dosya=/data/user/0/.../eyecon_models/e49c16c750d64f48_yolo26n_int8.tflite boyut=2931009 B sha256=e49c16c7... kalibrasyon=<file> exporter=8.4.183 (yeni yazıldı)
```

If two different variants ever show the same `sha256`, the file selection is wrong; if they show different `sha256` but identical numbers,
the models really behave alike on that input.

**All-models run** (developer panel): **Benchmark: tüm modeller (model|kamera)** measures both profile defaults and every file in `variants/`
one after another (default first). Switch **Ters sıra** runs the same list last-to-first. Run forward and then reversed: if the file that was
slow when measured late becomes fast when measured first (and vice versa), the difference is thermal throttling / warm-up, not the model.
Each result carries `sıra=ileri|ters k/N t+Ns` (seconds since the sequence started), the sequence starts with
`[BENCH] sıra: ileri | N model: a -> b -> ...`, and ends with `dizi-özet başlık` + one `dizi-özet:` row per model in measured order.

**Same-frame comparison** (**Aynı kareyi tüm modellerle karşılaştır**; **Karşılaştır: sabit kare** uses the bundled bus image): captures one
camera frame (the second one, after auto-exposure settles) and runs it through every model sequentially, three timed runs each (median
shown). No labels needed. Output as `[COMPARE]` lines and on screen, with a thumbnail of the frame:

```
[COMPARE] kare=kamera medium 1280x720 238 KB model=5 (ham tespit: ...)
[COMPARE] 1/5 yolo26n_int8 sha=34dd4c3b0d48 çıkarım=152 ms tespit=3: person 0.69 [0.12,0.30,0.55,0.98]; microwave 0.31 [...]
[COMPARE] tablo-başlık: sınıf | yolo26n_int8 | variants/yolo26n_int8 | variants/yolo26s_int8 | ...
[COMPARE] tablo: person | 0.69 | 0.79 | 0.85 | ...
[COMPARE] tablo: microwave | 0.31 | - | - | ...
[COMPARE] yalnızca bazı modellerde: microwave (yolo26n_int8)
```

The table shows, per class, each model's best confidence (`(xN)` = N boxes). The last line lists classes that only some models saw: those are
the false-positive candidates (or misses). Detections are raw model output (above the 0.20 model threshold, no policy, no confidence
scale), the same frame goes to every model, and boxes are normalised `[left,top,right,bottom]`.

## 7. Decision log: detection profiles (2026-11-02)

### 7.1 What was measured (Redmi Note 9, release build, `[BENCH]`/`[COMPARE]`)

| Item | Result |
|---|---|
| Loader bug | The default and `variants/yolo26n_int8` produced identical `[BENCH]` numbers because the plugin reused a same-named cached copy (6.6). Fixed before these measurements; each file is now loaded from a content-addressed path and logged with its sha256. |
| Latency (inference p50) | `n_int8` ~145 ms, `n_w8a32` ~195 ms, `s_w8a32` ~400 ms |
| Scores, same scene (`n_int8` / `n_w8a32`) | laptop 0.79 / 0.91, left bottle 0.79 / 0.80, right bottle 0.50 / 0.85, mouse 0.50 / 0.85 (ratio 1.0x-1.7x per object) |
| Calibration effect (PC, `bus.jpg`) | 8-image default 0.69 -> 300+ image calibration 0.79 -> weight-only `w8a32` 0.90 (float 0.88) |

### 7.2 What was decided

1. `fast` = calibrated `yolo26n` INT8 (replaces the old default; the 8-image file is no longer bundled, archived under `ai_vision_models/weights/`).
2. `balanced` (**new default**) = `yolo26n_w8a32`; `accurate` = `yolo26s_w8a32`, manual only; `yolo26s_int8` dropped from the profiles but kept in the developer selector.
3. Saver and low battery use `fast`; Home and Full use `balanced`. The profile is fixed when the assistant starts.
4. `confidenceScale` stays off and every value is 1.0 (6.4).
5. No threshold was changed (overlay 0.40, tiers 0.40 / 0.60, per-class high, generic 0.45, vision-only 0.45, instant 0.60, smoothing 2/3).

Existing installs: the DB migration (v4) sets `model_profile_auto = 1` for stored rows, so an old stored `fast`/`balanced` pin is ignored until the
user turns the automatic switch off. New default pinned profile (used only when automatic is off) is `balanced`.

### 7.3 Do the thresholds still make sense for `w8a32`? (reported, not changed)

`w8a32` has no score compression, so its scores are higher than INT8 ones. Applying the *current* rules (`ObstacleDetectionFilter`) to the measured
objects:

| Object (class rule) | `n_int8` | `n_w8a32` | Result with `n_int8` | Result with `n_w8a32` |
|---|---|---|---|---|
| laptop (obstacle, high 0.55) | 0.79 | 0.91 | named, instant (>= 0.60) | named, instant: no change |
| left bottle (not in allowlist -> generic, >= 0.45) | 0.79 | 0.80 | anonymous "engel", instant | no change |
| right bottle (generic) | 0.50 | 0.85 | anonymous "engel", **needs 2-of-3 frames** | anonymous "engel", **instant** |
| mouse (in `ignoredClasses` -> generic, >= 0.45) | 0.50 | 0.85 | anonymous "engel", **needs 2-of-3 frames** | anonymous "engel", **instant** |

Nothing is broken: the ordering `model 0.20 <= overlay 0.40 <= medium 0.40 <= high 0.60` holds and all measured objects land in a sensible tier. Things
that look different with `w8a32` and are worth watching (all rest on the *unmeasured* false-positive behaviour, 7.4):

1. **Generic "engel" path + instant bypass.** Non-obstacle classes (bottle, mouse, microwave...) are announced as "engel" from 0.45 and skip the
   2-of-3 confirmation from 0.60. Under INT8 a weak object (0.50) waited for confirmation; under `w8a32` the same object scores 0.85 and is
   announced at once, and in phone mode it also drives distance and vibration. Real objects that are not obstacles will therefore be reported more
   readily. If it is too chatty, raise `genericMinConfidence` or `instantConfidence` for the `balanced` profile via `modelProfiles.balanced.overrides`
   (config only), or exclude more classes.
2. **Per-class `high` values (person 0.55, laptop 0.55, tv/fridge 0.60, bench/potted plant 0.50) were lowered for INT8 compression.** `w8a32` scores
   do not need that headroom, so a false `person`/`laptop` at 0.55-0.60 would now be *named*. Probably harmless for true detections (they score
   0.8+), but it removes a safety margin against false positives that does not exist for INT8.
3. **The "muhtemelen" (hedged) tier shrinks.** Objects that INT8 left at 0.40-0.60 (hedged) tend to reach 0.8+ with `w8a32`, so they are named
   directly. That is the intended improvement, but "muhtemelen X" will be heard less often.
4. `fast` (calibrated INT8, 0.79 top score vs 0.69 for the old default) sits slightly higher than the thresholds were tuned for; the effect is small
   and in the same direction as 1-3.
5. The overlay threshold 0.40 behaves the same for both files; with `w8a32` more drawn boxes carry high percentages.

### 7.4 Still unmeasured

* **False-positive behaviour** of `n_w8a32` / `s_w8a32` vs INT8: whether `microwave`, `person`, `tv`... appear on empty or cluttered scenes, and at
  what score. This is exactly what the `[COMPARE]` table (`yalnızca bazı modellerde:` line) and the photo set (`compare_models.py` per-class
  precision/recall/FP) should answer; the threshold review above should be repeated with those numbers.
* Per-class `classHighConfidence` for `w8a32` (needs the photo set).
* Thermal behaviour of `balanced` over a long run (use the reversed all-models order, 6.6).
* The `accurate` profile in the live assistant (400 ms per frame is slower than the ~600 ms frame period allows headroom for; check dropped frames).
* Battery cost of `balanced` in Full mode.

<!-- RESULTS:START -->
## Model comparison (auto-generated)

_Pending: no user photo set yet. Run the command above._
<!-- RESULTS:END -->

### Comparing runs: `[DETECT]` and `[METRICS]` threshold lines

Every run logs the active thresholds so results can be compared across settings:
`[DETECT] eşikler: model=0.20 overlay=0.40 medium=0.40 high=0.60 sınıfa-özel-high={...} genel-engel=0.45 görüntü-yalnız=0.45 doğrulama=2/3 anlık=0.60 tehlike<=500mm orta-stil=hedged`
once at start, one `[DETECT] #<frame> ham=N overlay=N >=medium=N >=high=N engel=N en-yüksek=class@conf,... | ov=0.40 med=0.40 hi=0.60`
line per analysed frame, and the same threshold string as `[METRICS] eşikler: ...` in the end-of-run summary.
