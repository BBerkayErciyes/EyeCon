"""Fotoğraf kümesinde yanlış pozitifleri (FP) sınıf bazında ölçer: ESKİ davranış
(politikasız) ile YENİ davranış (mobile_app/assets/config/detection_policy.json).

Kullanım (ai_vision_models klasöründen):

    python scripts/evaluate_photos.py --images photos --labels photos/labels.csv
    python scripts/evaluate_photos.py --images photos --labels photos/labels.csv \
        --model both --rotations 0,90

labels.csv: `image,classes` — `classes`, fotoğrafta GERÇEKTEN bulunan COCO
sınıfları (noktalı virgülle); boş bırakılırsa "hiçbiri yok" demektir.

    kitchen_1.jpg,refrigerator;sink
    hallway_1.jpg,person
    empty_room_1.jpg,

Zamansal doğrulama (N/M) için video kareleri gibi ardışık fotoğrafları
`sahne__01.jpg`, `sahne__02.jpg` ... adıyla verin; aynı `sahne__` önekli
dosyalar bir kare dizisi sayılır ve politika pencereyle uygulanır. Öneksiz
dosyalar tek karedir (tek karede yalnızca `instantConfidence` üstü geçer).

ESKİ = model güveni >= 0.25, tüm sınıflar (uygulamanın önceki davranışı).
YENİ = DetectionPolicy'nin SINIF ADI söylenen katmanı: izin/yasak listesi + yüksek
       güven eşiği (highConfidence / classHighConfidence) + N/M doğrulama. Orta
       güven ("muhtemelen X") ve genel "engel" katmanları burada sayılmaz.
"""
import argparse
import csv
import json
import os
from collections import defaultdict, deque

import cv2
from ultralytics import YOLO

OLD_MIN_CONFIDENCE = 0.25


class Policy:
    def __init__(self, path):
        with open(path, encoding="utf-8") as f:
            raw = json.load(f)
        self.model_conf = raw.get("modelConfidence", 0.20)
        self.default_min = raw.get("highConfidence", 0.50)
        self.per_class = raw.get("classHighConfidence", {})
        self.allow = set(raw.get("obstacleClasses", []))
        self.deny = set(raw.get("ignoredClasses", []))
        self.window = raw.get("smoothingWindow", 3)
        self.required = raw.get("smoothingRequired", 2)
        self.instant = raw.get("instantConfidence", 0.60)

    def passes_static(self, name, conf):
        if name not in self.allow or name in self.deny:
            return False
        return conf >= self.per_class.get(name, self.default_min)


def detect(model, frame, conf):
    result = model(frame, verbose=False, conf=conf)[0]
    return [(model.names[int(b.cls)], float(b.conf)) for b in result.boxes]


def apply_policy(policy, frames_detections):
    """Bir kare dizisinin SON karesi için duyurulacak sınıflar."""
    history = deque(maxlen=policy.window)
    announced = set()
    for detections in frames_detections:
        passed = [(n, c) for n, c in detections if policy.passes_static(n, c)]
        history.append({n for n, _ in passed})
        announced = {
            n
            for n, c in passed
            if c >= policy.instant
            or sum(1 for h in history if n in h) >= policy.required
        }
    return announced


def load_labels(path):
    labels = {}
    if not path:
        return labels
    with open(path, encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f):
            names = {c.strip() for c in (row.get("classes") or "").split(";") if c.strip()}
            labels[row["image"].strip()] = names
    return labels


def rotate(frame, degrees):
    codes = {90: cv2.ROTATE_90_CLOCKWISE, 180: cv2.ROTATE_180, 270: cv2.ROTATE_90_COUNTERCLOCKWISE}
    return frame if degrees == 0 else cv2.rotate(frame, codes[degrees])


def scene_of(filename):
    stem = os.path.splitext(filename)[0]
    return stem.split("__")[0] if "__" in stem else stem


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--images", required=True)
    parser.add_argument("--labels")
    parser.add_argument("--policy", default=os.path.join("..", "mobile_app", "assets", "config", "detection_policy.json"))
    parser.add_argument("--model", choices=["int8", "float", "both"], default="int8")
    parser.add_argument("--rotations", default="0", help="ör. 0,90 (yön etkisini ölçmek için)")
    args = parser.parse_args()

    policy = Policy(args.policy)
    labels = load_labels(args.labels)
    models = {}
    if args.model in ("int8", "both"):
        models["int8"] = YOLO(os.path.join("weights", "yolo26n_int8.tflite"))
    if args.model in ("float", "both"):
        models["float"] = YOLO("yolo26n.pt")

    files = sorted(f for f in os.listdir(args.images) if f.lower().endswith((".jpg", ".jpeg", ".png")))
    scenes = defaultdict(list)
    for f in files:
        scenes[scene_of(f)].append(f)

    for model_name, model in models.items():
        for degrees in [int(d) for d in args.rotations.split(",")]:
            stats = defaultdict(lambda: {"fp_old": 0, "fp_new": 0, "tp_old": 0, "tp_new": 0})
            for scene, group in scenes.items():
                per_frame = []
                for f in group:
                    frame = rotate(cv2.imread(os.path.join(args.images, f)), degrees)
                    per_frame.append(detect(model, frame, policy.model_conf))
                truth = labels.get(group[-1], set())
                old = {n for n, c in per_frame[-1] if c >= OLD_MIN_CONFIDENCE}
                new = apply_policy(policy, per_frame)
                for name in old | new:
                    for tag, found in (("old", old), ("new", new)):
                        if name in found:
                            stats[name]["tp_" + tag if name in truth else "fp_" + tag] += 1

            print(f"\n== model={model_name} döndürme={degrees}° fotoğraf={len(files)} sahne={len(scenes)} ==")
            print(f"{'sınıf':<16}{'FP eski':>9}{'FP yeni':>9}{'TP eski':>9}{'TP yeni':>9}")
            total = {"fp_old": 0, "fp_new": 0, "tp_old": 0, "tp_new": 0}
            for name in sorted(stats, key=lambda n: -stats[n]["fp_old"]):
                s = stats[name]
                print(f"{name:<16}{s['fp_old']:>9}{s['fp_new']:>9}{s['tp_old']:>9}{s['tp_new']:>9}")
                for k in total:
                    total[k] += s[k]
            print(f"{'TOPLAM':<16}{total['fp_old']:>9}{total['fp_new']:>9}{total['tp_old']:>9}{total['tp_new']:>9}")


if __name__ == "__main__":
    main()
