"""Host logger + summarizer for the thermal experiment (bench only).

  python thermal_log.py run <variant> <out.csv> [--port COM5]
  python thermal_log.py summary <baseline.csv> <capped.csv>

`run` resets the board, requires a cold start (boot die temp <= 40 C), logs every [stat] line
(5 s) to CSV and stops 5 minutes after streaming starts (client=1 and fps>0). It aborts at
die temp >= 80 C or after 15 s of serial silence. Credentials are never written: only
numeric fields from the [stat] line are kept, other lines are only counted.
"""
import csv
import re
import sys
import time

COLD_C = 40.0
ABORT_C = 80.0
SILENCE_S = 15
RUN_S = 300
WAIT_FOR_STREAM_S = 600

STAT = re.compile(r"\[stat\] lvl=(\d+) up=(\d+)s .*?temp=(-?[\d.]+)C client=(\d) .*?fps=(\d+) stream_stopped=(\d)")
BOOT = re.compile(r"\[boot\] .*?temp=(-?[\d.]+)C")


def run(variant, out, port):
    import serial
    s = serial.Serial(port, 115200, timeout=0.5)
    s.dtr = False
    s.rts = True
    time.sleep(0.1)
    s.rts = False
    rows, drops, boot_t = [], 0, None
    stream_t0 = None   # up= seconds when streaming started
    last_rx = time.time()
    began = time.time()
    verdict = "complete"
    while True:
        line = s.readline().decode("utf-8", "replace").strip()
        now = time.time()
        if line:
            last_rx = now
            m = BOOT.search(line)
            if m and boot_t is None:
                boot_t = float(m.group(1))
                print("boot die temp %.1f C" % boot_t, flush=True)
                if boot_t > COLD_C:
                    print("NOT COLD (> %.0f C): unplug, cool down, rerun" % COLD_C)
                    verdict = "not_cold"
                    break
            if "station left" in line:
                drops += 1
                print("link drop #%d" % drops, flush=True)
            m = STAT.search(line)
            if m:
                lvl, up, temp, client, fps, stopped = m.groups()
                temp = float(temp)
                rows.append([int(up), temp, int(lvl), int(fps), int(client), int(stopped)])
                print("up=%ss temp=%.1f lvl=%s fps=%s client=%s stopped=%s" %
                      (up, temp, lvl, fps, client, stopped), flush=True)
                if stream_t0 is None and client == "1" and int(fps) > 0:
                    stream_t0 = int(up)
                    print("streaming started at up=%ds" % stream_t0, flush=True)
                if temp >= ABORT_C:
                    print("ABORT: die temp >= %.0f C. UNPLUG THE BOARD NOW." % ABORT_C)
                    verdict = "abort_temp"
                    break
                if stream_t0 is not None and int(up) - stream_t0 >= RUN_S:
                    break
        if now - last_rx > SILENCE_S:
            print("ABORT: board unresponsive (%d s silence). UNPLUG THE BOARD." % SILENCE_S)
            verdict = "abort_silent"
            break
        if stream_t0 is None and now - began > WAIT_FOR_STREAM_S:
            print("ABORT: no stream started within %d s. UNPLUG THE BOARD." % WAIT_FOR_STREAM_S)
            verdict = "no_stream"
            break
    with open(out, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["time_s", "temp_c", "lvl", "fps", "client", "stream_stopped"])
        w.writerows(rows)
        w.writerow(["# variant=%s verdict=%s boot_temp=%s stream_start_s=%s link_drops=%d" %
                    (variant, verdict, boot_t, stream_t0, drops)])
    print("wrote %s (%d rows) verdict=%s" % (out, len(rows), verdict))


def load(path):
    rows, meta = [], {}
    for r in csv.reader(open(path)):
        if r and r[0].startswith("#"):
            meta = dict(kv.split("=", 1) for kv in r[0][2:].split())
        elif r and r[0] != "time_s":
            rows.append([float(r[0]), float(r[1]), int(r[2]), int(r[3]), int(r[4]), int(r[5])])
    return rows, meta


def summarize(paths):
    ths = [60, 65, 70, 71, 75]
    print("| variant | verdict | " + " | ".join("t>=%d C" % t for t in ths) +
          " | max C | avg fps | drops |")
    print("|---|---|" + "---|" * len(ths) + "---|---|---|")
    for p in paths:
        rows, meta = load(p)
        t0 = meta.get("stream_start_s", "None")
        t0 = None if t0 == "None" else float(t0)
        win = [r for r in rows if t0 is not None and r[0] >= t0]
        cells = []
        for t in ths:
            hit = next((r[0] - t0 for r in win if r[1] >= t), None)
            cells.append("%d s" % hit if hit is not None else "not reached")
        mx = max((r[1] for r in rows), default=float("nan"))
        avg = sum(r[3] for r in win) / len(win) if win else float("nan")
        print("| %s | %s | %s | %.0f | %.1f | %s |" %
              (meta.get("variant"), meta.get("verdict"), " | ".join(cells), mx, avg, meta.get("link_drops")))
    print("(times in seconds after streaming started; die sensor temperatureRead(), 5 s resolution)")


if __name__ == "__main__":
    if sys.argv[1] == "run":
        port = sys.argv[sys.argv.index("--port") + 1] if "--port" in sys.argv else "COM5"
        run(sys.argv[2], sys.argv[3], port)
    else:
        summarize(sys.argv[2:])
