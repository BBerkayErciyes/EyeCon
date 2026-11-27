"""Focal-length calibration for the image-based distance estimate (glasses camera).

Two steps, run from the repo root. Nothing here invents a value: the focal length
comes only from your own measurements (docs/distance_calibration.md).

1. capture - PC joined to the glasses' Wi-Fi. For each distance the script asks you
   to place the object, then sends one CAPTURE_REQUEST (VGA 640x480) and saves the JPEG:

       python tools/device_test/calibrate_distance.py capture --distances 0.5 1 1.5 2 3

   Frames go to scratch/distance_calib/ (git-ignored local output).

2. compute - open each saved JPEG in an image viewer and read the object's height in
   pixels (top edge to bottom edge). Then:

       python tools/device_test/calibrate_distance.py compute --real-height-m 0.25 \\
           --measure 0.5=270 1=135 1.5=90 2=68 3=45

   f_px = h_px * D / H for each pair, then the median; f_norm = f_px / image height.
   Put f_norm into ImageDistanceEstimator.glassesFocalNorm
   (mobile_app/lib/domain/services/image_distance_estimator.dart).

Results contain no SSID, IP, MAC or password.
"""
import argparse
import asyncio
import statistics
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

DEFAULT_URI = "ws://192.168.4.1:8765/ws"  # constant per protocol v2 §1
IMAGE_HEIGHT_PX = 480  # VGA, the size CAPTURE_REQUEST res=1 returns


def focal_from_measurements(real_height_m, measures, image_height_px=IMAGE_HEIGHT_PX):
    """measures: list of (distance_m, object_height_px). Returns per-pair and median values."""
    if real_height_m <= 0 or not measures:
        raise ValueError("need a positive real height and at least one measurement")
    rows = []
    for distance_m, h_px in measures:
        if distance_m <= 0 or h_px <= 0:
            raise ValueError("distances and pixel heights must be positive")
        f_px = h_px * distance_m / real_height_m
        rows.append({"distance_m": distance_m, "h_px": h_px, "f_px": f_px,
                     "f_norm": f_px / image_height_px})
    median_px = statistics.median(r["f_px"] for r in rows)
    return {"rows": rows, "f_px_median": median_px, "f_norm_median": median_px / image_height_px}


def parse_measure(text):
    distance, _, height = text.partition("=")
    return float(distance), float(height)


async def capture(args):
    import v2_bench_client as bench  # same folder; needs `pip install websockets`

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    link = bench.Link(args.uri)
    try:
        await link.open()
    except Exception as e:
        print("Baglanti kurulamadi (%s). PC EyeCon agina bagli mi?" % type(e).__name__)
        return 1
    await link.handshake()
    for n, distance in enumerate(args.distances, 1):
        input("Nesneyi kameradan %s m uzaga koy, sabit tut, Enter'a bas... " % distance)
        await link.ws.send(struct.pack("<BBH", bench.T_CAPTURE, 1, n))
        try:
            while True:
                _, m, _ = await link.expect({bench.T_FRAME}, 5)
                frame = bench.parse_frame(m)
                if frame["reason"] == 2 and frame["req"] == n:
                    break
        except asyncio.TimeoutError:
            print("  kare gelmedi (zaman asimi), bu mesafeyi tekrar dene")
            continue
        name = out / ("d_%sm.jpg" % str(distance).replace(".", "_"))
        name.write_bytes(frame["jpeg"])
        print("  kaydedildi: %s (%dx%d, gecerli JPEG: %s)" % (name, frame["w"], frame["h"], frame["valid"]))
    await link.close()
    return 0


def compute(args):
    measures = [parse_measure(m) for m in args.measure]
    result = focal_from_measurements(args.real_height_m, measures, args.image_height_px)
    for r in result["rows"]:
        print("D=%.2f m  h=%.0f px  f=%.1f px  f_norm=%.3f" % (r["distance_m"], r["h_px"], r["f_px"], r["f_norm"]))
    print("median f = %.1f px  ->  f_norm = %.3f (image height %d px)"
          % (result["f_px_median"], result["f_norm_median"], args.image_height_px))
    spread = max(r["f_norm"] for r in result["rows"]) - min(r["f_norm"] for r in result["rows"])
    print("spread between pairs: %.3f (large spread = re-measure; do not trust one pair)" % spread)
    return 0


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("capture")
    c.add_argument("--uri", default=DEFAULT_URI)
    c.add_argument("--out", default="scratch/distance_calib")
    c.add_argument("--distances", nargs="+", default=["0.5", "1", "1.5", "2", "3"])
    k = sub.add_parser("compute")
    k.add_argument("--real-height-m", type=float, required=True)
    k.add_argument("--measure", nargs="+", required=True, help="distance_m=object_height_px, e.g. 1=135")
    k.add_argument("--image-height-px", type=int, default=IMAGE_HEIGHT_PX)
    args = p.parse_args()
    if args.cmd == "capture":
        return asyncio.run(capture(args))
    return compute(args)


if __name__ == "__main__":
    raise SystemExit(main())
