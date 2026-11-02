"""Google Colab'da çalışır (Linux, Python 3.13): yolo26n ve yolo26s için LiteRT (.tflite) varyantları üretir.

Ultralytics 8.4.183'te `format='tflite'` kullanımdan kalktı ve LiteRT (litert_torch) dışa
aktarımına yönlendirilir; bu betik `format='litert'` kullanır. Adımlar: ai_vision_models/COLAB.md.

KURULUM (ilk hücre) ve ZORUNLU YENİDEN BAŞLATMA:

    !pip install -q ultralytics==8.4.183 "litert-torch>=0.9.0" "ai-edge-litert>=2.1.4"
    # Runtime -> Restart session   (zorunlu)

Sonra:  %run colab_export.py [--indoor /content/indoor_photos.zip]

GERÇEK ÇIKTI YOLLARI (Ultralytics 8.4.183 kaynağı + gerçek Colab çalıştırması):
  `model.export(format='litert', ...)` dosyayı AĞIRLIK DOSYASININ YANINA yazar ve yolunu DÖNER:
      quantize=None   -> /content/yolo26n.tflite          (FP32; 9.5 MB)
      quantize=8      -> /content/yolo26n_int8.tflite
      quantize='w8a16'-> /content/yolo26n_w8a16.tflite
      quantize='w8a32'-> /content/yolo26n_w8a32.tflite
  (`yolo26n_saved_model/...` eski onnx2tf yoluydu; artık yok.) Bu betik sabit yol KULLANMAZ: dönen
  yolu kullanır, yoksa beklenen adı arar, bulamazsa klasörün içeriğini hata mesajına yazar.
  Her sonuç HEMEN `eyecon_models/yolo26{n,s}_{precision}.tflite` adına TAŞINIR; böylece bir
  sonraki dışa aktarma ona dokunamaz.

DESTEKLENEN ARGÜMANLAR (docs.ultralytics.com/integrations/litert + exporter.py):
  format, imgsz, quantize, batch, data, fraction, device. `quantize`; `half`/`int8` yerine geçer.
  UYARI: `half=True` -> `quantize=16`; litert_torch bunu FP32 olarak yazar VE FP32 ile AYNI dosya
  adına (`yolo26n.tflite`) yazar, yani float32 dosyasının üzerine yazardı. Bu yüzden bu betik
  `half`/`quantize=16` HİÇ KULLANMAZ. Ayrı bir FP16 dosyası üretilmez (LiteRT FP32 modeli GPU
  delegate ile çalışma anında FP16 çalıştırır).

VARYANTLAR (her boyut için; her biri ayrı try/except, biri başarısız olsa diğerleri sürer):
    float32  quantize=None     -> yolo26{n,s}_float32.tflite
    float16  DENEYSEL: float32 dosyanın AĞIRLIKLARI ai-edge-quantizer ile FP16'ya çevrilir
             -> yolo26{n,s}_float16.tflite   (Ultralytics üretmez; doğrulanamazsa "başarısız")
    int8     quantize=8, `data=` ile 300+ görüntülük özel kalibrasyon (aşağıya bakın)
    w8a32    quantize='w8a32': yalnızca ağırlık INT8, FP32 etkinleştirme, kalibrasyonsuz
    w8a16    (--extra w8a16)

KALİBRASYON: `quantize=8` / `'w8a16'` için Ultralytics `data=<yaml>` içindeki `val` bölümünü
(`build_yolo_dataset`, `fraction` kadar) kullanır; verilmezse görev için varsayılan küçük bir
küme (uygulamadaki mevcut modelde `coco8.yaml`, 8 görüntü: metadata.json `args.data`). Bu betik
COCO val2017'nin ilk N (varsayılan 300) görüntüsü + isteğe bağlı iç mekân fotoğraflarınızdan
etiketsiz bir küme kurar (etiketsiz klasörün bu yükleyiciyle çalıştığı doğrulandı: yalnızca uyarı).

TENSÖR DÜZENİ UYUMU: her çıktı `ai_edge_litert` ile incelenir (giriş/çıkış şekil, dtype,
niceleme, metadata) ve uygulamadaki `ultralytics_yolo` Android eklentisinin kabul ettiği düzenle
karşılaştırılır (`check_plugin_compat`). Sonuçlar tabloya ve manifeste yazılır.

ONNX YEDEK YOLU: bir LiteRT varyantı başarısız olursa o boyut için ONNX dışa aktarımı yapılır
(PC karşılaştırması için; telefondaki eklenti .tflite ister). `--onnx2tf` ile ONNX'ten .tflite de denenir.

Çıktı: /content/eyecon_models/ + export_manifest.json + /content/eyecon_models.zip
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

DEFAULT_VARIANTS = ["float32", "float16", "int8", "w8a32"]
EXTRA_VARIANTS = ["w8a16"]
NEEDS_CALIBRATION = {"int8", "w8a16"}

# `quantize` değerine göre Ultralytics'in yazdığı dosya adı eki (litert.py: quant_tag).
QUANT_TAG = {None: "", 8: "_int8", "w8a16": "_w8a16", "w8a32": "_w8a32"}

# Uygulamadaki mevcut model (mobile_app/assets/models/yolo26n_int8.tflite) ai_edge_litert ile ölçüldü:
# giriş serving_default_args_0 [1,3,640,640] float32, çıkış [1,84,8400] float32 (niceleme yok),
# xywh 0..1 (normalize), metadata.end2end=False, args={data: coco8.yaml, quantize: 8}.
REFERENCE_APP_MODEL = {
    "input_shape": [1, 3, 640, 640],
    "input_dtype": "float32",
    "output_shape": [1, 84, 8400],
    "output_dtype": "float32",
    "end2end": False,
}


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
            "ai-edge-quantizer kurulu değil: int8/w8a32/float16 varyantları başarısız olur. "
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
        "used_by": "Ultralytics build_yolo_dataset(data=<yaml>, split=val, fraction=1.0)",
        "note": "etiketsiz görüntüler; yalnızca kalibrasyon için",
    }
    if total < 300:
        print(f"[UYARI] kalibrasyon kümesi {total} görüntü; en az ~300 önerilir.")
    print(f"[INFO] kalibrasyon: {source}")
    return yaml_path, source


# --------------------------------------------------------------------------- LiteRT dışa aktarma


def target_name(size, variant):
    return f"yolo26{size}_{variant}.tflite"


def resolve_output(returned, size, quantize, search_dirs=None):
    """Dışa aktarmanın GERÇEK dosyasını bulur: önce `export()`'un döndürdüğü yol, sonra beklenen ad.

    Bulunamazsa hata mesajı aranan yolları ve klasörlerdeki .tflite dosyalarını gösterir
    (boş liste yerine gerçek içerik)."""
    expected = f"yolo26{size}{QUANT_TAG[quantize]}.tflite"
    dirs = search_dirs or [os.getcwd(), WORK]
    candidates = ([str(returned)] if returned else []) + [os.path.join(d, expected) for d in dirs]

    for candidate in candidates:
        if os.path.isfile(candidate):
            return candidate

    present = sorted({p for d in dirs for p in glob.glob(os.path.join(d, "*.tflite"))})

    raise FileNotFoundError(
        f"{expected} bulunamadı. export() döndürdü: {returned!r}; bakılan yollar: {candidates}; "
        f"klasörlerdeki .tflite dosyaları: {present}"
    )


def move_to_final(src, name, out_dir=None):
    """Dosyayı HEMEN nihai adına taşır (kopya değil): sonraki dışa aktarma ona dokunamaz.

    (yol, MB) döner."""
    if not src or not os.path.isfile(src):
        raise FileNotFoundError(f"taşınacak dosya yok: {src!r}")

    out_dir = out_dir or OUT
    os.makedirs(out_dir, exist_ok=True)
    target = os.path.join(out_dir, name)

    if os.path.abspath(src) != os.path.abspath(target):
        if os.path.exists(target):
            os.remove(target)

        shutil.move(src, target)

    return target, round(os.path.getsize(target) / 1e6, 2)


def export_litert(size, quantize, calib_yaml):
    """Tek bir LiteRT dışa aktarımı; GERÇEK .tflite yolunu döner (sabit yol yok)."""
    from ultralytics import YOLO

    kwargs = {"format": "litert", "imgsz": 640, "quantize": quantize}

    if quantize in (8, "w8a16"):
        if not calib_yaml:
            raise RuntimeError("kalibrasyon kümesi hazırlanamadı")

        kwargs["data"] = calib_yaml

    returned = YOLO(f"yolo26{size}.pt").export(**kwargs)

    return resolve_output(returned, size, quantize)


def float16_from_float32(float32_path, out_path):
    """DENEYSEL: FP32 .tflite'ın ağırlıklarını FP16'ya çevirir (ai-edge-quantizer, float casting).

    Ultralytics ayrı bir FP16 dosyası üretmez. Bu işlev ai-edge-quantizer'ın float-casting
    tarifine dayanır, yalnızca Colab'da denenebilir ve doğrulanmamıştır; başarısız olursa istisna fırlatır.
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
    qt.quantize().export_model(out_path, overwrite=True)

    return out_path


def run_litert_variant(size, variant, calib_yaml, published):
    """Bir varyantı üretir; GERÇEK dosya yolunu döner. `published`: {(size, variant): nihai yol}."""
    if variant == "float32":
        return export_litert(size, None, calib_yaml)
    if variant == "int8":
        return export_litert(size, 8, calib_yaml)
    if variant == "w8a32":
        return export_litert(size, "w8a32", calib_yaml)
    if variant == "w8a16":
        return export_litert(size, "w8a16", calib_yaml)
    if variant == "float16":
        base = published.get((size, "float32"))

        if not base or not os.path.exists(base):
            raise RuntimeError("float16 için önce float32 başarıyla üretilmeli")

        return float16_from_float32(base, os.path.join(WORK, f"yolo26{size}_float16_tmp.tflite"))

    raise ValueError(f"bilinmeyen varyant: {variant}")


def run_plan(sizes, variants, exporter, publisher=None, log=print):
    """Tüm (boyut, varyant) çiftlerini sırayla dener; biri başarısız olsa diğerleri sürer.

    exporter(size, variant) -> üretilen dosya yolu. publisher(path, name) -> (nihai yol, MB);
    her sonuç üretilir üretilmez nihai adına taşınır.
    Döner: {"yolo26n_float32": {"status": "ok"|"failed", "file", "path", "mb" | "error"}, ...}
    """
    publisher = publisher or move_to_final
    results = {}

    for size in sizes:
        for variant in variants:
            key = f"yolo26{size}_{variant}"

            try:
                produced = exporter(size, variant)
                path, mb = publisher(produced, target_name(size, variant))
                results[key] = {
                    "status": "ok",
                    "file": os.path.basename(path),
                    "path": path,
                    "mb": mb,
                    "size": size,
                    "variant": variant,
                }
                log(f"[OK]     {key:<22}{mb:8.2f} MB")
            except Exception as error:  # noqa: BLE001 - bilerek geniş: hata raporlanır, akış sürer
                results[key] = {
                    "status": "failed",
                    "error": f"{type(error).__name__}: {error}"[:600],
                    "size": size,
                    "variant": variant,
                }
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


# --------------------------------------------------------------------------- tensör düzeni


def inspect_tflite(path):
    """ai_edge_litert ile giriş/çıkış şekil, dtype, niceleme ve metadata.json özeti."""
    from ai_edge_litert.interpreter import Interpreter

    interpreter = Interpreter(model_path=path)
    interpreter.allocate_tensors()

    def describe(details):
        return [
            {
                "name": d["name"],
                "shape": [int(x) for x in d["shape"]],
                "dtype": d["dtype"].__name__,
                "quantization": [float(d["quantization"][0]), int(d["quantization"][1])],
            }
            for d in details
        ]

    info = {
        "inputs": describe(interpreter.get_input_details()),
        "outputs": describe(interpreter.get_output_details()),
        "metadata": {},
    }

    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as z:
            if "metadata.json" in z.namelist():
                raw = json.loads(z.read("metadata.json"))
                info["metadata"] = {
                    "version": raw.get("version"),
                    "end2end": raw.get("end2end"),
                    "imgsz": raw.get("imgsz"),
                    "classes": len(raw.get("names", {})),
                    "args": raw.get("args"),
                }

    return info


def check_plugin_compat(info):
    """`ultralytics_yolo` 0.6.16 Android eklentisinin (ObjectDetector.kt/LiteRtModel.kt) kabul ettiği
    düzenle karşılaştırır. (verdict, nedenler) döner; verdict: 'uyumlu-ham', 'uyumlu-uctan-uca', 'UYUMSUZ'.

    Eklenti: giriş float32, NCHW [1,3,H,W] (litert-torch, ad args_0) ya da NHWC [1,H,W,3]; çıkış
    [1,F,N]: `N < F ve N >= 6` ise uçtan uca satırlar [x1,y1,x2,y2,conf,cls] (ör. [1,300,6]); aksi halde
    ham [1,4+nc,anchor] (xywh + sınıf skorları, NMS eklentide). Koordinatlar 0..1 (<=2) ya da piksel
    olabilir (eklenti otomatik ayırır). INT8 çıkış/giriş dequantize EDİLMEDEN okunur, bu yüzden
    float32 giriş/çıkış şarttır."""
    reasons = []
    inputs, outputs = info.get("inputs", []), info.get("outputs", [])

    if len(inputs) != 1:
        reasons.append(f"tek girişli model bekleniyor, {len(inputs)} giriş var")
    else:
        shape, dtype = inputs[0]["shape"], inputs[0]["dtype"]
        nchw = len(shape) == 4 and shape[0] == 1 and shape[1] == 3
        nhwc = len(shape) == 4 and shape[0] == 1 and shape[3] == 3

        if not (nchw or nhwc):
            reasons.append(f"giriş şekli {shape} [1,3,H,W] ya da [1,H,W,3] değil")
        elif nchw and shape[2] != shape[3] or nhwc and shape[1] != shape[2]:
            reasons.append(f"giriş kare değil: {shape}")

        if dtype != "float32":
            reasons.append(f"giriş dtype {dtype} (eklenti float32 yazar)")

    if not outputs:
        reasons.append("çıkış yok")
        return "UYUMSUZ", reasons

    out = outputs[0]
    shape = out["shape"]

    if out["dtype"] != "float32":
        reasons.append(f"çıkış dtype {out['dtype']} (eklenti dequantize etmez; float32 gerekir)")

    if len(shape) != 3 or shape[0] != 1:
        reasons.append(f"çıkış şekli {shape} [1,F,N] değil")
        return "UYUMSUZ", reasons

    rows, cols = shape[1], shape[2]
    end_to_end = cols < rows and cols >= 6
    classes = info.get("metadata", {}).get("classes") or 0

    if not end_to_end and classes and rows != classes + 4:
        reasons.append(f"ham çıkışta özellik sayısı {rows} != sınıf+4 ({classes + 4})")

    declared = info.get("metadata", {}).get("end2end")

    if declared is not None and bool(declared) != end_to_end:
        reasons.append(f"metadata.end2end={declared} ile çıkış şekli {shape} çelişiyor")

    if reasons:
        return "UYUMSUZ", reasons

    return ("uyumlu-uctan-uca" if end_to_end else "uyumlu-ham"), []


def same_as_reference(info):
    """Uygulamadaki mevcut modelle birebir aynı giriş/çıkış şekil ve dtype mi?"""
    try:
        return (
            info["inputs"][0]["shape"] == REFERENCE_APP_MODEL["input_shape"]
            and info["inputs"][0]["dtype"] == REFERENCE_APP_MODEL["input_dtype"]
            and info["outputs"][0]["shape"] == REFERENCE_APP_MODEL["output_shape"]
            and info["outputs"][0]["dtype"] == REFERENCE_APP_MODEL["output_dtype"]
        )
    except (KeyError, IndexError):
        return False


def litert_top_score(path, image_path):
    """ai_edge_litert ile örnek görüntüde en yüksek sınıf skoru ve xywh/koordinat aralığı.

    Ön işleme: 640 letterbox (gri 114), RGB, /255, giriş düzenine göre NCHW/NHWC.
    Çıkış: ham [1,4+nc,N] -> max(sınıf skorları); uçtan uca [1,N,6] -> max(conf)."""
    import cv2
    import numpy as np
    from ai_edge_litert.interpreter import Interpreter

    interpreter = Interpreter(model_path=path)
    interpreter.allocate_tensors()
    inp = interpreter.get_input_details()[0]
    out = interpreter.get_output_details()[0]
    shape = [int(x) for x in inp["shape"]]
    nchw = shape[1] == 3
    size = shape[2] if nchw else shape[1]

    image = cv2.imread(image_path)

    if image is None:
        raise FileNotFoundError(image_path)

    h, w = image.shape[:2]
    scale = size / max(h, w)
    nh, nw = int(round(h * scale)), int(round(w * scale))
    canvas = np.full((size, size, 3), 114, np.uint8)
    top, left = (size - nh) // 2, (size - nw) // 2
    canvas[top:top + nh, left:left + nw] = cv2.resize(image, (nw, nh))
    x = cv2.cvtColor(canvas, cv2.COLOR_BGR2RGB).astype(np.float32) / 255.0
    x = np.transpose(x, (2, 0, 1))[None] if nchw else x[None]

    if inp["dtype"].__name__ != "float32":
        raise ValueError(f"float32 olmayan giriş ({inp['dtype'].__name__}) desteklenmiyor")

    interpreter.set_tensor(inp["index"], x)
    interpreter.invoke()
    result = interpreter.get_tensor(out["index"]).astype(np.float32)
    scale_q, zero = out["quantization"]

    if scale_q:
        result = (result - zero) * scale_q

    rows, cols = result.shape[1], result.shape[2]

    if cols < rows and cols >= 6:  # uçtan uca [1,N,6]
        top_score = float(result[0, :, 4].max())
        coords = result[0, :, :4]
    else:  # ham [1,4+nc,N]
        top_score = float(result[0, 4:].max())
        coords = result[0, :4]

    return top_score, [round(float(coords.min()), 3), round(float(coords.max()), 3)]


def annotate_layouts(results, sample_image, log=print, inspector=inspect_tflite, scorer=litert_top_score):
    """Başarılı her .tflite için düzen uyumunu ve ai_edge_litert skorunu sonuçlara ekler (hata yalıtımlı)."""
    for key, info in results.items():
        if info.get("status") != "ok" or not info.get("file", "").endswith(".tflite"):
            continue

        try:
            layout = inspector(info["path"])
            verdict, reasons = check_plugin_compat(layout)
            info["layout"] = layout
            info["plugin_compat"] = verdict
            info["plugin_compat_reasons"] = reasons
            info["same_layout_as_app_model"] = same_as_reference(layout)
        except Exception as error:  # noqa: BLE001
            info["layout_error"] = f"{type(error).__name__}: {error}"[:300]
            log(f"[UYARI] {key}: tensör düzeni okunamadı: {info['layout_error']}")
            continue

        if sample_image:
            try:
                score, coord_range = scorer(info["path"], sample_image)
                info["top_score"] = round(score, 3)
                info["coord_range"] = coord_range
            except Exception as error:  # noqa: BLE001
                info["score_error"] = f"{type(error).__name__}: {error}"[:300]


def add_score_ratios(results, reference_scores):
    """Her varyantın skorunu aynı boyutun float32 .tflite (ai_edge_litert) ve float .pt skoruna böler."""
    for key, info in results.items():
        score = info.get("top_score")

        if score is None:
            continue

        size = info.get("size")
        float32 = results.get(f"yolo26{size}_float32", {}).get("top_score")
        pt = reference_scores.get(size)

        if float32:
            info["ratio_vs_float32_tflite"] = round(score / float32, 3)
        if pt:
            info["ratio_vs_float_pt"] = round(score / pt, 3)


# --------------------------------------------------------------------------- özet


def format_table(results):
    """Başarı/başarısızlık tablosu: varyant, durum, MB, plugin uyumu, skor oranı."""
    header = f"{'varyant':<22}{'durum':<9}{'MB':>8}  {'eklenti uyumu':<18}{'skor':>6}{'/fp32':>7}{'/pt':>6}  uygulama modeliyle aynı düzen"
    lines = [header, "-" * len(header)]

    for key, info in results.items():
        if info["status"] == "ok":
            ratio32 = info.get("ratio_vs_float32_tflite")
            ratio_pt = info.get("ratio_vs_float_pt")
            same = info.get("same_layout_as_app_model")
            lines.append(
                f"{key:<22}{'OK':<9}{info['mb']:>8.2f}  {info.get('plugin_compat', '-'):<18}"
                f"{(info['top_score'] if info.get('top_score') is not None else float('nan')):>6.2f}"
                f"{(ratio32 if ratio32 is not None else float('nan')):>7.2f}"
                f"{(ratio_pt if ratio_pt is not None else float('nan')):>6.2f}  "
                f"{'evet' if same else ('hayır' if same is False else '-')}"
            )
        else:
            lines.append(f"{key:<22}{'HATA':<9}{'-':>8}  {info.get('error', '?')[:70]}")

    return "\n".join(lines)


def summarize(results, log=print):
    """Başarılı ve başarısız varyantları açıkça yazdırır; (başarılı, başarısız) listeleri döner."""
    ok = [k for k, v in results.items() if v["status"] == "ok"]
    failed = [k for k, v in results.items() if v["status"] != "ok"]

    log("\n" + "=" * 100)
    log(format_table(results))
    log("-" * 100)
    log(f"BAŞARILI ({len(ok)}): " + (", ".join(ok) if ok else "-"))
    log(f"BAŞARISIZ ({len(failed)}): " + (", ".join(failed) if failed else "-"))
    for key in failed:
        log(f"  - {key}: {results[key].get('error', '?')}")

    incompatible = [k for k in ok if results[k].get("plugin_compat") == "UYUMSUZ"]

    for key in incompatible:
        log(f"  ! {key} eklentiyle UYUMSUZ: {'; '.join(results[key].get('plugin_compat_reasons', []))}")

    log("=" * 100)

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
            path, mb = move_to_final(produced, os.path.basename(produced))
            results[key] = {"status": "ok", "file": os.path.basename(path), "path": path, "mb": mb,
                            "size": size, "variant": key, "fallback": "onnx"}
            log(f"[OK]     {key:<22}{mb:8.2f} MB  (ONNX yedek)")
        except Exception as error:  # noqa: BLE001
            results[key] = {"status": "failed", "error": f"{type(error).__name__}: {error}"[:600],
                            "size": size, "variant": key, "fallback": "onnx"}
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
                raise FileNotFoundError(
                    f"onnx2tf *_float32.tflite üretmedi; klasörde: {sorted(os.listdir(folder)) if os.path.isdir(folder) else '-'}"
                )

            for extra in glob.glob(os.path.join(folder, "*_float16.tflite")):
                move_to_final(extra, f"{base}_onnx2tf_float16.tflite")

            final = os.path.join(WORK, f"{base}_onnx2tf_float32.tflite")
            shutil.copyfile(found[0], final)
            return final

        record(f"{base}_onnx2tf_float32", via_onnx2tf)


# --------------------------------------------------------------------------- referans skor


def pt_top_score(size, image_path):
    from ultralytics import YOLO

    result = YOLO(f"yolo26{size}.pt")(image_path, verbose=False, conf=0.05)[0]

    return max((float(b.conf) for b in result.boxes), default=0.0)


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

    manifest = {
        "calibration": None,
        "reference_app_model": REFERENCE_APP_MODEL,
        "environment": {
            pkg: installed_version(pkg) for pkg in
            ("ultralytics", "litert-torch", "ai-edge-litert", "ai-edge-quantizer", "numpy", "torch")
        },
        "variants": {},
        "files": {},
    }

    calib_yaml = None

    if any(v in NEEDS_CALIBRATION for v in variants):
        try:
            calib_yaml, manifest["calibration"] = build_calibration(args.calib_count, args.indoor)
        except Exception as error:  # noqa: BLE001
            print(f"[HATA] kalibrasyon kümesi hazırlanamadı: {type(error).__name__}: {error}")
            print("       statik INT8 varyantları başarısız sayılacak; w8a32 (kalibrasyonsuz) yine denenir.")

    published = {}

    def exporter(size, variant):
        return run_litert_variant(size, variant, calib_yaml, published)

    def publisher(produced, name):
        path, mb = move_to_final(produced, name)
        match = re.match(r"yolo26(\w)_(\w+)\.tflite$", name)

        if match:
            published[(match.group(1), match.group(2))] = path

        return path, mb

    # float32 önce (float16 ona bağlı)
    ordered = sorted(variants, key=lambda v: (v != "float32", variants.index(v)))
    results = run_plan(sizes, ordered, exporter, publisher)

    if not args.no_fallback:
        for size in failed_sizes(results):
            print(f"\n[YEDEK] yolo26{size}: LiteRT varyantı(ları) başarısız, ONNX yedek yolu deneniyor ...")
            try:
                onnx_fallback(size, results, try_onnx2tf=args.onnx2tf)
            except Exception as error:  # noqa: BLE001
                print(f"[HATA] ONNX yedek yolu çöktü: {type(error).__name__}: {error}")

    # Tensör düzeni + ai_edge_litert skoru (örnek görüntü)
    sample = os.path.join(WORK, "bus.jpg")
    try:
        if not os.path.exists(sample):
            urllib.request.urlretrieve(SAMPLE_URL, sample)
    except Exception as error:  # noqa: BLE001
        print(f"[UYARI] örnek görüntü indirilemedi, skor oranı atlandı: {error}")
        sample = None

    annotate_layouts(results, sample)

    reference_scores = {}
    if sample:
        for size in sizes:
            try:
                reference_scores[size] = pt_top_score(size, sample)
            except Exception as error:  # noqa: BLE001
                print(f"[UYARI] yolo26{size}.pt referans skoru ölçülemedi: {type(error).__name__}: {error}")

        add_score_ratios(results, reference_scores)

    manifest["top_score_float_pt_bus_jpg"] = {f"yolo26{s}": round(v, 3) for s, v in reference_scores.items()}
    manifest["note_old_int8_ratio"] = "eski coco8 kalibrasyonlu yolo26n INT8: 0.69 / 0.88 = 0.78"

    ok, failed = summarize(results)
    manifest["variants"] = results
    manifest["files"] = {info["file"]: info["mb"] for info in results.values() if info["status"] == "ok"}

    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "export_manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)

    archive = shutil.make_archive(OUT, "zip", OUT)
    print(f"\n[HAZIR] {archive} ({os.path.getsize(archive) / 1e6:.1f} MB) — indirin (COLAB.md adım 8).")

    if not ok:
        sys.exit("Hiçbir varyant üretilemedi; yukarıdaki hatalara bakın (COLAB.md 'Sorun giderme').")


if __name__ == "__main__":
    main()
