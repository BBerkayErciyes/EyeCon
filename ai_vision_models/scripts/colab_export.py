"""Google Colab'da çalışır (Linux, Python 3.13): yolo26n ve yolo26s için LiteRT (.tflite) varyantları üretir.

Ultralytics 8.4.183'te `format='tflite'` kullanımdan kalktı ve LiteRT dışa aktarımına
yönlendirilir; bu betik `format='litert'` kullanır. Adımlar için bkz. ai_vision_models/COLAB.md.

KURULUM (ilk hücre) ve ZORUNLU YENİDEN BAŞLATMA:

    !pip install -q ultralytics==8.4.183 "litert-torch>=0.9.0" "ai-edge-litert>=2.1.4"
    # Runtime -> Restart session   (bu adım zorunlu; aşağıya bakın)

Sonra:

    %run colab_export.py                                   # COCO val alt kümesiyle kalibrasyon
    %run colab_export.py --indoor /content/indoor_photos.zip

Neden yeniden başlatma: Ultralytics, eksik gereksinimleri dışa aktarma sırasında kendisi
kurar (AutoUpdate). Bu, çalışan oturumda numpy/scipy sürümlerini değiştirir ve içe aktarma
çakışması ("numpy.dtype size changed" vb.) doğurur. Bu betik bu yüzden (1) başta
`YOLO_AUTOINSTALL=False` ayarlar, (2) gerekli paketler eksikse hiçbir şey kurmadan durur.

Üretilen varyantlar (her boyut için; her biri ayrı try/except içinde, biri başarısız olsa
diğerleri sürer):
    float32   quantize=None            -> yolo26{n,s}_float32.tflite
    fp16      DENEYSEL: float32 modelin ağırlıkları ai-edge-quantizer ile FP16'ya çevrilir
              (Ultralytics ayrı FP16 dosyası üretmez; LiteRT FP32 modeli GPU delegate ile
              çalışma anında FP16 çalıştırır). Doğrulanamazsa "başarısız" yazılır.
    int8      quantize=8 (statik, 300+ görüntü kalibrasyonu) -> yolo26{n,s}_int8.tflite
    w8a32     quantize='w8a32' (yalnızca ağırlık INT8, etkinleştirmeler FP32, kalibrasyonsuz)
              -> yolo26{n,s}_w8a32.tflite   (skor sıkışması beklenmez)
    w8a16     (--extra w8a16) statik int8 ağırlık + int16 etkinleştirme.

ONNX YEDEK YOLU: bir LiteRT varyantı başarısız olursa o boyut için ONNX dışa aktarımı
yapılır (yolo26{n,s}_fp32.onnx; mümkünse _fp16.onnx ve _int8dyn.onnx). Bunlar PC'de
`compare_models.py` ile doğruluk karşılaştırması içindir; telefondaki eklenti .tflite
ister. `--onnx2tf` verilirse (ve `pip install onnx2tf tensorflow` yapılmışsa) ONNX'ten
.tflite üretmek de denenir (eski yol; eklentinin tanıdığı çıktı düzenine en yakın olan).

Çıktı: /content/eyecon_models/ + export_manifest.json (durumlar, boyutlar, kalibrasyon
kaynağı, INT8/float skor oranı) + /content/eyecon_models.zip
"""
import argparse
import glob
import importlib.metadata as metadata
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import urllib.request
import zipfile

# Ultralytics içe aktarılmadan ÖNCE: mid-run kurulum numpy/scipy çakışması yaratır.
os.environ.setdefault("YOLO_AUTOINSTALL", "False")

WORK = "/content" if os.path.isdir("/content") else os.getcwd()
CALIB = os.path.join(WORK, "calib")
OUT = os.path.join(WORK, "eyecon_models")
VAL_ZIP_URL = "http://images.cocodataset.org/zips/val2017.zip"
SAMPLE_URL = "https://ultralytics.com/images/bus.jpg"
IMAGE_EXT = (".jpg", ".jpeg", ".png")

REQUIRED = {  # paket -> en düşük sürüm
    "ultralytics": "8.4.183",
    "litert-torch": "0.9.0",
    "ai-edge-litert": "2.1.4",
}
INSTALL_CELL = '!pip install -q ultralytics==8.4.183 "litert-torch>=0.9.0" "ai-edge-litert>=2.1.4"'
RESTART_MESSAGE = (
    "Runtime -> Restart session yapın (zorunlu), sonra yalnızca bu betiği çalıştırın "
    "(kurulum hücresini yeniden çalıştırmayın)."
)

DEFAULT_VARIANTS = ["float32", "fp16", "int8", "w8a32"]
EXTRA_VARIANTS = ["w8a16"]
NEEDS_CALIBRATION = {"int8", "w8a16"}


# --------------------------------------------------------------------------- ön denetim


def _version_tuple(text):
    parts = re.findall(r"\d+", text)[:3]

    return tuple(int(p) for p in parts) + (0,) * (3 - len(parts))


def installed_version(package):
    try:
        return metadata.version(package)
    except metadata.PackageNotFoundError:
        return None


def preflight():
    """Eksik/uyumsuz paket varsa (sorun listesi, uyarı listesi) döner; HİÇBİR ŞEY KURMAZ."""
    problems, warnings = [], []

    for package, minimum in REQUIRED.items():
        version = installed_version(package)

        if version is None:
            problems.append(f"{package} kurulu değil (>= {minimum} gerekli)")
        elif _version_tuple(version) < _version_tuple(minimum):
            problems.append(f"{package} {version} çok eski (>= {minimum} gerekli)")

    ultralytics_version = installed_version("ultralytics")

    if ultralytics_version and ultralytics_version != REQUIRED["ultralytics"]:
        warnings.append(f"ultralytics {ultralytics_version} (beklenen {REQUIRED['ultralytics']})")

    if installed_version("ai-edge-quantizer") is None:
        warnings.append(
            "ai-edge-quantizer kurulu değil: INT8/w8a32/fp16 varyantları başarısız olur. "
            "Kurulum hücresine 'ai-edge-quantizer>=0.6.0' ekleyip oturumu yeniden başlatın."
        )

    try:
        import numpy  # noqa: F401
        import scipy  # noqa: F401
    except Exception as error:  # numpy/scipy ikili uyumsuzluğu
        problems.append(f"numpy/scipy içe aktarılamadı ({error})")

    return problems, warnings


# --------------------------------------------------------------------------- kalibrasyon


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


# --------------------------------------------------------------------------- LiteRT dışa aktarma


def target_name(size, variant):
    return f"yolo26{size}_{variant}.tflite"


def _publish(src, name):
    """Üretilen dosyayı OUT içine kopyalar; (yol, MB) döner."""
    if not src or not os.path.exists(src):
        raise FileNotFoundError(f"dışa aktarma dosya döndürmedi: {src!r}")

    os.makedirs(OUT, exist_ok=True)
    target = os.path.join(OUT, name)
    shutil.copyfile(src, target)

    return target, round(os.path.getsize(target) / 1e6, 2)


def export_litert(size, quantize, calib_yaml):
    """Tek bir LiteRT dışa aktarımı; üretilen .tflite yolunu döner."""
    from ultralytics import YOLO

    kwargs = {"format": "litert", "imgsz": 640, "quantize": quantize}

    if quantize in (8, "w8a16"):
        if not calib_yaml:
            raise RuntimeError("kalibrasyon kümesi hazırlanamadı")
        kwargs["data"] = calib_yaml

    return YOLO(f"yolo26{size}.pt").export(**kwargs)


def fp16_from_float32(float32_path, fp16_path):
    """DENEYSEL: FP32 .tflite'ın ağırlıklarını FP16'ya çevirir (ai-edge-quantizer, float casting).

    Ultralytics ayrı bir FP16 dosyası üretmez. Bu işlev ai-edge-quantizer'ın belgelenmiş
    float-casting tarifine dayanır ve yalnızca Colab'da denenebilir; başarısız olursa istisna fırlatır.
    """
    from ai_edge_quantizer import qtyping, quantizer, recipe

    qt = quantizer.Quantizer(float32_path)
    qt.update_quantization_recipe(
        regex=".*",
        operation_name=qtyping.TFLOperationName.ALL_SUPPORTED,
        algorithm_key=recipe.AlgorithmName.FLOAT_CASTING,
        op_config=qtyping.OpQuantizationConfig(
            weight_tensor_config=qtyping.TensorQuantizationConfig(
                num_bits=16, dtype=qtyping.TensorDataType.FLOAT
            ),
            compute_precision=qtyping.ComputePrecision.FLOAT,
            explicit_dequantize=True,
        ),
    )
    qt.quantize().export_model(fp16_path, overwrite=True)

    return fp16_path


def run_litert_variant(size, variant, calib_yaml, float32_cache):
    """Bir varyantı üretir; (dosya yolu) döner, hata fırlatabilir."""
    if variant == "float32":
        path = export_litert(size, None, calib_yaml)
        float32_cache[size] = path
        return path
    if variant == "int8":
        return export_litert(size, 8, calib_yaml)
    if variant == "w8a32":
        return export_litert(size, "w8a32", calib_yaml)
    if variant == "w8a16":
        return export_litert(size, "w8a16", calib_yaml)
    if variant == "fp16":
        base = float32_cache.get(size)

        if not base or not os.path.exists(base):
            raise RuntimeError("fp16 için önce float32 başarıyla üretilmeli")

        return fp16_from_float32(base, os.path.join(WORK, f"yolo26{size}_fp16_tmp.tflite"))

    raise ValueError(f"bilinmeyen varyant: {variant}")


def run_plan(sizes, variants, exporter, publisher=None, log=print):
    """Tüm (boyut, varyant) çiftlerini sırayla dener; biri başarısız olsa diğerleri sürer.

    exporter(size, variant) -> üretilen dosya yolu. publisher(path, name) -> (yol, MB).
    Döner: {"yolo26n_float32": {"status": "ok"|"failed", "mb"|"error": ...}, ...}
    """
    publisher = publisher or _publish
    results = {}

    for size in sizes:
        for variant in variants:
            key = f"yolo26{size}_{variant}"

            try:
                produced = exporter(size, variant)
                path, mb = publisher(produced, target_name(size, variant))
                results[key] = {"status": "ok", "file": os.path.basename(path), "mb": mb}
                log(f"[OK]     {key:<22}{mb:8.2f} MB")
            except Exception as error:  # noqa: BLE001 - bilerek geniş: hata raporlanır, akış sürer
                results[key] = {"status": "failed", "error": f"{type(error).__name__}: {error}"[:400]}
                log(f"[HATA]   {key:<22}{type(error).__name__}: {str(error)[:200]}")

    return results


def failed_sizes(results):
    """En az bir LiteRT varyantı başarısız olan model boyutları ('n', 's')."""
    prefix = "yolo26"

    return sorted({
        key[len(prefix)]
        for key, info in results.items()
        if info["status"] != "ok" and key.startswith(prefix) and "." not in key
    })


def summarize(results, log=print):
    """Başarılı ve başarısız varyantları açıkça yazdırır; (başarılı, başarısız) listeleri döner."""
    ok = [k for k, v in results.items() if v["status"] == "ok"]
    failed = [k for k, v in results.items() if v["status"] != "ok"]

    log("\n" + "=" * 60)
    log(f"BAŞARILI ({len(ok)}): " + (", ".join(ok) if ok else "-"))
    log(f"BAŞARISIZ ({len(failed)}): " + (", ".join(failed) if failed else "-"))
    for key in failed:
        log(f"  - {key}: {results[key].get('error', '?')}")
    log("=" * 60)

    return ok, failed


# --------------------------------------------------------------------------- ONNX yedek yolu


def onnx_fallback(size, results, try_onnx2tf=False, log=print):
    """LiteRT başarısız olduğunda ONNX yolu. PC karşılaştırması için ONNX; isteğe bağlı onnx2tf."""
    from ultralytics import YOLO

    base = f"yolo26{size}"
    onnx_path = None

    def record(key, fn):
        try:
            produced = fn()
            path, mb = _publish(produced, os.path.basename(produced))
            results[key] = {"status": "ok", "file": os.path.basename(path), "mb": mb, "fallback": "onnx"}
            log(f"[OK]     {key:<22}{mb:8.2f} MB  (ONNX yedek)")
        except Exception as error:  # noqa: BLE001
            results[key] = {"status": "failed", "error": f"{type(error).__name__}: {error}"[:400], "fallback": "onnx"}
            log(f"[HATA]   {key:<22}{type(error).__name__}: {str(error)[:200]}  (ONNX yedek)")

    def fp32():
        nonlocal onnx_path
        onnx_path = YOLO(f"{base}.pt").export(format="onnx", imgsz=640)
        final = os.path.join(WORK, f"{base}_fp32.onnx")
        shutil.copyfile(onnx_path, final)
        return final

    record(f"{base}_fp32.onnx", fp32)

    if onnx_path is None:
        return

    def fp16():
        from onnxconverter_common import float16  # pip install onnx onnxconverter-common
        import onnx

        out = os.path.join(WORK, f"{base}_fp16.onnx")
        onnx.save(float16.convert_float_to_float16(onnx.load(onnx_path), keep_io_types=True), out)
        return out

    def int8_dynamic():
        from onnxruntime.quantization import QuantType, quantize_dynamic  # pip install onnxruntime

        out = os.path.join(WORK, f"{base}_int8dyn.onnx")
        quantize_dynamic(onnx_path, out, weight_type=QuantType.QUInt8)
        return out

    record(f"{base}_fp16.onnx", fp16)
    record(f"{base}_int8dyn.onnx", int8_dynamic)

    if try_onnx2tf:
        def via_onnx2tf():
            folder = os.path.join(WORK, f"{base}_onnx2tf")
            shutil.rmtree(folder, ignore_errors=True)
            subprocess.run(["onnx2tf", "-i", onnx_path, "-o", folder], check=True)
            found = sorted(glob.glob(os.path.join(folder, "*_float32.tflite")))

            if not found:
                raise FileNotFoundError("onnx2tf *_float32.tflite üretmedi")

            for extra in glob.glob(os.path.join(folder, "*_float16.tflite")):
                _publish(extra, f"{base}_onnx2tf_float16.tflite")

            final = os.path.join(WORK, f"{base}_onnx2tf_float32.tflite")
            shutil.copyfile(found[0], final)
            return final

        record(f"{base}_onnx2tf_float32", via_onnx2tf)


# --------------------------------------------------------------------------- rapor


def top_score(path, image):
    from ultralytics import YOLO

    result = YOLO(path)(image, verbose=False, conf=0.05)[0]

    return max((float(b.conf) for b in result.boxes), default=0.0)


def compression_report(sizes, results, manifest, log=print):
    """Aynı örnek görüntüde her başarılı varyantın en yüksek skoru ve float .pt'ye oranı."""
    sample = os.path.join(WORK, "bus.jpg")

    try:
        if not os.path.exists(sample):
            urllib.request.urlretrieve(SAMPLE_URL, sample)
    except Exception as error:  # noqa: BLE001
        log(f"[UYARI] örnek görüntü indirilemedi, skor oranı atlandı: {error}")
        return

    manifest["top_score_bus_jpg"] = {}
    log("\nEn yüksek güven (bus.jpg) ve float .pt'ye oranı:")

    for size in sizes:
        name = f"yolo26{size}"

        try:
            reference = top_score(f"{name}.pt", sample)
        except Exception as error:  # noqa: BLE001
            log(f"  {name}: referans (.pt) ölçülemedi: {error}")
            continue

        manifest["top_score_bus_jpg"][name] = {"float_pt": round(reference, 3)}
        log(f"  {name}: float(.pt) {reference:.2f}")

        for key, info in results.items():
            if not key.startswith(name + "_") or info["status"] != "ok" or not info["file"].endswith(".tflite"):
                continue

            variant = key[len(name) + 1:]

            try:
                score = top_score(os.path.join(OUT, info["file"]), sample)
                ratio = score / reference if reference else float("nan")
                manifest["top_score_bus_jpg"][name][variant] = {"score": round(score, 3), "ratio": round(ratio, 3)}
                log(f"    {variant:<8} {score:.2f}  oran {ratio:.2f}")
            except Exception as error:  # noqa: BLE001
                manifest["top_score_bus_jpg"][name][variant] = {"error": f"{type(error).__name__}: {error}"[:200]}
                log(f"    {variant:<8} ölçülemedi: {type(error).__name__}: {str(error)[:120]}")

    log("  (eski onnx2tf INT8 yolo26n: 0.69 / 0.88 = 0.78)")


# --------------------------------------------------------------------------- ana akış


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--sizes", default="n,s")
    parser.add_argument("--variants", default=",".join(DEFAULT_VARIANTS),
                        help=f"virgülle; varsayılan {','.join(DEFAULT_VARIANTS)}; ek: {','.join(EXTRA_VARIANTS)}")
    parser.add_argument("--extra", default="", help="ek varyantlar, ör. w8a16")
    parser.add_argument("--calib-count", type=int, default=300)
    parser.add_argument("--indoor", help="iç mekân fotoğraflarını içeren zip (isteğe bağlı)")
    parser.add_argument("--onnx2tf", action="store_true", help="ONNX yedek yolunda onnx2tf ile .tflite de dene")
    parser.add_argument("--no-fallback", action="store_true", help="ONNX yedek yolunu kapat")
    parser.add_argument("--skip-preflight", action="store_true", help="paket denetimini atla (önerilmez)")
    args = parser.parse_args()

    if platform.system() == "Windows":
        sys.exit("Bu betik Colab/Linux içindir (bkz. COLAB.md).")

    if not args.skip_preflight:
        problems, warnings = preflight()

        for warning in warnings:
            print(f"[UYARI] {warning}")

        if problems:
            print("[DURDU] Gerekli paketler hazır değil:")
            for problem in problems:
                print(f"  - {problem}")
            sys.exit(
                "\nBu betik hiçbir şey kurmaz (kurulum, çalışan oturumda numpy/scipy çakışması yaratır).\n"
                f"1) Kurulum hücresi:\n   {INSTALL_CELL}\n2) {RESTART_MESSAGE}"
            )

    sizes = [s.strip() for s in args.sizes.split(",") if s.strip()]
    variants = [v.strip() for v in args.variants.split(",") if v.strip()]
    variants += [v.strip() for v in args.extra.split(",") if v.strip() and v.strip() not in variants]

    manifest = {"calibration": None, "files": {}, "variants": {}, "environment": {
        pkg: installed_version(pkg) for pkg in
        ("ultralytics", "litert-torch", "ai-edge-litert", "ai-edge-quantizer", "numpy", "torch")
    }}

    calib_yaml = None

    if any(v in NEEDS_CALIBRATION for v in variants):
        try:
            calib_yaml, manifest["calibration"] = build_calibration(args.calib_count, args.indoor)
        except Exception as error:  # noqa: BLE001
            print(f"[HATA] kalibrasyon kümesi hazırlanamadı: {type(error).__name__}: {error}")
            print("       statik INT8 varyantları başarısız sayılacak; w8a32 (kalibrasyonsuz) yine denenir.")

    float32_cache = {}

    def exporter(size, variant):
        return run_litert_variant(size, variant, calib_yaml, float32_cache)

    # float32 önce (fp16 ona bağlı)
    ordered = sorted(variants, key=lambda v: (v != "float32", variants.index(v)))
    results = run_plan(sizes, ordered, exporter)

    # LiteRT'te başarısız olan her boyut için ONNX yedek yolu
    if not args.no_fallback:
        for size in failed_sizes(results):
            print(f"\n[YEDEK] yolo26{size}: LiteRT varyantı(ları) başarısız, ONNX yedek yolu deneniyor ...")
            try:
                onnx_fallback(size, results, try_onnx2tf=args.onnx2tf)
            except Exception as error:  # noqa: BLE001
                print(f"[HATA] ONNX yedek yolu çöktü: {type(error).__name__}: {error}")

    ok, failed = summarize(results)
    manifest["variants"] = results
    manifest["files"] = {info["file"]: info["mb"] for info in results.values() if info["status"] == "ok"}

    try:
        compression_report(sizes, results, manifest)
    except Exception as error:  # noqa: BLE001
        print(f"[UYARI] skor oranı raporu atlandı: {type(error).__name__}: {error}")

    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "export_manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)

    archive = shutil.make_archive(OUT, "zip", OUT)
    print(f"\n[HAZIR] {archive} ({os.path.getsize(archive) / 1e6:.1f} MB) — indirin (COLAB.md adım 6).")

    if not ok:
        sys.exit("Hiçbir varyant üretilemedi; yukarıdaki hatalara bakın (COLAB.md 'Sorun giderme').")


if __name__ == "__main__":
    main()
