#!/usr/bin/env python3
"""Line coverage summary from an lcov file (standard library only).

Usage (from the repository root):
    cd mobile_app && flutter test --coverage        # writes mobile_app/coverage/lcov.info
    python tools/coverage_summary.py                # prints Markdown
    python tools/coverage_summary.py --lcov mobile_app/coverage/lcov.info --out docs/coverage_tables.md

Layers are the first directory under lib/: presentation, app, application, domain, data.
"""
from __future__ import annotations

import argparse
import re
import sys
from collections import defaultdict
from pathlib import Path

LAYERS = ("presentation", "app", "application", "domain", "data")


def parse(lcov: Path) -> dict[str, tuple[int, int]]:
    """file -> (lines found, lines hit)."""
    files: dict[str, tuple[int, int]] = {}
    current: str | None = None
    found = hit = 0

    for raw in lcov.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if line.startswith("SF:"):
            current = line[3:].replace("\\", "/")
            found = hit = 0
        elif line.startswith("DA:") and current is not None:
            _, hits = line[3:].split(",")[:2]
            found += 1
            if int(hits) > 0:
                hit += 1
        elif line == "end_of_record" and current is not None:
            files[current] = (found, hit)
            current = None

    return files


def layer_of(path: str) -> str:
    match = re.search(r"(?:^|/)lib/([^/]+)/", path)

    return match.group(1) if match and match.group(1) in LAYERS else "other"


def pct(hit: int, found: int) -> str:
    return "n/a" if found == 0 else f"{100.0 * hit / found:.1f}"


def render(files: dict[str, tuple[int, int]], lowest: int = 10) -> str:
    per_layer: dict[str, list[int]] = defaultdict(lambda: [0, 0, 0])

    for path, (found, hit) in files.items():
        entry = per_layer[layer_of(path)]
        entry[0] += 1
        entry[1] += found
        entry[2] += hit

    total_found = sum(f for f, _ in files.values())
    total_hit = sum(h for _, h in files.values())
    out = ["| Katman | Dosya | Çalıştırılabilir satır | Kapsanan | Kapsam % |", "|---|---:|---:|---:|---:|"]

    for layer in (*LAYERS, "other"):
        if layer not in per_layer:
            continue
        n, found, hit = per_layer[layer]
        out.append(f"| {layer} | {n} | {found} | {hit} | {pct(hit, found)} |")

    out.append(f"| **Toplam** | {len(files)} | {total_found} | {total_hit} | **{pct(total_hit, total_found)}** |")
    out += ["", f"## En düşük kapsamlı {lowest} dosya (en az 20 satırlı)", "",
            "| Dosya | Satır | Kapsanan | Kapsam % |", "|---|---:|---:|---:|"]
    ranked = sorted(
        ((p, f, h) for p, (f, h) in files.items() if f >= 20),
        key=lambda t: (t[2] / t[1], -t[1]),
    )

    for path, found, hit in ranked[:lowest]:
        out.append(f"| `{path}` | {found} | {hit} | {pct(hit, found)} |")

    return "\n".join(out)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--lcov", default="mobile_app/coverage/lcov.info")
    ap.add_argument("--out", default=None, help="write the Markdown here as well")
    ap.add_argument("--lowest", type=int, default=10)
    args = ap.parse_args(argv)

    path = Path(args.lcov)

    if not path.exists():
        print(f"lcov file not found: {path}", file=sys.stderr)
        return 2

    text = render(parse(path), args.lowest)

    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    print(text)

    if args.out:
        Path(args.out).write_text(text + "\n", encoding="utf-8", newline="\n")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
