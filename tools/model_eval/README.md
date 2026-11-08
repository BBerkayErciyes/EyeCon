# model_eval: compare the app's detection models on labelled photos

Runs the app's YOLO26 TFLite models on a folder of labelled photos **on a PC** and reports
per-class precision / recall / F1, a threshold sweep and a detection-only obstacle guess.
Labelling instructions (Turkish): [`docs/photo_labeling_guide.md`](../../docs/photo_labeling_guide.md).

## Setup (Windows, repo root)

The repo's `.venv` already has what is needed (`ultralytics`, which runs `.tflite` files through
`ai-edge-litert`). For a new environment:

```bat
python -m venv .venv
.venv\Scripts\python -m pip install ultralytics ai-edge-litert
```

Checked on Windows 11, Python 3.14, ultralytics 8.4.183, ai-edge-litert 2.3.0. No GPU needed.

## Run

```bat
:: 1. check labels.csv only (fast, no model; run this after every edit)
.venv\Scripts\python tools\model_eval\evaluate.py --labels PHOTOS\labels.csv --check-only

:: 2. full evaluation (images default to the labels.csv folder)
.venv\Scripts\python tools\model_eval\evaluate.py --labels PHOTOS\labels.csv --out tools\model_eval\out

:: dry run with the two repo images
.venv\Scripts\python tools\model_eval\evaluate.py --labels tools\model_eval\sample\labels.csv ^
    --images mobile_app\assets\benchmark
```

Options: `--profiles fast,balanced` (subset), `--thresholds 0.25,0.35,0.5` (extra global
thresholds), `--policy` / `--models-root` (other policy file or model folder).

Exit codes: 0 ok, 1 `--check-only` found labelled photos without an image file, 2 invalid
`labels.csv` (every problem is listed with its line number and a suggestion, e.g.
`unknown class "sandalye". Did you mean "chair"?`).

## Input

`labels.csv` (UTF-8): `filename,objects,obstacle`

```csv
filename,objects,obstacle
oda_01.jpg,chair;couch;tv,yes
koridor_02.jpg,,no
```

- `objects`: English COCO class names embedded in the model, `;`-separated, each class once;
  empty = none visible. The 80 allowed names are in `coco_classes.py` (with Turkish names);
  the tool checks at runtime that each model's embedded list is the same.
- `obstacle`: `yes` / `no` (something blocks the path within ~2 m).
- Lines starting with `#` are ignored.

## What is evaluated

- **Profiles** from `mobile_app/assets/config/detection_policy.json` (`modelProfiles`: fast,
  balanced, accurate) plus every `.tflite` in `assets/models/variants/` that no profile uses
  (today: `s_int8`).
- **Thresholds**: the extra values (default 0.25, 0.35, 0.5) plus the policy's
  `modelConfidence`, `mediumConfidence`, `genericMinConfidence`, `highConfidence`, plus `app`:
  the app's named-class rule (only `obstacleClasses`, each at `highConfidence` or its
  `classHighConfidence` value; other classes are never named).
- **Level**: (photo, class) presence: a class counts as found when one detection of it reaches
  the threshold. No box matching, no object counts (same level as
  `ai_vision_models/scripts/compare_models.py`).
- **Obstacle guess**: yes when an `obstacleClasses` detection reaches the threshold (`app`:
  `mediumConfidence`) or another non-ignored class reaches `genericMinConfidence`, as in
  `DetectionPolicy`.

## Output (`--out`, default `tools/model_eval/out/`, not tracked by git)

| File | Content |
|---|---|
| `detections.csv` | every detection: profile, filename, class, confidence, box (x1, y1, x2, y2) |
| `photos.csv` | per profile, threshold and photo: truth, found, TP / FP / FN classes, obstacle truth and guess |
| `metrics.csv` | per profile, threshold and class: support, TP, FP, FN, precision, recall, F1; `_micro` row = all classes |
| `summary.md` | per profile: threshold table (micro P / R / F1, macro F1, obstacle accuracy) and the best threshold |

Empty cells mean "undefined" (e.g. precision with no detections), not zero.

## Limitations

- **PC only. Phone latency is not measured here**; PC CPU times say nothing about the phone
  (NNAPI / GPU delegate, thermal state). Use the app's in-app benchmark (developer panel) for
  latency and FPS.
- The PC runtime (LiteRT via ultralytics) and the phone plugin (`ultralytics_yolo`) may differ
  slightly in pre- and post-processing, so scores can differ a little from the phone.
- Presence level only: two chairs and one found chair count as one TP.
- The obstacle guess has no distance or position (on the glasses the ToF sensors decide distance);
  it shows what vision alone would say.
- With fewer than ~30 photos the numbers are not meaningful (the summary says so).
- The app's temporal smoothing (N of M frames) is not applied; single photos only.

## Tests (no model needed)

```bat
.venv\Scripts\python -m unittest discover -s tools\model_eval\tests -v
```
