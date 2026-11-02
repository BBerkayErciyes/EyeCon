"""Google Colab'da çalışır (Linux): yolo26n ve yolo26s için FP32, FP16 ve INT8 TFLite üretir.

Adımlar için bkz. ai_vision_models/COLAB.md. Kısaca (Colab hücresinde):

    !pip install -q ultralytics==8.4.183 tensorflow onnx2tf
    %run colab_export.py                       # yüklediğiniz dosya
    # iç mekân fotoğraflarınızla birlikte kalibrasyon:
    %run colab_export.py --indoor /content/indoor_photos.zip

Çıktı: /content/eyecon_models/ içinde
    yolo26{n,s}_float32.tflite, yolo26{n,s}_float16.tflite, yolo26{n,s}_int8.tflite
    export_manifest.json   (boyutlar, kalibrasyon kaynağı, INT8/float skor oranı)
ve hepsini içeren /content/eyecon_models.zip.

INT8 kalibrasyonu: COCO val2017'den --calib-count (varsayılan 300) görüntü
(sıralı ilk N; tekrarlanabilir) + varsa kendi iç mekân fotoğraflarınız. Ultralytics'in
varsayılanı (coco8, 8 görüntü) INT8 skorlarını sıkıştırır (bizde en yüksek güven
0.69 iken float 0.88); daha çok ve çeşitli görüntü bunu azaltmalıdır. Sonunda aynı
örnek görüntüde INT8/float en yüksek skor oranı yazdırılır.
"""
import argparse
import glob
import json
import os
import platform
import shutil
import sys
import urllib.request
import zipfile

WORK = "/content" if os.path.isdir("/content") else os.getcwd()
CALIB = os.path.join(WORK, "calib")
OUT = os.path.join(WORK, "eyecon_models")
VAL_ZIP_URL = "http://images.cocodataset.org/zips/val2017.zip"
SAMPLE_URL = "https://ultralytics.com/images/bus.jpg"
IMAGE_EXT = (".jpg", ".jpeg", ".png")


def build_calibration(count, indoor_zip):
    """/content/calib/images/val altına görüntüleri toplar, yaml yolunu ve kaynak özetini döner."""
    from ultralytics import YOLO

    images = os.path.join(CALIB, "images", "val")
    shutil.rmtree(CALIB, ignore_errors=True)
    os.makedirs(images)

    zip_path = os.path.join(WORK, "val2017.zip")
    if not os.path.exists(zip_path):
        print("[INFO] COCO val2017 indiriliyor (~780 MB) ...")
        urllib.request.urlretrieve(VAL_ZIP_URL, zip_path)

    with zipfile.ZipFile(zip_path) as z:
        names = sorted(n for n in z.namelist() if n.lower().endswith(".jpg"))[:count]
        for n in names:
            with z.open(n) as src, open(os.path.join(images, os.path.basename(n)), "wb") as dst:
                shutil.copyfileobj(src, dst)

    indoor_count = 0
    if indoor_zip:
        with zipfile.ZipFile(indoor_zip) as z:
            for n in z.namelist():
                if n.lower().endswith(IMAGE_EXT) and not n.startswith("__MACOSX"):
                    with z.open(n) as src, open(os.path.join(images, "indoor_" + os.path.basename(n)), "wb") as dst:
                        shutil.copyfileobj(src, dst)
                    indoor_count += 1

    total = len(os.listdir(images))
    names_map = YOLO("yolo26n.pt").names
    yaml_path = os.path.join(CALIB, "calib.yaml")
    with open(yaml_path, "w", encoding="utf-8") as f:
        f.write(f"path: {CALIB}\ntrain: images/val\nval: images/val\nnames:\n")
        for i, name in names_map.items():
            f.write(f"  {i}: {name}\n")

    source = {
        "coco_val2017_first_n": len(names),
        "indoor_photos": indoor_count,
        "total_images": total,
        "note": "etiketsiz görüntüler; yalnızca kalibrasyon için",
    }
    if total < 300:
        print(f"[UYARI] kalibrasyon kümesi {total} görüntü; en az ~300 önerilir.")
    print(f"[INFO] kalibrasyon: {source}")
    return yaml_path, source


def export_size(size, calib_yaml, manifest):
    from ultralytics import YOLO

    name = f"yolo26{size}"
    saved = os.path.join(WORK, f"{name}_saved_model")
    shutil.rmtree(saved, ignore_errors=True)

    # float32 + float16 birlikte üretilir.
    YOLO(f"{name}.pt").export(format="tflite", imgsz=640)
    for kind in ("float32", "float16"):
        copy(os.path.join(saved, f"{name}_{kind}.tflite"), f"{name}_{kind}.tflite", manifest)

    shutil.rmtree(saved, ignore_errors=True)
    YOLO(f"{name}.pt").export(format="tflite", int8=True, imgsz=640, data=calib_yaml)
    copy(os.path.join(saved, f"{name}_int8.tflite"), f"{name}_int8.tflite", manifest)


def copy(src, target_name, manifest):
    if not os.path.exists(src):
        found = glob.glob(os.path.join(os.path.dirname(src), "*.tflite"))
        sys.exit(f"[HATA] {src} yok. Üretilenler: {found}")
    os.makedirs(OUT, exist_ok=True)
    target = os.path.join(OUT, target_name)
    shutil.copyfile(src, target)
    mb = os.path.getsize(target) / 1e6
    manifest["files"][target_name] = round(mb, 2)
    print(f"[OK] {target_name:<28}{mb:8.2f} MB")


def top_score(path, image):
    from ultralytics import YOLO

    result = YOLO(path)(image, verbose=False, conf=0.05)[0]
    return max((float(b.conf) for b in result.boxes), default=0.0)


def compression_report(sizes, manifest):
    sample = os.path.join(WORK, "bus.jpg")
    if not os.path.exists(sample):
        urllib.request.urlretrieve(SAMPLE_URL, sample)

    manifest["top_score_bus_jpg"] = {}
    print("\nEn yüksek güven (bus.jpg) ve INT8/float oranı:")
    for size in sizes:
        name = f"yolo26{size}"
        flt = top_score(f"{name}.pt", sample)
        int8 = top_score(os.path.join(OUT, f"{name}_int8.tflite"), sample)
        fp16 = top_score(os.path.join(OUT, f"{name}_float16.tflite"), sample)
        ratio = int8 / flt if flt else float("nan")
        manifest["top_score_bus_jpg"][name] = {
            "float_pt": round(flt, 3), "fp16": round(fp16, 3), "int8": round(int8, 3), "int8_over_float": round(ratio, 3),
        }
        print(f"  {name}: float {flt:.2f}  fp16 {fp16:.2f}  int8 {int8:.2f}  oran {ratio:.2f}"
              "   (eski 300-altı kalibrasyonla yolo26n: 0.69/0.88 = 0.78)")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--sizes", default="n,s")
    parser.add_argument("--calib-count", type=int, default=300)
    parser.add_argument("--indoor", help="iç mekân fotoğraflarını içeren zip (isteğe bağlı)")
    args = parser.parse_args()

    if platform.system() == "Windows":
        sys.exit("Bu betik Colab/Linux içindir (bkz. COLAB.md).")

    calib_yaml, source = build_calibration(args.calib_count, args.indoor)
    manifest = {"calibration": source, "files": {}}

    sizes = [s.strip() for s in args.sizes.split(",")]
    for size in sizes:
        export_size(size, calib_yaml, manifest)

    compression_report(sizes, manifest)

    with open(os.path.join(OUT, "export_manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)

    archive = shutil.make_archive(OUT, "zip", OUT)
    print(f"\n[HAZIR] {archive} ({os.path.getsize(archive) / 1e6:.1f} MB) — indirin (COLAB.md adım 6).")


if __name__ == "__main__":
    main()
