"""Karşılaştırma için tüm model varyantlarını dışa aktarır -> weights/variants/.

    python scripts/export_variants.py            # n ve s, hepsi
    python scripts/export_variants.py --sizes n  # yalnızca nano
    python scripts/export_variants.py --skip-int8

Üretilen dosyalar (boyutlar docs/vision_evaluation.md'de):
    yolo26{n,s}_float32.tflite, yolo26{n,s}_float16.tflite, yolo26{n,s}_int8.tflite

`ultralytics` tflite dışa aktarımı float32 ve float16 dosyalarını birlikte
üretir; INT8 ayrı bir geçiştir ve kalibrasyon için `--data` (varsayılan
coco8) kullanır. Mevcut uygulama modeli `weights/yolo26n_int8.tflite` bu
betikle değiştirilmez; "yolo26n INT8" varyantı için o dosya kullanılır.
Not: kalibrasyon verisi iç mekân değildir; kendi iç mekân fotoğraflarınızı
`--data` ile bir YAML olarak vermek INT8 skor sıkışmasını azaltabilir.
"""
import argparse
import glob
import os
import platform
import shutil
import sys

from ultralytics import YOLO

OUT = os.path.join("weights", "variants")


def move(pattern, target_name):
    found = glob.glob(pattern, recursive=True)
    if not found:
        print(f"[UYARI] bulunamadı: {pattern}")
        return
    os.makedirs(OUT, exist_ok=True)
    target = os.path.join(OUT, target_name)
    shutil.copyfile(found[0], target)
    print(f"[OK] {target} ({os.path.getsize(target) / 1e6:.2f} MB)")


def export(size, skip_int8, data):
    name = f"yolo26{size}"
    model = YOLO(f"{name}.pt")

    # float32 + float16 birlikte üretilir.
    model.export(format="tflite", imgsz=640)
    move(f"{name}_saved_model/{name}_float32.tflite", f"{name}_float32.tflite")
    move(f"{name}_saved_model/{name}_float16.tflite", f"{name}_float16.tflite")

    if skip_int8:
        return

    model = YOLO(f"{name}.pt")
    kwargs = {"data": data} if data else {}
    model.export(format="tflite", int8=True, imgsz=640, **kwargs)
    move(f"{name}_saved_model/{name}_int8.tflite", f"{name}_int8.tflite")


def main():
    # ultralytics: "LiteRT export only supported on Linux x86 and macOS".
    if platform.system() == "Windows":
        sys.exit(
            "tflite dışa aktarımı Windows'ta desteklenmiyor. WSL2 (Ubuntu), Linux, macOS ya da "
            "Colab'da çalıştırın:\n"
            "  pip install ultralytics tensorflow onnx2tf\n"
            "  python scripts/export_variants.py\n"
            "Sonra weights/variants/ klasörünü bu makineye kopyalayın."
        )

    parser = argparse.ArgumentParser()
    parser.add_argument("--sizes", default="n,s")
    parser.add_argument("--skip-int8", action="store_true")
    parser.add_argument("--data", help="INT8 kalibrasyonu için veri YAML'ı (varsayılan: coco8)")
    args = parser.parse_args()

    for size in args.sizes.split(","):
        export(size.strip(), args.skip_int8, args.data)


if __name__ == "__main__":
    main()
