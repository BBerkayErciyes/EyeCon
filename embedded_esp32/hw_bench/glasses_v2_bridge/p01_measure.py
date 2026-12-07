"""P-01 latency measurement host script (needs the glasses_v2_bridge_p01 firmware).

run    paces card sweeps with beeps, reads the trace after every sweep and appends raw CSV rows.
       High beep: move the card into the beam. Low beep: take it out.
report turns the raw CSV files into a Markdown summary. All exclusion rules live in reasons().

Latencies are firmware timestamps (micros()), not a physical end-to-end measurement:
  a      = PWM write - sample available to the firmware
  total  = PWM write - last "not ready" poll before the PREVIOUS sample, + 33 ms timing budget
  cons   = the same from the last sample that saw CLEAR space (equal to total for a valid trial)
Motor spin-up time is not included.
"""
import argparse
import csv
import math
import os
import re
import sys
import time
from datetime import datetime

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "docs", "measurements"))

BUDGET_US = 33000
OFF_MM = 2500  # the reflex release distance: beyond it the sample saw clear space
DISTANCE_TOLERANCE = 0.15
MIN_STREAM_FPS = 8.0  # condition iii asks for 10 fps
TARGET_MS = 200.0
SENSORS = {0: ("A", "right"), 1: ("B", "left")}
CONDITIONS = {
    "iii": "phone connected, Full mode, 10 fps stream",
    "i": "AP up, no client",
    "ii": "phone connected, no stream",
}
FAULTS = {1: "i2c_error", 2: "power_loss", 3: "power_back", 4: "stall_guard", 5: "thermal_trip"}
F_STARTED, F_HAPTIC, F_MOTOR_ON, F_FAULT_PREV, F_FAULT_CLEAR = 1, 2, 4, 8, 16

TRIAL_FIELDS = [
    "run", "condition", "mark_m", "kind", "sweep", "sensor", "side", "started", "mm",
    "prev_status", "prev_mm", "duty", "motor_was_on", "haptic_active", "fault_in_slot",
    "fault_in_window", "a_us", "total_us", "cons_us", "period_us", "extra_events",
    "die_c", "level", "client", "stream_fps",
]
FAULT_FIELDS = ["run", "condition", "mark_m", "kind", "sweep", "fault", "sensor", "t_us"]


def diff_us(later, earlier):
    return (later - earlier) & 0xFFFFFFFF


# ----- classification and statistics ---------------------------------------------------------

def reasons(row):
    """Why a trial is not a valid latency trial. Empty list = valid. Fixed before measuring."""
    out = []
    if row["started"] != "1":
        out.append("no_start")
    if row["fault_in_slot"] == "1" or row["fault_in_window"] == "1":
        out.append("fault")
    if row["started"] == "1":
        if row["motor_was_on"] == "1":
            out.append("motor_not_off")
        status, prev = row["prev_status"], row["prev_mm"]
        if not (status == "1" or (status == "0" and int(prev) > OFF_MM)):
            out.append("prev_not_clear")
        mark_mm = float(row["mark_m"]) * 1000
        if abs(int(row["mm"]) - mark_mm) > DISTANCE_TOLERANCE * mark_mm:
            out.append("distance_off")
    fps, client, level = float(row["stream_fps"]), row["client"], row["level"]
    cond = row["condition"]
    if cond == "iii" and not (client == "1" and level == "0" and fps >= MIN_STREAM_FPS):
        out.append("load_or_thermal")
    if cond == "ii" and not (client == "1" and fps < 0.5):
        out.append("load_or_thermal")
    if cond == "i" and client != "0":
        out.append("load_or_thermal")
    return out


def p95(values):
    """Nearest-rank 95th percentile."""
    s = sorted(values)
    return s[max(0, math.ceil(0.95 * len(s)) - 1)]


def stats(values):
    s = sorted(values)
    n = len(s)
    median = s[n // 2] if n % 2 else (s[n // 2 - 1] + s[n // 2]) / 2
    return {"n": n, "min": s[0], "mean": sum(s) / n, "median": median, "p95": p95(s), "max": s[-1]}


def ms(rows, field):
    return [int(r[field]) / 1000 for r in rows if r[field] != ""]


# ----- serial --------------------------------------------------------------------------------

class Board:
    def __init__(self, ser, log):
        self.ser, self.log, self.buf = ser, log, b""
        self.next_index = 0

    def lines(self, until, timeout=3.0):
        """Reads lines until one starts with `until`; returns all of them."""
        out, end = [], time.time() + timeout
        while time.time() < end:
            self.buf += self.ser.read(max(1, self.ser.in_waiting))
            while b"\n" in self.buf:
                raw, self.buf = self.buf.split(b"\n", 1)
                text = raw.decode("utf-8", "replace").strip()
                text = re.sub(r"(?i)(pass(word)?\s*[=:]\s*)\S+", r"\1***", text)  # never log secrets
                self.log.write(text + "\n")
                out.append(text)
                if text.startswith(until):
                    return out
        raise TimeoutError(f"no {until!r} reply from the board (is the P01 firmware flashed?)")

    def status(self):
        self.ser.write(b"p01 st\n")
        f = self.lines("P01S,")[-1].split(",")
        return {"head": int(f[1]), "now_us": int(f[2]), "client": int(f[3]), "mode": int(f[4]),
                "level": int(f[5]), "stream": int(f[6]), "die_c": int(f[7]) / 10, "up": int(f[8])}

    def dump(self):
        """Returns (events, faults) written since the last call."""
        self.ser.write(f"p01 dump {self.next_index}\n".encode())
        events, faults = [], []
        for line in self.lines("P01D,"):
            f = line.split(",")
            if f[0] == "P01E" and len(f) == 15:
                v = [int(x) for x in f[1:]]
                events.append(dict(zip(
                    ["index", "sensor", "prev_status", "prev_mm", "mm", "duty", "flags",
                     "prev_not_ready", "prev_sample", "clear_not_ready", "sample", "pwm",
                     "die10", "level"], v)))
            elif f[0] == "P01F" and len(f) == 5:
                faults.append({"index": int(f[1]), "fault": int(f[2]), "sensor": int(f[3]), "t_us": int(f[4])})
            elif f[0] == "P01L":
                print(f"  UYARI: {f[1]} kayıt buffer'dan taştı", flush=True)
                faults.append({"index": -1, "fault": 0, "sensor": 255, "t_us": 0})
            elif f[0] == "P01D":
                self.next_index = int(f[1])
        return events, faults


def make_rows(meta, sweep, events, faults, before, after):
    seconds = diff_us(after["now_us"], before["now_us"]) / 1e6
    fps = (after["stream"] - before["stream"]) / seconds if seconds > 0 else 0.0
    rows = []
    for sensor, (letter, side) in SENSORS.items():
        mine = [e for e in events if e["sensor"] == sensor]
        row = {k: "" for k in TRIAL_FIELDS}
        row.update(meta, sweep=sweep, sensor=letter, side=side, started="0",
                   fault_in_slot="1" if faults else "0", fault_in_window="0", motor_was_on="0",
                   haptic_active="0", extra_events=max(0, len(mine) - 1), die_c=after["die_c"],
                   level=after["level"], client=after["client"], stream_fps=f"{fps:.1f}")
        if mine:
            e = mine[0]  # the first start after the card came in
            flags = e["flags"]
            row.update(
                started="1" if flags & F_STARTED else "0", mm=e["mm"], prev_status=e["prev_status"],
                prev_mm=e["prev_mm"], duty=e["duty"], level=e["level"],
                motor_was_on="1" if flags & F_MOTOR_ON else "0",
                haptic_active="1" if flags & F_HAPTIC else "0",
                fault_in_window="1" if flags & (F_FAULT_PREV | F_FAULT_CLEAR) else "0",
                a_us=diff_us(e["pwm"], e["sample"]),
                total_us=diff_us(e["pwm"], e["prev_not_ready"]) + BUDGET_US if e["prev_not_ready"] else "",
                cons_us=diff_us(e["pwm"], e["clear_not_ready"]) + BUDGET_US if e["clear_not_ready"] else "",
                period_us=diff_us(e["sample"], e["prev_sample"]) if e["prev_sample"] else "")
        rows.append({k: str(row[k]) for k in TRIAL_FIELDS})
    return rows


def append(path, fields, rows):
    new = not os.path.exists(path)
    with open(path, "a", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, lineterminator="\n")
        if new:
            w.writeheader()
        w.writerows(rows)


def read(path):
    if not os.path.exists(path):
        return []
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def beep(freq):
    try:
        import winsound
        winsound.Beep(freq, 180)
    except Exception:  # no sound device: the printed line still paces
        print("\a", end="")


def valid_counts(rows, condition, mark, kind):
    return {letter: sum(1 for r in rows if r["condition"] == condition and r["mark_m"] == mark
                        and r["kind"] == kind and r["sensor"] == letter and not reasons(r))
            for letter, _ in SENSORS.values()}


def run(args, ser=None, sleep=time.sleep):
    os.makedirs(args.out, exist_ok=True)
    trials = os.path.join(args.out, "p01_trials.csv")
    fault_file = os.path.join(args.out, "p01_faults.csv")
    if ser is None:
        import serial
        ser = serial.Serial()
        ser.port, ser.baudrate, ser.timeout = args.port, 115200, 0.2
        ser.dtr = ser.rts = False  # do not reset the board
        ser.open()
    meta = {"run": datetime.now().strftime("%Y%m%d-%H%M%S"), "condition": args.condition,
            "mark_m": f"{args.mark:.2f}", "kind": args.kind}
    with open(args.log, "a", encoding="utf-8") as log:
        board = Board(ser, log)
        st = board.status()
        board.next_index = st["head"]
        problems = []
        if not st["up"]:
            problems.append("ToF sensörleri kapalı (switch UP mı?)")
        if st["die_c"] >= args.max_temp:
            problems.append(f"kart {st['die_c']:.1f} C: soğutmak gerek")
        if args.condition == "i" and st["client"]:
            problems.append("telefon hâlâ bağlı")
        if args.condition == "ii" and (not st["client"] or st["mode"] == 2):
            problems.append("telefon bağlı ve Full dışı modda olmalı")
        if args.condition == "iii" and (not st["client"] or st["mode"] != 2 or st["level"] != 0):
            problems.append(f"telefon bağlı, Full mod ve NORMAL sıcaklık olmalı (level={st['level']})")
        if problems:
            print("BAŞLAMADI: " + "; ".join(problems), flush=True)
            return 2
        print(f"{CONDITIONS[args.condition]} | işaret {args.mark:.2f} m | {args.kind} | die {st['die_c']:.1f} C",
              flush=True)
        for left in (5, 4, 3, 2, 1):
            print(f"  {left}...", flush=True)
            sleep(1)
        sweep = 0
        while sweep < args.sweeps:
            sweep += 1
            before = board.status()
            beep(1400)
            sleep(args.hold)
            beep(700)
            sleep(args.gap)
            events, faults = board.dump()
            after = board.status()
            rows = make_rows(meta, sweep, events, faults, before, after)
            append(trials, TRIAL_FIELDS, rows)
            append(fault_file, FAULT_FIELDS, [
                {**meta, "sweep": sweep, "fault": FAULTS.get(x["fault"], "buffer_overflow"),
                 "sensor": SENSORS.get(x["sensor"], ("-",))[0], "t_us": x["t_us"]} for x in faults])
            done = valid_counts(read(trials), meta["condition"], meta["mark_m"], meta["kind"])
            parts = []
            for r in rows:
                why = reasons(r)
                value = f"{int(r['total_us']) / 1000:.0f} ms {r['mm']} mm" if r["total_us"] else "-"
                parts.append(f"{r['sensor']}: {value} {'OK' if not why else '/'.join(why)}")
            print(f"#{sweep:3d} {' | '.join(parts)} | geçerli A={done['A']} B={done['B']} "
                  f"| {after['die_c']:.0f} C {rows[0]['stream_fps']} fps", flush=True)
            if after["die_c"] >= args.max_temp:
                print(f"DUR: die {after['die_c']:.1f} C >= {args.max_temp} C. USB'yi çek, 5 dk soğut.", flush=True)
                return 3
            if args.target and min(done.values()) >= args.target:
                print(f"TAMAM: iki sensörde de {args.target} geçerli deneme.", flush=True)
                break
    return 0


# ----- report --------------------------------------------------------------------------------

def table(header, rows):
    out = ["| " + " | ".join(header) + " |", "|" + "---|" * len(header)]
    out += ["| " + " | ".join(str(c) for c in r) + " |" for r in rows]
    return "\n".join(out)


def cells(rows):
    return sorted({(r["condition"], r["mark_m"], r["sensor"]) for r in rows},
                  key=lambda c: (list(CONDITIONS).index(c[0]), float(c[1]), c[2]))


def side_of(letter):
    return dict(SENSORS.values())[letter]


def report(args):
    rows = read(os.path.join(args.out, "p01_trials.csv"))
    faults = read(os.path.join(args.out, "p01_faults.csv"))
    main_rows = [r for r in rows if r["kind"] == "main"]
    latency, unfiltered, excluded, accuracy = [], [], [], []
    for cond, mark, letter in cells(main_rows):
        cell = [r for r in main_rows if (r["condition"], r["mark_m"], r["sensor"]) == (cond, mark, letter)]
        label = [cond, mark, f"{letter} ({side_of(letter)})"]
        good = [r for r in cell if not reasons(r)]
        if good:
            total, a = stats(ms(good, "total_us")), stats(ms(good, "a_us"))
            verdict = "n < 50" if total["n"] < 50 else ("PASS" if total["p95"] <= TARGET_MS else "FAIL")
            latency.append(label + [total["n"], f"{a['median']:.1f}", f"{a['p95']:.1f}",
                                    f"{total['min']:.1f}", f"{total['mean']:.1f}", f"{total['median']:.1f}",
                                    f"**{total['p95']:.1f}**", f"{total['max']:.1f}", verdict])
        else:
            latency.append(label + [0] + ["-"] * 7 + ["no valid trial"])
        started = [r for r in cell if r["started"] == "1"]
        cons = ms(started, "cons_us")
        unfiltered.append(label + [len(cell), len(started),
                                   f"{p95(ms(started, 'total_us')):.1f}" if ms(started, "total_us") else "-",
                                   f"{p95(cons):.1f}" if cons else "-",
                                   f"{max(cons):.1f}" if cons else "-"])
        count = lambda why: sum(1 for r in cell if why in reasons(r))
        excluded.append(label + [len(cell) - len(good)] + [count(w) for w in (
            "no_start", "fault", "motor_not_off", "prev_not_clear", "distance_off", "load_or_thermal")])
    for mark, letter in sorted({(r["mark_m"], r["sensor"]) for r in main_rows},
                               key=lambda c: (float(c[0]), c[1])):
        d = [int(r["mm"]) - float(mark) * 1000 for r in main_rows
             if r["mark_m"] == mark and r["sensor"] == letter and r["started"] == "1"]
        if d:
            accuracy.append([mark, f"{letter} ({side_of(letter)})", len(d), f"{sum(d) / len(d):+.0f}",
                             f"{sum(abs(x) for x in d) / len(d):.0f}", f"{max(abs(x) for x in d):.0f}"])

    parts = ["# P-01 obstacle warning latency: results", "",
             "Generated by `embedded_esp32/hw_bench/glasses_v2_bridge/p01_measure.py report` from "
             "`p01_trials.csv` and `p01_faults.csv`. Firmware timestamps, not a physical end-to-end "
             "measurement; motor spin-up is not included.", "",
             "## Latency of valid trials (ms, target p95 <= 200)", "",
             "`a` = sample available -> PWM write. `total` = worst-case bound including the sensor delay.", "",
             table(["load", "mark m", "sensor", "n", "a median", "a p95", "total min", "mean", "median",
                    "p95", "max", "verdict"], latency), "",
             "## Unfiltered (every trial where the motor started, nothing excluded)", "",
             "`cons` measures from the last sample that saw clear space.", "",
             table(["load", "mark m", "sensor", "sweeps", "started", "p95 total", "p95 cons", "max cons"],
                   unfiltered), "",
             "## Excluded trials (one trial can have several reasons)", "",
             table(["load", "mark m", "sensor", "excluded", "no start", "fault", "motor not off",
                    "previous not clear", "distance off > 15 %", "load or thermal"], excluded), "",
             "## Distance at the crossing sample vs tape mark (mm, every started trial)", "",
             "The crossing sample can see the card only partly, so this is not a static accuracy test.", "",
             table(["mark m", "sensor", "n", "mean signed", "mean abs", "max abs"], accuracy), ""]

    for kind, title in (("detect", "## Detection rate at exactly 2.00 m (supplementary, not a latency result)"),
                        ("pilot", "## Pilot (not part of the results)")):
        sub = [r for r in rows if r["kind"] == kind]
        if not sub:
            continue
        out = []
        for cond, mark, letter in cells(sub):
            cell = [r for r in sub if (r["condition"], r["mark_m"], r["sensor"]) == (cond, mark, letter)]
            hit = sum(1 for r in cell if r["started"] == "1")
            out.append([cond, mark, f"{letter} ({side_of(letter)})", len(cell), hit, f"{100 * hit / len(cell):.0f} %"])
        parts += [title, "", table(["load", "mark m", "sensor", "sweeps", "motor started", "rate"], out), ""]

    kinds = {}
    for f in faults:
        kinds[f["fault"]] = kinds.get(f["fault"], 0) + 1
    hit = [r for r in rows if "fault" in reasons(r)]
    parts += ["## Availability (faults seen during the runs)", "",
              f"Sensor trials with an I2C error or recovery in the window: {len(hit)} of {len(rows)}.", "",
              table(["fault", "count"], sorted(kinds.items())) if kinds else "No fault record in these runs.", ""]
    path = os.path.join(args.out, "p01_summary.md")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(parts))
    print(path)
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run")
    r.add_argument("--condition", choices=list(CONDITIONS), required=True)
    r.add_argument("--mark", type=float, required=True, help="tape distance in metres")
    r.add_argument("--kind", choices=["pilot", "main", "detect"], default="main")
    r.add_argument("--sweeps", type=int, default=80, help="upper limit of sweeps in this window")
    r.add_argument("--target", type=int, default=50, help="stop at N valid trials per sensor (0 = off)")
    r.add_argument("--hold", type=float, default=1.5)
    r.add_argument("--gap", type=float, default=2.0)
    r.add_argument("--max-temp", type=float, default=62.0)
    r.add_argument("--port", default="COM5")
    r.add_argument("--out", default=OUT_DIR)
    r.add_argument("--log", default=os.path.join(os.environ.get("TEMP", "."), "p01_serial.log"))
    p = sub.add_parser("report")
    p.add_argument("--out", default=OUT_DIR)
    args = ap.parse_args(argv)
    if args.cmd == "run":
        if args.kind != "main":
            args.target = 0
        return run(args)
    return report(args)


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main())
