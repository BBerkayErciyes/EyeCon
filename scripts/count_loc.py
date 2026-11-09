#!/usr/bin/env python3
"""Gerçek kod satırı ölçümü (COCOMO için). Bağımlılıksız; Windows'ta da çalışır.

Kullanım:  python scripts/count_loc.py [--root DİZİN] [--report docs/loc_report.md]

Yöntem (kaba tahmin, araç doğruluğu iddia edilmez):
  * toplam satır   : dosyadaki tüm satırlar
  * boş olmayan    : yalnız boşluktan oluşmayan satırlar
  * SLOC           : boş olmayan satırlardan yorum-yalnız satırlar çıkarılır
  * yorum satırı   : Dart/Kotlin'de `//` (`///` dahil) ile başlayanlar ve
                     `/* ... */` blokları; Python'da `#` ile başlayanlar ve
                     satır başında başlayan üç tırnaklı (docstring) bloklar.
                     Kod ile aynı satırdaki sonek yorumlar SLOC'ta kod sayılır.
  * Dize içeriği ayrıştırılmaz.
Üretilen dosyalar hariç: *.g.dart, *.freezed.dart, app_localizations*.dart;
build/, .dart_tool/, .venv/, __pycache__/ dizinleri atlanır.
"""
from __future__ import annotations

import argparse
import sys
from dataclasses import dataclass
from pathlib import Path

SKIP_DIRS = {"build", ".dart_tool", ".venv", "venv", "__pycache__", ".git",
             "node_modules", ".gradle", ".idea"}
GENERATED_SUFFIXES = (".g.dart", ".freezed.dart")
GENERATED_PREFIXES = ("app_localizations",)

# (ad, [(dizin, uzantılar)], yorum biçimi)
CATEGORIES = [
    ("Dart lib (mobile_app/lib)", [("mobile_app/lib", (".dart",))], "c"),
    ("Dart test (mobile_app/test)", [("mobile_app/test", (".dart",))], "c"),
    ("Kotlin (mobile_app/android)", [("mobile_app/android", (".kt",))], "c"),
    ("Dart mock_esp32 (tools/mock_esp32)", [("tools/mock_esp32", (".dart",))], "c"),
    ("Python (tools/model_eval, scripts, ai_vision_models)",
     [("tools/model_eval", (".py",)), ("scripts", (".py",)),
      ("ai_vision_models", (".py",))], "py"),
]
SRS_KDSI = 10.63
TRIPLE = ('"' * 3, "'" * 3)


@dataclass
class Count:
    files: int = 0
    total: int = 0
    nonblank: int = 0
    sloc: int = 0

    def add(self, other: "Count") -> None:
        self.files += other.files
        self.total += other.total
        self.nonblank += other.nonblank
        self.sloc += other.sloc


def _tail_is_code(rest: str) -> bool:
    rest = rest.strip()
    return bool(rest) and not rest.startswith("//")


def count_text(text: str, style: str) -> Count:
    c = Count(files=1)
    in_block = False
    quote = ""
    for line in text.splitlines():
        c.total += 1
        s = line.strip()
        if not s:
            continue
        c.nonblank += 1
        if style == "c":
            if in_block:
                if "*/" in s:
                    in_block = False
                    if _tail_is_code(s.split("*/", 1)[1]):
                        c.sloc += 1
                continue
            if s.startswith("//"):
                continue
            if s.startswith("/*"):
                if "*/" not in s:
                    in_block = True
                elif _tail_is_code(s.split("*/", 1)[1]):
                    c.sloc += 1
                continue
            c.sloc += 1
        else:
            if in_block:
                if quote in s:
                    in_block = False
                continue
            if s.startswith("#"):
                continue
            opener = next((q for q in TRIPLE if s.startswith(q)), None)
            if opener is None:
                c.sloc += 1
            elif s.count(opener) < 2:
                in_block = True
                quote = opener
    return c


def is_generated(name: str) -> bool:
    return name.endswith(GENERATED_SUFFIXES) or name.startswith(GENERATED_PREFIXES)


def iter_files(base: Path, exts: tuple[str, ...]):
    if not base.is_dir():
        return
    for path in sorted(base.rglob("*")):
        if not path.is_file() or path.suffix not in exts:
            continue
        rel = path.relative_to(base).parts
        if any(part in SKIP_DIRS for part in rel[:-1]):
            continue
        if is_generated(path.name):
            continue
        yield path


def measure(root: Path) -> list[tuple[str, Count]]:
    out = []
    for name, sources, style in CATEGORIES:
        total = Count()
        for rel, exts in sources:
            for path in iter_files(root / rel, exts):
                text = path.read_text(encoding="utf-8", errors="replace")
                total.add(count_text(text, style))
        out.append((name, total))
    return out


def render(rows: list[tuple[str, Count]]) -> str:
    grand = Count()
    for _, c in rows:
        grand.add(c)
    prod = sum(c.sloc for n, c in rows if not n.startswith("Dart test"))
    app = sum(c.sloc for n, c in rows if n.startswith(("Dart lib", "Kotlin")))
    lines = [
        "# Gerçek kod satırı ölçümü",
        "",
        "Bu dosya `scripts/count_loc.py` ile üretilir (`python scripts/count_loc.py --report docs/loc_report.md`).",
        "",
        "## Sonuç",
        "",
        "| Kategori | Dosya | Toplam satır | Boş olmayan | SLOC | KDSI |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for n, c in rows:
        lines.append(f"| {n} | {c.files} | {c.total} | {c.nonblank} | {c.sloc} | {c.sloc / 1000:.2f} |")
    lines.append(f"| **Toplam** | {grand.files} | {grand.total} | {grand.nonblank} | {grand.sloc} | {grand.sloc / 1000:.2f} |")
    lines += [
        "",
        "## SRS tahmini ile karşılaştırma",
        "",
        f"SRS'teki en olası tahmin: {SRS_KDSI} KDSI.",
        "",
        "| Ölçüm | KDSI |",
        "|---|---:|",
        f"| Test dahil toplam SLOC | {grand.sloc / 1000:.2f} |",
        f"| Test hariç (üretim ve araç kodu) SLOC | {prod / 1000:.2f} |",
        f"| Yalnız Dart lib + Kotlin (uygulama) | {app / 1000:.2f} |",
        f"| SRS en olası | {SRS_KDSI:.2f} |",
        "",
        "## Yöntem",
        "",
        "- Toplam satır: dosyadaki tüm satırlar. Boş olmayan: yalnız boşluk olmayanlar.",
        "- SLOC: boş olmayan satırlardan yorum-yalnız satırlar çıkarılır. Dart/Kotlin'de `//`, `///` ve `/* */`;",
        "  Python'da `#` ve satır başındaki üç tırnaklı (docstring) bloklar yorum sayılır.",
        "  Kod ile aynı satırdaki sonek yorum kod satırı sayılır. Dize içeriği ayrıştırılmaz; kaba tahmindir.",
        "- Hariç: `*.g.dart`, `*.freezed.dart`, `app_localizations*.dart`; `build/`, `.dart_tool/`, `.venv/`,",
        "  `__pycache__/`, `.gradle/` dizinleri; docs. Gömülü yazılım (`embedded_esp32`) ve `tools/device_test` ölçülmedi.",
        "- Python kategorisi: `tools/model_eval`, `scripts`, `ai_vision_models`.",
        "",
    ]
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Gerçek kod satırı ölçümü")
    ap.add_argument("--root", default=str(Path(__file__).resolve().parent.parent))
    ap.add_argument("--report", default=None, help="Markdown rapor yolu")
    ap.add_argument("--tests", type=int, default=None,
                    help="flutter test sayısı (el ile verilir; script saymaz)")
    args = ap.parse_args(argv)
    text = render(measure(Path(args.root)))
    if args.tests is not None:
        text += (f"\n\n## Test sayısı\n\n`flutter test`: {args.tests} test "
                 "(değer komut satırından verildi; script test saymaz).")
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    print(text)
    if args.report:
        Path(args.report).write_text(text, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
