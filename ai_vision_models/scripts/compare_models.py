"""Aynı fotoğraf kümesini tüm model varyantlarından geçirip karşılaştırır.

    python scripts/compare_models.py --images photos --labels photos/labels.csv
    python scripts/compare_models.py --images photos --labels photos/labels.csv \
        --write-doc ../docs/vision_evaluation.md --json results.json

labels.csv (şablon: photos/labels.template.csv): `image,classes_present`
    classes_present = fotoğrafta GERÇEKTEN bulunan COCO sınıfları, noktalı
    virgülle ayrılmış; boş = ilgili hiçbir şey yok.

Değerlendirme DÜZEYİ: (fotoğraf, sınıf) varlığı. Bir sınıf, o fotoğrafta güveni
eşiği geçen en az bir tespit varsa "bulundu" sayılır; kutu eşlemesi ve nesne
sayısı yoktur (el ile yalnızca sınıf listesi yazmak yeterli olsun diye).
    TP = bulundu ve gerçekten var     FP = bulundu ama yok
    FN = var ama bulunamadı
FP güveni = o sınıfın o fotoğraftaki en yüksek tespit güveni.

Varyantlar (bulunanlar karşılaştırılır; eksikler atlanır):
    n_int8   weights/yolo26n_int8.tflite        (uygulamadaki mevcut model; coco8, 8 görüntü kalibrasyonu)
    n_int8c  weights/variants/yolo26n_int8.tflite  (aynı ad, 300+ görüntü kalibrasyonu; uygulamada
                                                    `variants/yolo26n_int8`)
    n_fp16   weights/variants/yolo26n_float16.tflite      (deneysel; bkz. COLAB.md)
    n_w8a32  weights/variants/yolo26n_w8a32.tflite     (yalnızca ağırlık INT8)
    n_fp32   weights/variants/yolo26n_float32.tflite
    n_pt     yolo26n.pt                          (PyTorch float, referans)
    s_int8 / s_fp16 / s_fp32 / s_w8a32 / s_pt    (yolo26s, aynı adlandırma)
"""
import argparse
import csv
import json
import os
import statistics
import time
from collections import defaultdict

import cv2
from ultralytics import YOLO

VARIANTS = {
    "n_int8": "weights/yolo26n_int8.tflite",
    "n_int8c": "weights/variants/yolo26n_int8.tflite",
    "n_fp16": "weights/variants/yolo26n_float16.tflite",
    "n_w8a32": "weights/variants/yolo26n_w8a32.tflite",
    "n_fp32": "weights/variants/yolo26n_float32.tflite",
    "n_pt": "yolo26n.pt",
    "s_int8": "weights/variants/yolo26s_int8.tflite",
    "s_fp16": "weights/variants/yolo26s_float16.tflite",
    "s_w8a32": "weights/variants/yolo26s_w8a32.tflite",
    "s_fp32": "weights/variants/yolo26s_float32.tflite",
    "s_pt": "yolo26s.pt",
}
MARK_START = "<!-- RESULTS:START -->"
MARK_END = "<!-- RESULTS:END -->"


def load_labels(path):
    labels = {}
    with open(path, encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f):
            image = (row.get("image") or "").strip()
            if not image or image.startswith("#"):
                continue
            classes = (row.get("classes_present") or "").split(";")
            labels[image] = {c.strip() for c in classes if c.strip()}
    return labels


def run_variant(path, images_dir, files, base_conf):
    """{dosya: {sınıf: en yüksek güven}} ve ortalama çıkarım süresi (ms)."""
    model = YOLO(path)
    detections = {}
    times = []
    warm = cv2.imread(os.path.join(images_dir, files[0]))
    model(warm, verbose=False, conf=base_conf)
    for f in files:
        frame = cv2.imread(os.path.join(images_dir, f))
        t = time.perf_counter()
        result = model(frame, verbose=False, conf=base_conf)[0]
        times.append((time.perf_counter() - t) * 1000)
        best = {}
        for b in result.boxes:
            name = model.names[int(b.cls)]
            best[name] = max(best.get(name, 0.0), float(b.conf))
        detections[f] = best
    return detections, statistics.median(times)


def outcomes(detections, labels, threshold):
    """Eşikte (fotoğraf, sınıf) sonuçları: TP/FP/FN sınıf bazında + FP güvenleri."""
    per_class = defaultdict(lambda: {"tp": 0, "fp": 0, "fn": 0})
    fp_conf = []
    for image, truth in labels.items():
        found = {c: s for c, s in detections.get(image, {}).items() if s >= threshold}
        for c, s in found.items():
            if c in truth:
                per_class[c]["tp"] += 1
            else:
                per_class[c]["fp"] += 1
                fp_conf.append(s)
        for c in truth - set(found):
            per_class[c]["fn"] += 1
    return per_class, fp_conf


def ratio(a, b):
    return a / b if b else float("nan")


def fmt(x, digits=2):
    return "-" if x != x else f"{x:.{digits}f}"


def quantile(values, q):
    if not values:
        return float("nan")
    values = sorted(values)
    return values[min(len(values) - 1, int(q * len(values)))]


def recommend(detections, labels, thresholds, target_precision, min_support):
    """Sınıf başına: precision >= hedef olan en düşük eşik (veri yetersizse None)."""
    table = {}
    classes = {c for truth in labels.values() for c in truth}
    for image in detections:
        classes |= set(detections[image])
    for c in sorted(classes):
        positives = sum(1 for truth in labels.values() if c in truth)
        chosen = None
        for t in thresholds:
            stats, _ = outcomes(detections, labels, t)
            s = stats.get(c, {"tp": 0, "fp": 0, "fn": 0})
            if s["tp"] + s["fp"] == 0:
                continue
            if ratio(s["tp"], s["tp"] + s["fp"]) >= target_precision:
                chosen = (t, ratio(s["tp"], s["tp"] + s["fn"]))
                break
        table[c] = {"positives": positives, "choice": chosen, "enough": positives >= min_support}
    return table


def model_name(variant_key):
    """compare_models anahtarı -> uygulamadaki model anahtarı (`confidenceScale.variants` anahtarı).

    Anahtar, `assets/models/` altındaki yoldur (uzantısız): varsayılan model `yolo26n_int8`,
    `variants/` altındaki dosyalar `variants/yolo26n_int8` vb. (aynı dosya adı, farklı kalibrasyon
    karışmasın diye)."""
    if variant_key == "n_int8":
        return "yolo26n_int8"

    size, _, kind = variant_key.partition("_")
    suffix = {
        "fp32": "float32", "fp16": "float16", "int8": "int8", "int8c": "int8", "w8a32": "w8a32",
    }.get(kind)

    return f"variants/yolo26{size}_{suffix}" if suffix else None


def suggest_scales(results, min_conf=0.30, min_pairs=10):
    """Varyant başına önerilen `confidenceScale` (detection_policy.json).

    Aynı fotoğrafta hem varyantın hem referansın (aynı boyutun float32 .tflite'ı, yoksa .pt)
    >= min_conf güvenle bulduğu her (fotoğraf, sınıf) için oran = varyant / referans alınır;
    ölçek = 1 / medyan(oran). Referansın kendisi ve .pt satırları atlanır.
    Döner: {model_adı: {"scale", "ratio", "pairs", "reference", "enough"}}
    """
    suggestions = {}

    for key, r in results.items():
        name = model_name(key)
        size = key.split("_")[0]
        reference_key = next((k for k in (f"{size}_fp32", f"{size}_pt") if k in results and k != key), None)

        if name is None or reference_key is None or key.endswith("_fp32"):
            continue

        reference = results[reference_key]["detections"]
        ratios = []

        for image, found in r["detections"].items():
            for cls, conf in found.items():
                ref_conf = reference.get(image, {}).get(cls)

                if ref_conf is not None and conf >= min_conf and ref_conf >= min_conf:
                    ratios.append(conf / ref_conf)

        if not ratios:
            continue

        ratio = statistics.median(ratios)
        suggestions[name] = {
            "scale": round(1 / ratio, 2),
            "ratio": round(ratio, 3),
            "pairs": len(ratios),
            "reference": reference_key,
            "enough": len(ratios) >= min_pairs,
        }

    return suggestions


def report(results, labels, thresholds, ref_threshold, target_precision, min_support):
    n_images = len(labels)
    out = [f"_Fotoğraf: {n_images}; düzey: (fotoğraf, sınıf) varlığı; ölçüm tarihi: {time.strftime('%Y-%m-%d')}_\n"]

    out.append("### Varyantlar\n")
    out.append("| Varyant | Dosya | Boyut (MB) | Medyan çıkarım, PC CPU (ms) |")
    out.append("|---|---|---|---|")
    for name, r in results.items():
        out.append(f"| {name} | `{r['path']}` | {r['size_mb']:.2f} | {r['median_ms']:.0f} |")

    out.append("\n### Eşik taraması (tüm sınıflar birlikte)\n")
    out.append("| Varyant | Eşik | Precision | Recall | FP / fotoğraf | TP | FP | FN |")
    out.append("|---|---|---|---|---|---|---|---|")
    for name, r in results.items():
        for t in thresholds:
            stats, _ = outcomes(r["detections"], labels, t)
            tp = sum(s["tp"] for s in stats.values())
            fp = sum(s["fp"] for s in stats.values())
            fn = sum(s["fn"] for s in stats.values())
            out.append(
                f"| {name} | {t:.2f} | {fmt(ratio(tp, tp + fp))} | {fmt(ratio(tp, tp + fn))} | "
                f"{fmt(fp / n_images)} | {tp} | {fp} | {fn} |"
            )

    out.append(f"\n### Sınıf bazında (eşik {ref_threshold:.2f})\n")
    out.append("| Varyant | Sınıf | Precision | Recall | FP | TP | FN |")
    out.append("|---|---|---|---|---|---|---|")
    for name, r in results.items():
        stats, _ = outcomes(r["detections"], labels, ref_threshold)
        for c in sorted(stats, key=lambda c: -stats[c]["fp"]):
            s = stats[c]
            out.append(
                f"| {name} | {c} | {fmt(ratio(s['tp'], s['tp'] + s['fp']))} | "
                f"{fmt(ratio(s['tp'], s['tp'] + s['fn']))} | {s['fp']} | {s['tp']} | {s['fn']} |"
            )

    out.append(f"\n### Yanlış pozitiflerin güven dağılımı (eşik {thresholds[0]:.2f} ve üstü)\n")
    out.append("| Varyant | FP sayısı | min | p25 | medyan | p75 | max | 0.2-0.3 | 0.3-0.4 | 0.4-0.5 | 0.5-0.6 | >=0.6 |")
    out.append("|---|---|---|---|---|---|---|---|---|---|---|---|")
    for name, r in results.items():
        _, fps = outcomes(r["detections"], labels, thresholds[0])
        bins = [sum(1 for v in fps if lo <= v < hi) for lo, hi in
                [(0.2, 0.3), (0.3, 0.4), (0.4, 0.5), (0.5, 0.6), (0.6, 9)]]
        out.append(
            f"| {name} | {len(fps)} | {fmt(min(fps, default=float('nan')))} | {fmt(quantile(fps, .25))} | "
            f"{fmt(quantile(fps, .5))} | {fmt(quantile(fps, .75))} | {fmt(max(fps, default=float('nan')))} | "
            + " | ".join(str(b) for b in bins) + " |"
        )

    out.append(f"\n### Önerilen sınıf eşikleri (precision >= {target_precision:.2f}, en az {min_support} pozitif fotoğraf)\n")
    for name, r in results.items():
        rec = recommend(r["detections"], labels, thresholds, target_precision, min_support)
        usable = {c: v for c, v in rec.items() if v["enough"] and v["choice"]}
        out.append(f"**{name}** — `classHighConfidence` önerisi (sınıf adının söylendiği eşik):\n")
        out.append("```json")
        out.append(json.dumps({c: v["choice"][0] for c, v in usable.items()}, ensure_ascii=False, indent=2))
        out.append("```")
        skipped = [f"{c} ({v['positives']} poz.)" for c, v in rec.items() if not v["enough"] and v["positives"]]
        unreachable = [c for c, v in rec.items() if v["enough"] and not v["choice"]]
        if skipped:
            out.append(f"Veri yetersiz (varsayılan eşik kalsın): {', '.join(skipped)}.")
        if unreachable:
            out.append(f"Hedef precision'a hiçbir eşikte ulaşılamadı: {', '.join(unreachable)}.")
        out.append("")

    suggestions = suggest_scales(results)

    if suggestions:
        out.append("\n### Önerilen güven ölçeği (`confidenceScale.variants`)\n")
        out.append(
            "Ölçek = 1 / medyan(varyant skoru / referans skoru), (fotoğraf, sınıf) çiftleri üzerinden "
            "(ikisi de >= 0.30). Uygulamaya elle kopyalayın; `enabled` kapalı kalır, geliştirici panelindeki "
            "anahtarla denenir.\n"
        )
        out.append("| Model | Ölçek | Medyan oran | Çift sayısı | Referans | Yeterli? |")
        out.append("|---|---|---|---|---|---|")
        for name, v in sorted(suggestions.items()):
            out.append(
                f"| {name} | {v['scale']:.2f} | {v['ratio']:.3f} | {v['pairs']} | {v['reference']} | "
                f"{'evet' if v['enough'] else 'HAYIR (az veri, kullanmayın)'} |"
            )
        out.append("")
        out.append("```json")
        out.append(json.dumps({n: v["scale"] for n, v in sorted(suggestions.items()) if v["enough"]}, indent=2))
        out.append("```")
        out.append("")
    return "\n".join(out)


def write_doc(path, text):
    with open(path, encoding="utf-8") as f:
        doc = f.read()
    block = f"{MARK_START}\n{text}\n{MARK_END}"
    if MARK_START in doc and MARK_END in doc:
        head, rest = doc.split(MARK_START, 1)
        _, tail = rest.split(MARK_END, 1)
        doc = head + block + tail
    else:
        doc += "\n" + block + "\n"
    with open(path, "w", encoding="utf-8") as f:
        f.write(doc)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--images", required=True)
    parser.add_argument("--labels", required=True)
    parser.add_argument("--variants", help="virgülle: n_int8,s_fp16 (varsayılan: bulunanların hepsi)")
    parser.add_argument("--thresholds", default="0.20,0.25,0.30,0.35,0.40,0.45,0.50,0.55,0.60,0.70")
    parser.add_argument("--ref-threshold", type=float, default=0.35)
    parser.add_argument("--target-precision", type=float, default=0.90)
    parser.add_argument("--min-support", type=int, default=5)
    parser.add_argument("--write-doc")
    parser.add_argument("--json")
    args = parser.parse_args()

    thresholds = [float(t) for t in args.thresholds.split(",")]
    labels = load_labels(args.labels)
    files = sorted(f for f in labels if os.path.exists(os.path.join(args.images, f)))
    missing = sorted(set(labels) - set(files))
    if missing:
        print(f"[UYARI] etiketi olup dosyası olmayanlar atlandı: {missing}")
    labels = {f: labels[f] for f in files}
    if not files:
        raise SystemExit("Etiketli fotoğraf bulunamadı.")

    wanted = args.variants.split(",") if args.variants else list(VARIANTS)
    results = {}
    for name in wanted:
        path = VARIANTS[name]
        if not os.path.exists(path):
            print(f"[ATLANDI] {name}: {path} yok (ai_vision_models/COLAB.md)")
            continue
        print(f"[RUN] {name} ...")
        detections, median_ms = run_variant(path, args.images, files, min(thresholds))
        results[name] = {
            "path": path.replace("\\", "/"),
            "size_mb": os.path.getsize(path) / 1e6,
            "median_ms": median_ms,
            "detections": detections,
        }

    text = report(results, labels, thresholds, args.ref_threshold, args.target_precision, args.min_support)
    print(text)
    if args.write_doc:
        write_doc(args.write_doc, "## Model karşılaştırması (otomatik üretildi)\n\n" + text)
        print(f"[OK] {args.write_doc} güncellendi")
    if args.json:
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump({k: {**v} for k, v in results.items()}, f, ensure_ascii=False)


if __name__ == "__main__":
    main()
