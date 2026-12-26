"""The class names embedded in the app's YOLO26 TFLite models, with Turkish names.

Two label lists exist: the 80 COCO names (the baseline models) and the 89-name EyeCon list
(the 80 COCO names + 9 street-hazard classes, `variants/yolo26n_eyecon89_w8a32_try2.tflite`).
The order is the model's class index order. `evaluate.py` checks at runtime that each model's
embedded label list (`model.names`) equals one of the two, so a different model cannot silently
change the allowed label names. docs/photo_labeling_guide.md lists the same names (a unit test
keeps the two in sync).
"""

COCO_CLASSES = [
    ("person", "kişi"),
    ("bicycle", "bisiklet"),
    ("car", "araba"),
    ("motorcycle", "motosiklet"),
    ("airplane", "uçak"),
    ("bus", "otobüs"),
    ("train", "tren"),
    ("truck", "kamyon"),
    ("boat", "tekne"),
    ("traffic light", "trafik ışığı"),
    ("fire hydrant", "yangın musluğu"),
    ("stop sign", "dur levhası"),
    ("parking meter", "otopark sayacı"),
    ("bench", "bank"),
    ("bird", "kuş"),
    ("cat", "kedi"),
    ("dog", "köpek"),
    ("horse", "at"),
    ("sheep", "koyun"),
    ("cow", "inek"),
    ("elephant", "fil"),
    ("bear", "ayı"),
    ("zebra", "zebra"),
    ("giraffe", "zürafa"),
    ("backpack", "sırt çantası"),
    ("umbrella", "şemsiye"),
    ("handbag", "el çantası"),
    ("tie", "kravat"),
    ("suitcase", "bavul"),
    ("frisbee", "frizbi"),
    ("skis", "kayak"),
    ("snowboard", "snowboard"),
    ("sports ball", "top"),
    ("kite", "uçurtma"),
    ("baseball bat", "beyzbol sopası"),
    ("baseball glove", "beyzbol eldiveni"),
    ("skateboard", "kaykay"),
    ("surfboard", "sörf tahtası"),
    ("tennis racket", "tenis raketi"),
    ("bottle", "şişe"),
    ("wine glass", "kadeh"),
    ("cup", "fincan / bardak"),
    ("fork", "çatal"),
    ("knife", "bıçak"),
    ("spoon", "kaşık"),
    ("bowl", "kase"),
    ("banana", "muz"),
    ("apple", "elma"),
    ("sandwich", "sandviç"),
    ("orange", "portakal"),
    ("broccoli", "brokoli"),
    ("carrot", "havuç"),
    ("hot dog", "sosisli sandviç"),
    ("pizza", "pizza"),
    ("donut", "donut"),
    ("cake", "pasta"),
    ("chair", "sandalye"),
    ("couch", "kanepe"),
    ("potted plant", "saksı bitkisi"),
    ("bed", "yatak"),
    ("dining table", "yemek masası (her tür masa)"),
    ("toilet", "klozet"),
    ("tv", "televizyon"),
    ("laptop", "dizüstü bilgisayar"),
    ("mouse", "fare (bilgisayar)"),
    ("remote", "kumanda"),
    ("keyboard", "klavye"),
    ("cell phone", "cep telefonu"),
    ("microwave", "mikrodalga fırın"),
    ("oven", "fırın"),
    ("toaster", "ekmek kızartma makinesi"),
    ("sink", "lavabo / evye"),
    ("refrigerator", "buzdolabı"),
    ("book", "kitap"),
    ("clock", "saat (duvar/masa)"),
    ("vase", "vazo"),
    ("scissors", "makas"),
    ("teddy bear", "oyuncak ayı"),
    ("hair drier", "saç kurutma makinesi"),
    ("toothbrush", "diş fırçası"),
]

# Classes 80..88 of the EyeCon model (not in COCO); order = the model's class index order.
EYECON_EXTRA_CLASSES = [
    ("stairs_up", "merdiven yukarı"),
    ("stairs_down", "merdiven aşağı"),
    ("curb", "kaldırım kenarı"),
    ("pole", "direk"),
    ("sign", "tabela"),
    ("pothole", "çukur"),
    ("open_manhole", "açık rögar"),
    ("barrier_bollard", "bariyer"),
    ("trash_bin", "çöp kutusu"),
]

ALL_CLASSES = COCO_CLASSES + EYECON_EXTRA_CLASSES

COCO_NAMES = [name for name, _ in COCO_CLASSES]  # the 80 names of the baseline models
EYECON_NAMES = [name for name, _ in ALL_CLASSES]  # the 89 names of the EyeCon model

# Every name a labels.csv may use (the 89; the first 80 are COCO).
CLASS_NAMES = EYECON_NAMES
TURKISH = dict(ALL_CLASSES)


def _strip_note(text):
    """'saat (duvar/masa)' -> 'saat': text in parentheses is a note, not a name."""
    return text.split("(")[0].strip()


# Turkish word -> English class name, for "did you mean" hints (e.g. "sandalye" -> "chair").
# Alternatives are written with "/" ("fincan / bardak"); notes in parentheses are ignored.
TURKISH_TO_ENGLISH = {}
for _name, _tr in ALL_CLASSES:
    for _part in _strip_note(_tr).split("/"):
        _key = _part.strip().lower()
        if _key:
            TURKISH_TO_ENGLISH.setdefault(_key, _name)

# Common words that are not the main Turkish name above.
TURKISH_TO_ENGLISH.update(
    {
        "masa": "dining table",
        "çalışma masası": "dining table",
        "sehpa": "dining table",
        "koltuk": "couch",
        "insan": "person",
        "bitki": "potted plant",
        "çiçek": "potted plant",
        "tv": "tv",
        "bilgisayar": "laptop",
        "telefon": "cell phone",
        "çanta": "backpack",
        "valiz": "suitcase",
        "bardak": "cup",
        "fare": "mouse",
        "klozet": "toilet",
        "tuvalet": "toilet",
    }
)
