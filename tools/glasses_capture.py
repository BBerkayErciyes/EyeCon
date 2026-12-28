"""Saves glasses camera frames to disk for offline model evaluation (PC only, no app, no firmware change).

Join the PC to the glasses' Wi-Fi, then from the repo root:

    python tools/glasses_capture.py --session s1 --location koridor

Opens the protocol v2 WebSocket (HELLO handshake, Full mode, STREAM_CONTROL) and saves about one
frame per --min-interval seconds, the JPEG bytes exactly as the glasses sent them, to
captures/<session>/<location>/frame_<timestamp>.jpg, plus manifest.csv in the same folder.
Stops by itself after --duration seconds, or earlier when the die reaches --max-die-c.
The die temperature comes from the STATUS temperature extension (docs/device_protocol_v2.md 7.11);
firmware without it leaves the column empty and the die guard cannot act (a warning is printed).
Handshake and framing code is reused from tools/device_test/v2_bench_client.py.
The manifest holds no SSID, IP or MAC. captures/ is gitignored.
"""
import argparse
import asyncio
import csv
import math
import re
import struct
import sys
import time
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "device_test"))
from v2_bench_client import (  # noqa: E402  (shared protocol code, one copy only)
    DEFAULT_URI, T_FRAME, T_MODE_SET, T_STATUS, T_STREAM_CTL, T_STREAM_STATE, Link, parse_frame)

MANIFEST_FIELDS = ["timestamp", "file", "seq", "width", "height", "jpeg_bytes", "die_c",
                   "thermal_level", "jpeg_quality"]
UNKNOWN_TEMP = -128  # 0x80 on the wire = unknown (protocol 7.11)
DEFAULT_MAX_DIE_C = 60.0


def slug(text):
    """Folder-safe label: letters, digits, dash, underscore only."""
    s = re.sub(r"[^A-Za-z0-9_-]+", "-", text.strip()).strip("-")
    if not s:
        raise ValueError("empty name")
    return s


def parse_status_temp(msg):
    """(die_c or None, thermal_level or None) from a STATUS message; None when the firmware has no extension."""
    if len(msg) < 10 or msg[0] != T_STATUS:
        return None, None
    temp = struct.unpack_from("b", msg, 8)[0]
    return (None if temp == UNKNOWN_TEMP else float(temp)), msg[9]


def should_save(now, last_saved, min_interval):
    return last_saved is None or now - last_saved >= min_interval


def stop_reason(die_c, max_die_c, elapsed, duration):
    """Why capture must end now, or None. Heat wins over the clock."""
    if die_c is not None and die_c >= max_die_c:
        return "die %.0f C >= %.0f C" % (die_c, max_die_c)
    if elapsed >= duration:
        return "duration"
    return None


def manifest_row(ts, filename, frame, die_c, level, quality):
    return {"timestamp": ts.strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3], "file": filename, "seq": frame["seq"],
            "width": frame["w"], "height": frame["h"], "jpeg_bytes": len(frame["jpeg"]),
            "die_c": "" if die_c is None else "%.0f" % die_c,
            "thermal_level": "" if level is None else level,
            "jpeg_quality": "" if quality is None else quality}


def append_manifest(path, row):
    new = not path.exists()
    with open(path, "a", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=MANIFEST_FIELDS, lineterminator="\n")
        if new:
            w.writeheader()
        w.writerow(row)


def frame_name(ts):
    return "frame_%s.jpg" % ts.strftime("%Y%m%d-%H%M%S-%f")[:-3]


async def capture(a):
    folder = Path(a.out) / slug(a.session) / slug(a.location)
    folder.mkdir(parents=True, exist_ok=True)
    manifest = folder / "manifest.csv"
    link = Link(a.uri)
    try:
        await link.open()
    except Exception as e:
        print("Bağlantı kurulamadı (%s). PC gözlüğün Wi-Fi ağına bağlı mı?" % type(e).__name__)
        return 2
    await link.handshake()
    die_c, level = None, None  # filled by the first live STATUS (every 5 s)
    quality = a.quality
    await link.ws.send(bytes([T_MODE_SET, 2]))  # Full: only mode that streams
    await asyncio.sleep(0.3)
    await link.ws.send(bytes([T_STREAM_CTL, 0, a.fps, a.quality]))
    saved, last_saved, reason, warned_no_temp = 0, None, None, False
    t0 = time.monotonic()
    print("Kayıt: %s | Ctrl+C ile dur" % folder)
    try:
        while True:
            elapsed = time.monotonic() - t0
            reason = stop_reason(die_c, a.max_die_c, elapsed, a.duration)
            if reason:
                break
            try:
                t, m = await link.get(2.0)
            except asyncio.TimeoutError:
                if elapsed > 10 and saved == 0:
                    print("\n10 sn'dir kare gelmiyor (gözlük çok sıcak olabilir veya Full moda geçmedi).")
                    reason = "no frames"
                    break
                continue
            if isinstance(m, Exception):
                reason = "bağlantı koptu (%s)" % type(m).__name__
                break
            if not m:
                continue
            if m[0] == T_STATUS:
                die_c, level = parse_status_temp(m)
                if die_c is None and not warned_no_temp:
                    warned_no_temp = True
                    print("\nUYARI: bu yazılım die sıcaklığı göndermiyor; 60 C koruması çalışmaz. "
                          "Gözlüğü elle kontrol et.")
            elif m[0] == T_STREAM_STATE:
                quality = m[3]
            elif m[0] == T_FRAME:
                f = parse_frame(m)
                now = time.monotonic()
                if f["reason"] != 1 or not f["valid"] or not should_save(now, last_saved, a.min_interval):
                    continue
                ts = datetime.now()
                name = frame_name(ts)
                (folder / name).write_bytes(f["jpeg"])  # exactly as sent
                append_manifest(manifest, manifest_row(ts, name, f, die_c, level, quality))
                saved, last_saved = saved + 1, now
                print("\r%3d kare | %3.0f / %d sn | die %s C" % (
                    saved, now - t0, a.duration, "?" if die_c is None else "%.0f" % die_c), end="", flush=True)
    except (KeyboardInterrupt, asyncio.CancelledError):  # Python 3.11+: asyncio.run turns Ctrl+C into a cancel
        reason = "kullanıcı durdurdu"
    print()
    try:
        await link.ws.send(bytes([T_STREAM_CTL, 1, a.fps, a.quality]))  # pause
        await link.ws.send(bytes([T_MODE_SET, 1]))  # back to Saver (boot default; Home has no obstacle warning)
        await asyncio.sleep(0.3)
        await link.close()
    except Exception:
        pass
    print("Bitti: %d kare, neden: %s" % (saved, reason))
    if reason and reason.startswith("die"):
        print("UYARI: gözlük ısındı. USB'yi/pili çek, soğumasını bekle; sonra devam et.")
        return 3
    return 0 if saved else 1


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--session", required=True, help="e.g. s1")
    p.add_argument("--location", required=True, help="short place label, e.g. koridor (no address)")
    p.add_argument("--min-interval", type=float, default=1.0, help="seconds between saved frames")
    p.add_argument("--duration", type=float, default=240.0, help="seconds, then stop")
    p.add_argument("--max-die-c", type=float, default=DEFAULT_MAX_DIE_C)
    p.add_argument("--fps", type=int, default=None, help="stream rate requested from the glasses (1-15)")
    p.add_argument("--quality", type=int, default=12, help="JPEG quality 0-63, lower = better (app uses 12)")
    p.add_argument("--uri", default=DEFAULT_URI)
    p.add_argument("--out", default="captures")
    a = p.parse_args(argv)
    if a.min_interval <= 0 or a.duration <= 0:
        p.error("--min-interval and --duration must be > 0")
    if a.fps is None:  # ask for a little more than needed so the interval filter always has a frame
        a.fps = max(1, min(15, math.ceil(1.0 / a.min_interval) + 1))
    return asyncio.run(capture(a))


if __name__ == "__main__":
    for s in (sys.stdout, sys.stderr):
        s.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main())
