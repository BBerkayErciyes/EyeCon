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

## 6. Model profile, variant, in-app benchmark, confidence scale, capture resolution

### 6.1 Profile and variant (model x precision without renaming files)

**Profiles** (`assets/config/detection_policy.json` -> `modelProfiles`): `fast` = `assets/models/yolo26n_int8.tflite` (the default; **unchanged**),
`balanced` = `assets/models/variants/yolo26s_int8.tflite`. Each profile may override thresholds (`overrides`), because a different model has a
different score scale. The profile is stored in the settings database and chosen in **Geliştirici: model ve ölçüm** on the home screen (phone
and mock environments; locked while the assistant runs).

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
`yolo26n_int8` = the default model, `variants/yolo26n_int8` = the same-named variant file (the selector shows the short name and size).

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
| | yolo26n_int8 (default) | model | 640x640 | | - | | |
| | variants/yolo26n_int8 | model | 640x640 | | - | | |
| | variants/yolo26n_w8a32 | model | 640x640 | | - | | |
| | variants/yolo26s_int8 | model | 640x640 | | - | | |
| | variants/yolo26s_w8a32 | model | 640x640 | | - | | |
| | yolo26n_int8 (default) | kamera medium / high | 640x640 | | | | |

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

INT8 variants report lower scores than float for the same detection, so one threshold does not mean the same thing across files. The scale maps
them back: `score' = min(1, score x scale)`, applied to **all** detections (overlay, `[DETECT]`, announcements, fusion) right after the model
and before any threshold, via a wrapper that exists only when the scale differs from 1.0.

```json
"confidenceScale": {
  "enabled": false,                       // master switch; the developer-panel switch overrides it per session
  "default": 1.0,                         // models not listed
  "variants": { "yolo26n_int8": 1.27, "variants/yolo26n_int8": 1.15, "variants/yolo26s_int8": 1.08, "variants/yolo26n_w8a32": 1.0, ... }
}
```

* **Off by default.** With `enabled: false` and the panel switch ("Güven ölçeğini uygula") off, every variant uses 1.0, so behaviour is
  byte-for-byte the same as before. The switch is not persisted; it is locked while the assistant runs (the model is rebuilt when it changes).
* **Keys are the path under `assets/models/`, without `.tflite`**: `yolo26n_int8` is the **default model** (calibrated on 8 images) and
  `variants/yolo26n_int8` is the same-named **variant file** (300+ image calibration). They are different models with different score
  levels, so they get different scales (a key of just the file name would have applied one file's scale to the other). The same key is what the
  logs print (`[DETECT] model:`, `v=`, `[BENCH] varyant=`).
* **Proposed values** = 1 / measured ratio: variants n int8 0.87 -> **1.15**, s int8 0.93 -> **1.08**, w8a32 1.00 -> **1.0** (Colab, against
  float32 `.tflite`); default model 0.692 / 0.881 = 0.785 -> **1.27** (measured here against the float `.pt`). All from one sample image;
  `float16` and `float32` stay 1.0. The panel shows the proposed value for the active model next to the switch.
* **Limit:** the model's own `modelConfidence` (0.20) cut happens *before* the scale, so a scale above 1 does not revive detections the model
  already dropped (an INT8 score of 0.18 would have scaled to 0.21 but is never seen). Lower `modelConfidence` for that variant via a
  `modelProfiles.*.overrides` entry if needed.
* **Do not enable the scale and retune `classHighConfidence` at the same time**: the per-class table from `compare_models.py` is per file; pick
  one approach per file (scale the scores, or set per-file thresholds).

**How to calibrate** (once you have the photo set, `ai_vision_models/photos/` + `labels.csv`, and the variants in `weights/variants/` named as in
`compare_models.py`; `n_int8` is the current default `weights/yolo26n_int8.tflite`, `n_int8c` is the calibrated `weights/variants/yolo26n_int8.tflite`):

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

**Proposed rule for choosing a profile automatically (NOT implemented; the user picks manually):** on first run, if the phone has >= 6 GB RAM
and a quick `[BENCH]` of `balanced` on the fixed frame gives total p95 <= 250 ms (about 1.5x the current `fast` p50 of 160 ms on the Redmi Note 9,
within the 600 ms frame period with headroom for fusion/TTS), suggest `balanced`; keep `fast` otherwise; never switch silently and re-measure
after OS updates. It needs the real numbers in 6.2 first.

<!-- RESULTS:START -->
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

## Model comparison (auto-generated)

_Pending: no user photo set yet. Run the command above._
<!-- RESULTS:END -->

### Comparing runs: `[DETECT]` and `[METRICS]` threshold lines

Every run logs the active thresholds so results can be compared across settings:
`[DETECT] eşikler: model=0.20 overlay=0.40 medium=0.40 high=0.60 sınıfa-özel-high={...} genel-engel=0.45 görüntü-yalnız=0.45 doğrulama=2/3 anlık=0.60 tehlike<=500mm orta-stil=hedged`
once at start, one `[DETECT] #<frame> ham=N overlay=N >=medium=N >=high=N engel=N en-yüksek=class@conf,... | ov=0.40 med=0.40 hi=0.60`
line per analysed frame, and the same threshold string as `[METRICS] eşikler: ...` in the end-of-run summary.
