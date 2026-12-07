"""Live VL53L1X distance viewer for tof_bench (host script, not firmware).

Reads "mm=<n> status=<text> ..." lines from the serial port and rewrites a
two-line display in place. Ctrl+C exits cleanly.
"""
import argparse
import os
import re
import sys
from collections import deque

import serial

LINE_RE = re.compile(r"^mm=(\d+)\s+status=(.+?)\s+sigRate=")
BAR_WIDTH = 20
BAR_MAX_MM = 3000
VALID_STATUS = "range valid"
WINDOW = 20


def bar(mm):
    filled = max(0, min(BAR_WIDTH, round(mm / BAR_MAX_MM * BAR_WIDTH)))
    return "#" * filled + "-" * (BAR_WIDTH - filled)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM5")
    ap.add_argument("--seconds", type=float, default=0, help="stop after N s (0 = run until Ctrl+C)")
    args = ap.parse_args()

    os.system("")  # enables ANSI escape handling in Windows terminals
    recent = deque(maxlen=WINDOW)
    first = True
    import time
    start = time.time()
    try:
        with serial.Serial(args.port, 115200, timeout=0.5) as ser:
            while args.seconds <= 0 or time.time() - start < args.seconds:
                raw = ser.readline().decode("utf-8", "replace").strip()
                m = LINE_RE.match(raw)
                if not m:
                    continue
                mm, status = int(m.group(1)), m.group(2)
                if status == VALID_STATUS:
                    recent.append(mm)
                    l1 = f"  {mm:5d} mm  |  {mm / 10:6.1f} cm  |  {status}  |  {bar(mm)}"
                else:
                    l1 = f"  NO READING  |  {status}"
                if recent:
                    l2 = (f"  last {len(recent)}: min {min(recent)}  max {max(recent)}"
                          f"  avg {sum(recent) / len(recent):.0f} mm")
                else:
                    l2 = "  last 0: no valid readings yet"
                if not first:
                    sys.stdout.write("\x1b[2F")  # back to the start of the 2-line block
                sys.stdout.write(f"\x1b[2K{l1}\n\x1b[2K{l2}\n")
                sys.stdout.flush()
                first = False
    except KeyboardInterrupt:
        pass
    except serial.SerialException as e:
        print(f"Serial error: {e}", file=sys.stderr)
        return 1
    print("bye")
    return 0


if __name__ == "__main__":
    sys.exit(main())
