"""The 80 COCO class names embedded in the app's YOLO26 TFLite models, with Turkish names.

The order is the model's class index order. `evaluate.py` checks at runtime that each model's
embedded label list (`model.names`) equals this list, so a different model cannot silently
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

CLASS_NAMES = [name for name, _ in COCO_CLASSES]
TURKISH = dict(COCO_CLASSES)


def _strip_note(text):
    """'saat (duvar/masa)' -> 'saat': text in parentheses is a note, not a name."""
    return text.split("(")[0].strip()


# Turkish word -> English class name, for "did you mean" hints (e.g. "sandalye" -> "chair").
# Alternatives are written with "/" ("fincan / bardak"); notes in parentheses are ignored.
TURKISH_TO_ENGLISH = {}
for _name, _tr in COCO_CLASSES:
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
