"""Evaluate the app's YOLO26 TFLite model profiles on a labelled photo folder (on a PC).

    .venv\\Scripts\\python tools/model_eval/evaluate.py --images PHOTOS --labels PHOTOS/labels.csv
    .venv\\Scripts\\python tools/model_eval/evaluate.py --labels PHOTOS/labels.csv --check-only

labels.csv columns: filename,objects,obstacle
    objects  = COCO class names (English, as embedded in the model) separated by ";";
               empty = none of the 80 classes is clearly visible
    obstacle = yes / no: something blocks the path within ~2 m in front of the glasses

Evaluation level is (photo, class) presence, as in ai_vision_models/scripts/compare_models.py:
a class is "found" in a photo when at least one detection of it reaches the threshold. No box
matching and no object counts (labelling stays a list of names).

PC timings are NOT phone latency; use the in-app benchmark for that (see README.md).
"""

import argparse
import csv
import difflib
import json
import os
import sys
from dataclasses import dataclass, field

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)

from coco_classes import CLASS_NAMES, COCO_NAMES, EYECON_NAMES, TURKISH_TO_ENGLISH  # noqa: E402

DEFAULT_POLICY = os.path.join(REPO, "mobile_app", "assets", "config", "detection_policy.json")
DEFAULT_MODELS_ROOT = os.path.join(REPO, "mobile_app")
DEFAULT_OUT = os.path.join(HERE, "out")
DEFAULT_SWEEP = (0.25, 0.35, 0.5)
IMAGE_EXTENSIONS = (".jpg", ".jpeg", ".png")
APP_THRESHOLD = "app"


# --------------------------------------------------------------------------- labels


class LabelError(ValueError):
    """labels.csv problems; `problems` holds one readable line per problem."""

    def __init__(self, problems):
        self.problems = problems
        super().__init__("labels.csv has problems:\n" + "\n".join("  - " + p for p in problems))


@dataclass
class Label:
    objects: frozenset
    obstacle: bool


def suggest_class(word, allowed=CLASS_NAMES):
    """Best guess for a wrong class name: Turkish word, or the closest English name."""
    key = word.strip().lower()
    if key in TURKISH_TO_ENGLISH:
        return TURKISH_TO_ENGLISH[key]
    close = difflib.get_close_matches(key, allowed, n=1, cutoff=0.6)
    return close[0] if close else None


def parse_objects(text, allowed=CLASS_NAMES):
    """'chair; Dining Table' -> ({'chair', 'dining table'}, []); bad names go to the problem list."""
    allowed_set = set(allowed)
    found, problems = set(), []
    for raw in (text or "").split(";"):
        name = " ".join(raw.split()).lower()
        if not name:
            continue
        if name in allowed_set:
            found.add(name)
            continue
        hint = suggest_class(name, allowed)
        tip = f' Did you mean "{hint}"?' if hint else " See the allowed list in docs/photo_labeling_guide.md."
        problems.append(f'unknown class "{raw.strip()}".{tip}')
    return frozenset(found), problems


def parse_obstacle(text):
    value = (text or "").strip().lower()
    if value == "yes":
        return True, None
    if value == "no":
        return False, None
    hint = {"evet": "yes", "hayır": "no", "hayir": "no", "y": "yes", "n": "no", "1": "yes", "0": "no"}.get(value)
    tip = f' Use "{hint}".' if hint else ' Use "yes" or "no".'
    return None, f'obstacle must be yes or no, got "{(text or "").strip()}".{tip}'


def read_labels(path, allowed=CLASS_NAMES):
    """{filename: Label}. Raises LabelError listing every problem with its line number."""
    with open(path, encoding="utf-8-sig", newline="") as f:
        rows = list(csv.reader(f))

    problems = []
    header_index = next(
        (i for i, row in enumerate(rows) if row and row[0].strip() and not row[0].lstrip().startswith("#")),
        None,
    )
    if header_index is None:
        raise LabelError(["the file is empty (expected a header: filename,objects,obstacle)"])

    header = [h.strip().lower() for h in rows[header_index]]
    missing = [c for c in ("filename", "objects", "obstacle") if c not in header]
    if missing:
        raise LabelError([f"line {header_index + 1}: header must be filename,objects,obstacle (missing {', '.join(missing)})"])
    col = {name: header.index(name) for name in ("filename", "objects", "obstacle")}

    labels = {}
    for number, row in enumerate(rows[header_index + 1 :], start=header_index + 2):
        if not row or not "".join(row).strip() or row[0].lstrip().startswith("#"):
            continue
        cell = lambda name: row[col[name]] if col[name] < len(row) else ""  # noqa: E731
        filename = cell("filename").strip()
        if not filename:
            problems.append(f"line {number}: filename is empty")
            continue
        if filename in labels:
            problems.append(f'line {number}: "{filename}" is listed twice')
            continue
        objects, object_problems = parse_objects(cell("objects"), allowed)
        problems += [f'line {number} ("{filename}"): {p}' for p in object_problems]
        obstacle, obstacle_problem = parse_obstacle(cell("obstacle"))
        if obstacle_problem:
            problems.append(f'line {number} ("{filename}"): {obstacle_problem}')
        labels[filename] = Label(objects, bool(obstacle))

    if problems:
        raise LabelError(problems)
    if not labels:
        raise LabelError(["no photo rows after the header"])
    return labels


def match_images(labels, images_dir):
    """(files to evaluate, labelled but missing, present but unlabelled)."""
    present = {f for f in os.listdir(images_dir) if f.lower().endswith(IMAGE_EXTENSIONS)}
    files = sorted(f for f in labels if f in present)
    missing = sorted(f for f in labels if f not in present)
    unlabelled = sorted(present - set(labels))
    return files, missing, unlabelled


# --------------------------------------------------------------------------- policy


@dataclass
class Policy:
    model_confidence: float
    medium_confidence: float
    high_confidence: float
    generic_min_confidence: float
    class_high: dict
    obstacle_classes: frozenset
    ignored_classes: frozenset
    profiles: dict  # name -> (label, model path relative to the models root)

    @classmethod
    def load(cls, path):
        with open(path, encoding="utf-8") as f:
            raw = json.load(f)
        profiles = {
            name: (spec.get("label", name), spec["modelPath"])
            for name, spec in raw.get("modelProfiles", {}).items()
            if not name.startswith("_")
        }
        return cls(
            model_confidence=raw.get("modelConfidence", 0.20),
            medium_confidence=raw.get("mediumConfidence", 0.40),
            high_confidence=raw.get("highConfidence", 0.60),
            generic_min_confidence=raw.get("genericMinConfidence", 0.45),
            class_high=dict(raw.get("classHighConfidence", {})),
            obstacle_classes=frozenset(raw.get("obstacleClasses", [])),
            ignored_classes=frozenset(raw.get("ignoredClasses", [])),
            profiles=profiles,
        )

    def app_class_threshold(self, name):
        """The app names a class only if it is allowed and reaches its high threshold."""
        if name not in self.obstacle_classes or name in self.ignored_classes:
            return None
        return self.class_high.get(name, self.high_confidence)

    def sweep(self, extra=DEFAULT_SWEEP):
        """Global thresholds: the extra values plus the policy's own, sorted, without duplicates."""
        values = set(extra) | {
            self.model_confidence,
            self.medium_confidence,
            self.generic_min_confidence,
            self.high_confidence,
        }
        return sorted(round(v, 4) for v in values)


def model_profiles(policy, models_root):
    """[(name, label, absolute path)]: policy profiles, then unused variant files (e.g. s_int8)."""
    result, used = [], set()
    for name, (label, rel) in policy.profiles.items():
        path = os.path.normpath(os.path.join(models_root, rel))
        used.add(path)
        result.append((name, label, path))
    variants = os.path.join(models_root, "assets", "models", "variants")
    if os.path.isdir(variants):
        for f in sorted(os.listdir(variants)):
            path = os.path.normpath(os.path.join(variants, f))
            if f.endswith(".tflite") and path not in used:
                stem = f[: -len(".tflite")]
                short = stem.replace("yolo26", "")
                result.append((short, f"{stem} (no app profile)", path))
    return result


# --------------------------------------------------------------------------- metrics


def best_per_class(detections):
    """[(class, confidence, ...)] -> {class: highest confidence}."""
    best = {}
    for det in detections:
        best[det[0]] = max(best.get(det[0], 0.0), det[1])
    return best


def found_classes(best, threshold, policy=None):
    """Classes found at a global threshold, or with the app rule when threshold == 'app'."""
    if threshold == APP_THRESHOLD:
        found = set()
        for name, conf in best.items():
            limit = policy.app_class_threshold(name)
            if limit is not None and conf >= limit:
                found.add(name)
        return found
    return {name for name, conf in best.items() if conf >= threshold}


def predict_obstacle(best, threshold, policy):
    """Detection-only obstacle guess, mirroring DetectionPolicy without distance or position:
    an allowed obstacle class at the threshold (app rule: >= mediumConfidence), or any other
    non-ignored class at >= genericMinConfidence (the app's generic "engel")."""
    named = policy.medium_confidence if threshold == APP_THRESHOLD else threshold
    generic = max(policy.generic_min_confidence, policy.medium_confidence if threshold == APP_THRESHOLD else threshold)
    for name, conf in best.items():
        if name in policy.ignored_classes:
            continue
        if name in policy.obstacle_classes and conf >= named:
            return True
        if name not in policy.obstacle_classes and conf >= generic:
            return True
    return False


@dataclass
class Counts:
    tp: int = 0
    fp: int = 0
    fn: int = 0

    @property
    def support(self):
        return self.tp + self.fn

    @property
    def precision(self):
        return ratio(self.tp, self.tp + self.fp)

    @property
    def recall(self):
        return ratio(self.tp, self.tp + self.fn)

    @property
    def f1(self):
        p, r = self.precision, self.recall
        if p is None or r is None:
            return None
        return 0.0 if p + r == 0 else 2 * p * r / (p + r)


def ratio(a, b):
    return a / b if b else None


@dataclass
class Evaluation:
    per_class: dict = field(default_factory=dict)  # class -> Counts
    photos: list = field(default_factory=list)  # one dict per photo
    obstacle_correct: int = 0
    obstacle_total: int = 0
    obstacle_confusion: dict = field(default_factory=lambda: {"tp": 0, "fp": 0, "fn": 0, "tn": 0})

    @property
    def micro(self):
        total = Counts()
        for c in self.per_class.values():
            total.tp += c.tp
            total.fp += c.fp
            total.fn += c.fn
        return total

    @property
    def macro_f1(self):
        """Mean F1 over classes that are in the labels (support > 0)."""
        scores = [c.f1 or 0.0 for c in self.per_class.values() if c.support > 0]
        return sum(scores) / len(scores) if scores else None

    @property
    def obstacle_accuracy(self):
        return ratio(self.obstacle_correct, self.obstacle_total)


def evaluate(labels, detections, threshold, policy):
    """labels {file: Label}, detections {file: [(class, conf, ...)]} -> Evaluation."""
    result = Evaluation()
    for filename in sorted(labels):
        truth = set(labels[filename].objects)
        best = best_per_class(detections.get(filename, []))
        found = found_classes(best, threshold, policy)
        tp, fp, fn = found & truth, found - truth, truth - found
        for name in tp:
            result.per_class.setdefault(name, Counts()).tp += 1
        for name in fp:
            result.per_class.setdefault(name, Counts()).fp += 1
        for name in fn:
            result.per_class.setdefault(name, Counts()).fn += 1

        actual = labels[filename].obstacle
        predicted = predict_obstacle(best, threshold, policy)
        result.obstacle_total += 1
        result.obstacle_correct += int(actual == predicted)
        key = ("tp" if predicted else "fn") if actual else ("fp" if predicted else "tn")
        result.obstacle_confusion[key] += 1

        result.photos.append(
            {
                "filename": filename,
                "truth": sorted(truth),
                "found": sorted(found),
                "tp": sorted(tp),
                "fp": sorted(fp),
                "fn": sorted(fn),
                "obstacle_truth": actual,
                "obstacle_pred": predicted,
            }
        )
    return result


# --------------------------------------------------------------------------- running models


def check_model_names(names, path):
    """The model's embedded label list must equal the 80 COCO names or the 89 EyeCon names."""
    embedded = [names[i] for i in sorted(names)] if isinstance(names, dict) else list(names)
    if embedded != COCO_NAMES and embedded != EYECON_NAMES:
        raise SystemExit(
            f"{path}: embedded labels differ from coco_classes.py ({len(embedded)} names). "
            "Update coco_classes.py and docs/photo_labeling_guide.md first."
        )


def run_profile(path, images_dir, files, min_conf):
    """{file: [(class, conf, x1, y1, x2, y2)]}. Imports ultralytics only here."""
    from ultralytics import YOLO

    model = YOLO(path, task="detect")
    check_model_names(model.names, path)
    out = {}
    for f in files:
        result = model(os.path.join(images_dir, f), conf=min_conf, verbose=False)[0]
        out[f] = [
            (model.names[int(b.cls)], float(b.conf), *[round(float(v), 1) for v in b.xyxy[0]])
            for b in result.boxes
        ]
    return out


# --------------------------------------------------------------------------- output


def fmt(value, digits=3):
    return "" if value is None else f"{value:.{digits}f}"


def threshold_name(t):
    return t if t == APP_THRESHOLD else f"{t:.2f}"


def write_outputs(out_dir, results, all_detections, labels, missing, unlabelled, profiles, thresholds, policy):
    os.makedirs(out_dir, exist_ok=True)

    with open(os.path.join(out_dir, "detections.csv"), "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(["profile", "filename", "class", "confidence", "x1", "y1", "x2", "y2"])
        for profile, per_file in all_detections.items():
            for filename in sorted(per_file):
                for det in sorted(per_file[filename], key=lambda d: -d[1]):
                    w.writerow([profile, filename, det[0], fmt(det[1]), *det[2:]])

    with open(os.path.join(out_dir, "photos.csv"), "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(["profile", "threshold", "filename", "truth", "found", "tp", "fp", "fn", "obstacle_truth", "obstacle_pred"])
        for (profile, t), ev in results.items():
            for p in ev.photos:
                w.writerow(
                    [profile, threshold_name(t), p["filename"]]
                    + [";".join(p[k]) for k in ("truth", "found", "tp", "fp", "fn")]
                    + ["yes" if p["obstacle_truth"] else "no", "yes" if p["obstacle_pred"] else "no"]
                )

    with open(os.path.join(out_dir, "metrics.csv"), "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(["profile", "threshold", "class", "support", "tp", "fp", "fn", "precision", "recall", "f1"])
        for (profile, t), ev in results.items():
            rows = sorted(ev.per_class.items()) + [("_micro", ev.micro)]
            for name, c in rows:
                w.writerow([profile, threshold_name(t), name, c.support, c.tp, c.fp, c.fn, fmt(c.precision), fmt(c.recall), fmt(c.f1)])

    with open(os.path.join(out_dir, "summary.md"), "w", encoding="utf-8") as f:
        f.write(summary_markdown(results, labels, missing, unlabelled, profiles, thresholds, policy))


def summary_markdown(results, labels, missing, unlabelled, profiles, thresholds, policy):
    evaluated = len(next(iter(results.values())).photos) if results else 0
    lines = [
        "# Model evaluation summary",
        "",
        f"Photos evaluated: {evaluated} (labelled: {len(labels)}, missing image: {len(missing)}, "
        f"unlabelled image skipped: {len(unlabelled)}).",
        f"Thresholds: {', '.join(threshold_name(t) for t in thresholds)}. "
        f'"app" = the app\'s named-class rule (obstacleClasses at highConfidence {policy.high_confidence:.2f} '
        "or the per-class value in classHighConfidence; other classes are never named).",
        "",
        "Level: (photo, class) presence. Obstacle = detection-only guess (no distance/position; "
        "on the glasses the ToF sensor decides distance). PC run: says nothing about phone latency.",
        "",
    ]
    for name, label, _ in profiles:
        lines += [
            f"## {name}: {label}",
            "",
            "| threshold | precision | recall | F1 (micro) | F1 (macro) | TP | FP | FN | obstacle accuracy |",
            "|---|---|---|---|---|---|---|---|---|",
        ]
        best = None
        for t in thresholds:
            ev = results.get((name, t))
            if ev is None:
                continue
            m = ev.micro
            lines.append(
                f"| {threshold_name(t)} | {fmt(m.precision, 2)} | {fmt(m.recall, 2)} | {fmt(m.f1, 2)} | "
                f"{fmt(ev.macro_f1, 2)} | {m.tp} | {m.fp} | {m.fn} | {fmt(ev.obstacle_accuracy, 2)} |"
            )
            if m.f1 is not None and (best is None or m.f1 > best[1]):
                best = (t, m.f1)
        if best:
            lines += ["", f"Best micro F1: {best[1]:.2f} at threshold {threshold_name(best[0])}."]
        lines.append("")
    if missing:
        lines += ["## Labelled but missing images", ""] + [f"- {f}" for f in missing] + [""]
    if unlabelled:
        lines += ["## Images without a label (skipped)", ""] + [f"- {f}" for f in unlabelled] + [""]
    if evaluated < 30:
        lines += [f"Note: only {evaluated} photo(s); the numbers are not meaningful yet.", ""]
    return "\n".join(lines)


# --------------------------------------------------------------------------- CLI


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--images", help="folder with the photos (default: the labels.csv folder)")
    parser.add_argument("--labels", required=True, help="labels.csv (filename,objects,obstacle)")
    parser.add_argument("--out", default=DEFAULT_OUT, help="output folder (default: tools/model_eval/out)")
    parser.add_argument("--policy", default=DEFAULT_POLICY)
    parser.add_argument("--models-root", default=DEFAULT_MODELS_ROOT, help="folder the policy's modelPath values are relative to")
    parser.add_argument("--profiles", help="comma-separated subset, e.g. fast,balanced")
    parser.add_argument("--thresholds", default=",".join(str(t) for t in DEFAULT_SWEEP), help="extra global thresholds")
    parser.add_argument("--check-only", action="store_true", help="validate labels.csv (and image names) and stop")
    args = parser.parse_args(argv)

    try:
        labels = read_labels(args.labels)
    except LabelError as error:
        print(error, file=sys.stderr)
        return 2
    print(f"labels.csv OK: {len(labels)} photo(s), {len({o for l in labels.values() for o in l.objects})} distinct class(es).")

    images_dir = args.images or os.path.dirname(os.path.abspath(args.labels))
    files, missing, unlabelled = match_images(labels, images_dir)
    for f in missing:
        print(f"warning: labelled but no image file: {f}", file=sys.stderr)
    for f in unlabelled:
        print(f"warning: image without a label (skipped): {f}", file=sys.stderr)
    if args.check_only:
        return 1 if missing else 0
    if not files:
        print("error: none of the labelled images was found", file=sys.stderr)
        return 2

    policy = Policy.load(args.policy)
    profiles = model_profiles(policy, args.models_root)
    if args.profiles:
        wanted = {p.strip() for p in args.profiles.split(",")}
        profiles = [p for p in profiles if p[0] in wanted]
    extra = [float(t) for t in args.thresholds.split(",") if t.strip()]
    thresholds = policy.sweep(extra) + [APP_THRESHOLD]
    min_conf = min(t for t in thresholds if t != APP_THRESHOLD)

    evaluated = {f: labels[f] for f in files}
    results, all_detections = {}, {}
    for name, label, path in profiles:
        if not os.path.exists(path):
            print(f"warning: {name}: model file not found, skipped ({path})", file=sys.stderr)
            continue
        print(f"running {name} ({label}) on {len(files)} photo(s)...")
        detections = run_profile(path, images_dir, files, min_conf)
        all_detections[name] = detections
        for t in thresholds:
            results[(name, t)] = evaluate(evaluated, detections, t, policy)
    profiles = [p for p in profiles if p[0] in all_detections]

    write_outputs(args.out, results, all_detections, labels, missing, unlabelled, profiles, thresholds, policy)
    print(f"wrote {os.path.join(args.out, 'summary.md')} (+ detections.csv, photos.csv, metrics.csv)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
