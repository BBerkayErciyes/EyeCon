"""Runs the EyeCon 89-class model on a folder of frames and reports classes 80-83 only (PC only).

    python tools/eval_frames.py <model.tflite> <frames_dir> [--out out] [--conf 0.20]

Needs `ultralytics` (already in the project venv). The model file stays local (gitignored).
Writes <out>/<frame>.jpg (boxes drawn) and <out>/detections.csv (frame, class, confidence, box).
Only classes 80-83 are predicted, drawn and reported; every other class is ignored.
Summary per class: frames with a detection, and the median / max of the per-frame best confidence.
A detection is a model output, not a guarantee: no detection does NOT mean the scene is safe.
"""
import argparse
import csv
import statistics
import sys
from pathlib import Path

CLASSES = {80: "stairs_up", 81: "stairs_down", 82: "curb", 83: "pole"}
CSV_FIELDS = ["frame", "class_id", "class", "confidence", "x1", "y1", "x2", "y2"]
IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png"}


def detection_rows(frame, cls_ids, confs, boxes):
    """CSV rows for one frame; anything outside CLASSES is dropped here."""
    rows = []
    for c, p, b in zip(cls_ids, confs, boxes):
        c = int(c)
        if c in CLASSES:
            rows.append({"frame": frame, "class_id": c, "class": CLASSES[c],
                         "confidence": round(float(p), 4), **dict(zip(("x1", "y1", "x2", "y2"), (round(float(v), 1) for v in b)))})
    return rows


def summarize(rows, frame_count):
    """Per class: frames with a detection, median and max of the per-frame best confidence."""
    out = {}
    for cid, name in CLASSES.items():
        best = {}
        for r in rows:
            if r["class_id"] == cid:
                best[r["frame"]] = max(best.get(r["frame"], 0.0), float(r["confidence"]))
        vals = list(best.values())
        out[name] = {"frames": len(vals), "of": frame_count,
                     "median": statistics.median(vals) if vals else None,
                     "max": max(vals) if vals else None}
    return out


def format_summary(summary):
    lines = ["%-12s %-14s %-8s %-8s" % ("class", "frames", "median", "max")]
    for name, s in summary.items():
        med = "-" if s["median"] is None else "%.2f" % s["median"]
        mx = "-" if s["max"] is None else "%.2f" % s["max"]
        lines.append("%-12s %-14s %-8s %-8s" % (name, "%d / %d" % (s["frames"], s["of"]), med, mx))
    return "\n".join(lines)


def list_frames(folder):
    return sorted(p for p in Path(folder).iterdir() if p.suffix.lower() in IMAGE_SUFFIXES)


def run(a):
    frames = list_frames(a.frames)
    if not frames:
        print("Klasörde kare yok: %s" % a.frames)
        return 2
    if not Path(a.model).is_file():
        print("Model bulunamadı: %s" % a.model)
        return 2
    import cv2
    from ultralytics import YOLO
    model = YOLO(a.model, task="detect")
    names = getattr(model, "names", None) or {}
    if names and any(names.get(k) != v for k, v in CLASSES.items()):
        print("UYARI: modeldeki sınıf adları beklenenle uyuşmuyor (80-83: %s). "
              "Rapor yine de dizin 80-83'e göre." % [names.get(k) for k in CLASSES])
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    rows = []
    for i, path in enumerate(frames, 1):
        r = model.predict(str(path), conf=a.conf, classes=list(CLASSES), verbose=False)[0]
        b = r.boxes
        rows += detection_rows(path.name, b.cls.tolist(), b.conf.tolist(), b.xyxy.tolist())
        cv2.imwrite(str(out / path.name), r.plot())
        print("\r%d / %d" % (i, len(frames)), end="", flush=True)
    print()
    with open(out / "detections.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=CSV_FIELDS, lineterminator="\n")
        w.writeheader()
        w.writerows(rows)
    print(format_summary(summarize(rows, len(frames))))
    print("\nÇıktı: %s (detections.csv + işaretli kareler)" % out)
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("model", help="path to the .tflite (local file)")
    p.add_argument("frames", help="folder of .jpg/.png frames")
    p.add_argument("--out", default="out")
    p.add_argument("--conf", type=float, default=0.20)
    return run(p.parse_args(argv))


if __name__ == "__main__":
    for s in (sys.stdout, sys.stderr):
        s.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main())
