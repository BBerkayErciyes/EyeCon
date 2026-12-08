"""Host runner for hw_bench. Usage: bench.py [--port COM5] [--truth-m 1.0] "scan 0" "scan 1" ...

The runner does not reset the board; it sends `info` first to print the boot reset reason.
Commands are sent one by one; output is printed, and `read` output (S lines) is summarised.
"""
import argparse
import statistics
import sys
import time

import serial


def summarise(samples, truth_m):
    for sid in (1, 2):
        rows = [r for r in samples if r[0] == sid]
        valid = [r[1] for r in rows if r[2] == 0]
        t = [r[4] for r in rows]
        gaps = [(b - a) / 1e6 for a, b in zip(t, t[1:])]
        print(f"ToF{sid}: n={len(rows)} valid={len(valid)} invalid={len(rows) - len(valid)}")
        if valid:
            mean_m = statistics.fmean(valid) / 1000.0
            sd_m = (statistics.stdev(valid) / 1000.0) if len(valid) > 1 else 0.0
            print(f"  mean={mean_m:.4f} m  stdev={sd_m:.4f} m")
            if truth_m is not None:
                print(f"  truth={truth_m:.4f} m  error={mean_m - truth_m:+.4f} m")
        if gaps:
            print(f"  period mean={statistics.fmean(gaps):.4f} s min={min(gaps):.4f} s max={max(gaps):.4f} s")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM5")
    ap.add_argument("--truth-m", type=float, default=None)
    ap.add_argument("--quiet-s", action="store_true", help="do not echo raw S lines")
    ap.add_argument("commands", nargs="+")
    args = ap.parse_args()

    ser = serial.Serial()
    ser.port, ser.baudrate, ser.timeout = args.port, 115200, 0.2
    ser.dtr = False
    ser.rts = False
    ser.open()

    def read_until(marker, limit_s):
        end = time.time() + limit_s
        lines = []
        while time.time() < end:
            raw = ser.readline()
            if not raw:
                continue
            line = raw.decode("utf-8", "replace").rstrip()
            lines.append(line)
            if not (args.quiet_s and line.startswith("S ")):
                print(line, flush=True)
            if "HW_BENCH READY" in line and marker == "DONE":
                print("!! BOARD REBOOTED DURING RUN (reset line above)", flush=True)
                return lines, False
            if marker in line:
                return lines, True
        print(f"!! timeout waiting for {marker!r}", flush=True)
        return lines, False

    try:
        ser.write(b"info\n")
        _, ok = read_until("DONE info", 10)
        if not ok:
            sys.exit(2)
        for cmd in args.commands:
            print(f"> {cmd}", flush=True)
            ser.write((cmd + "\n").encode())
            wait = 30
            parts = cmd.split()
            if parts[0] == "read":
                wait = int(parts[1]) / 1000 + 30
            elif parts[0] in ("interf", "reflex"):
                wait = int(parts[1]) + 30
            lines, ok = read_until("DONE", wait)
            samples = []
            for ln in lines:
                if ln.startswith("S "):
                    p = ln.split()
                    samples.append((int(p[1]), int(p[2]), int(p[3]), float(p[4]), int(p[5])))
            if samples:
                summarise(samples, args.truth_m)
            if not ok:
                sys.exit(3)
    finally:
        ser.close()


if __name__ == "__main__":
    main()
