"""PC client for the protocol v2 SoftAP bench firmware (embedded_esp32/v2_softap_bench).

One command, run from the repo root while the PC is joined to the glasses' Wi-Fi:

    python tools/device_test/v2_bench_client.py --serial COM5

Order: HELLO handshake, 50 CAPTURE_REQUEST (VGA), 60 s stream at 10 fps, 60 s stream at 15 fps,
save one frame, WebSocket-level reconnect (HELLO renewal; NOT a Wi-Fi drop).
Writes scratch/bench_results.json, scratch/bench_results.txt and scratch/frame_01.jpg.
Results contain no SSID, IP, MAC or password. --serial only READS the board's [stat] lines
(DTR/RTS held low so opening the port does not reset the board); it is optional and fails soft.
"""
import argparse
import asyncio
import json
import math
import statistics
import struct
import threading
import time
from pathlib import Path

import websockets

T_HELLO, T_FRAME, T_STATUS, T_MODE, T_STREAM_STATE = 0x01, 0x03, 0x04, 0x05, 0x08
T_HELLO_ACK, T_CAPTURE, T_MODE_SET, T_STREAM_CTL = 0x80, 0x82, 0x84, 0x85
DEFAULT_URI = "ws://192.168.4.1:8765/ws"  # constant per protocol v2 §1; never written to results


def pct(sorted_vals, fraction):  # nearest-rank, same as the app's LatencyStats
    if not sorted_vals:
        return None
    rank = max(1, min(len(sorted_vals), math.ceil(fraction * len(sorted_vals))))
    return sorted_vals[rank - 1]


def stats(values):
    if not values:
        return None
    s = sorted(values)
    return {"n": len(s), "min": round(s[0], 2), "median": round(pct(s, 0.5), 2),
            "p95": round(pct(s, 0.95), 2), "max": round(s[-1], 2),
            "mean": round(statistics.fmean(s), 2)}


class SerialTap:
    """Reads [stat] lines (heap/psram/temp/counters) without touching DTR/RTS."""

    def __init__(self, port):
        self.lines, self.error, self._stop = [], None, False
        try:
            import serial
            self._s = serial.Serial()
            self._s.port, self._s.baudrate, self._s.timeout = port, 115200, 0.5
            self._s.dtr = False
            self._s.rts = False
            self._s.open()
            threading.Thread(target=self._run, daemon=True).start()
        except Exception as e:  # fail soft: the bench itself does not need serial
            self.error = type(e).__name__
            self._s = None

    def _run(self):
        buf = ""
        while not self._stop:
            try:
                buf += self._s.read(512).decode("utf8", "replace")
            except Exception:
                return
            while "\n" in buf:
                line, buf = buf.split("\n", 1)
                if "[stat]" in line or "[ws]" in line or "[boot]" in line or "[button]" in line:
                    self.lines.append((time.time(), line.strip()))

    def last_stat(self, since=0.0):
        for t, line in reversed(self.lines):
            if "[stat]" in line and t >= since:
                return parse_stat(line)
        return None

    def events(self):
        return [l for _, l in self.lines if "[stat]" not in l]

    def close(self):
        self._stop = True
        if self._s:
            self._s.close()


def parse_stat(line):
    out = {}
    for part in line.split("[stat]", 1)[1].split():
        if "=" in part:
            k, v = part.split("=", 1)
            out[k] = v
    return out


def parse_frame(b):
    seq, dev_ms, tl, tr, w, h, reason, flags, req = struct.unpack_from("<IIHHHHBBH", b, 1)
    jpeg = b[21:]
    return {"seq": seq, "w": w, "h": h, "reason": reason, "req": req, "jpeg": jpeg,
            "valid": jpeg[:2] == b"\xff\xd8" and jpeg[-2:] == b"\xff\xd9"}


class Link:
    """One WebSocket + a reader task that stamps every message on arrival."""

    def __init__(self, uri):
        self.uri, self.ws, self.q, self.reader = uri, None, asyncio.Queue(), None
        self.t_open = 0.0

    async def open(self):
        self.t_open = time.perf_counter()
        self.ws = await asyncio.wait_for(
            websockets.connect(self.uri, max_size=2**22, ping_interval=5, ping_timeout=15,
                               open_timeout=10), 12)
        self.q = asyncio.Queue()
        self.reader = asyncio.create_task(self._read())

    async def _read(self):
        try:
            async for m in self.ws:
                await self.q.put((time.perf_counter(), m))
        except Exception as e:
            await self.q.put((time.perf_counter(), e))

    async def get(self, timeout):
        return await asyncio.wait_for(self.q.get(), timeout)

    async def expect(self, types, timeout):
        """Next message whose type is in `types` (others are returned in `skipped`)."""
        end = time.perf_counter() + timeout
        skipped = []
        while True:
            t, m = await self.get(max(0.01, end - time.perf_counter()))
            if isinstance(m, Exception):
                raise m
            if isinstance(m, (bytes, bytearray)) and m and m[0] in types:
                return t, bytes(m), skipped
            skipped.append(m[0] if isinstance(m, (bytes, bytearray)) and m else None)

    async def handshake(self):
        t, hello, _ = await self.expect({T_HELLO}, 5)
        t_hello = (t - self.t_open) * 1000
        proto, minc, caps = hello[1], hello[2], struct.unpack_from("<H", hello, 3)[0]
        await self.ws.send(bytes([T_HELLO_ACK, 2, 2, 0]))
        t0 = time.perf_counter()
        _, mode, _ = await self.expect({T_MODE}, 3)
        t_mode = (time.perf_counter() - t0) * 1000
        got = {"mode_state": {"user": mode[1], "override": mode[2], "effective": mode[3],
                              "cause": mode[4]}}
        for typ in (T_STATUS, T_STREAM_STATE):
            try:
                _, m, _ = await self.expect({typ}, 2)
                if typ == T_STATUS:
                    got["status"] = {"battery": m[1], "flags": m[2], "rssi_dbm": struct.unpack("b", m[3:4])[0]}
                else:
                    got["stream_state"] = {"active": m[1], "fps": m[2], "quality": m[3]}
            except asyncio.TimeoutError:
                got[("status" if typ == T_STATUS else "stream_state")] = "missing"
        return {"hello_ms_after_open": round(t_hello, 1), "ack_to_mode_state_ms": round(t_mode, 1),
                "proto": proto, "min_compat": minc, "caps": caps,
                "firmware": hello[5:].decode("utf8", "replace"), **got}

    async def close(self):
        if self.reader:
            self.reader.cancel()
        if self.ws:
            await self.ws.close()


async def capture_test(link, count):
    lat, sizes, bad, timeouts, mism = [], [], 0, 0, 0
    last = None
    for rid in range(1, count + 1):
        t0 = time.perf_counter()
        await link.ws.send(struct.pack("<BBH", T_CAPTURE, 1, rid))
        try:
            while True:
                t, m, _ = await link.expect({T_FRAME}, 5)
                f = parse_frame(m)
                if f["reason"] == 2 and f["req"] == rid:
                    break
                mism += 1
        except asyncio.TimeoutError:
            timeouts += 1
            continue
        lat.append((t - t0) * 1000)
        sizes.append(len(f["jpeg"]))
        if not f["valid"] or (f["w"], f["h"]) != (640, 480):
            bad += 1
        last = f
        await asyncio.sleep(0.1)
    over2 = sum(1 for x in lat if x > 2000)
    return ({"requests": count, "ok": len(lat), "timeouts_5s": timeouts, "over_2s": over2,
             "id_mismatch_frames": mism, "invalid_jpeg_or_size": bad,
             "latency_ms": stats(lat), "jpeg_bytes": stats(sizes)}, last)


async def stream_test(link, fps, seconds):
    await link.ws.send(bytes([T_MODE_SET, 2]))
    await link.expect({T_MODE}, 3)
    await link.ws.send(bytes([T_STREAM_CTL, 0, fps, 12]))
    _, ss, _ = await link.expect({T_STREAM_STATE}, 3)
    echo = {"active": ss[1], "fps": ss[2], "quality": ss[3]}
    while not link.q.empty():  # drop leftovers before timing
        link.q.get_nowait()
    times, seqs, sizes, rssi, dropped = [], [], [], [], []
    bad = 0
    end = time.perf_counter() + seconds
    t_start = time.perf_counter()
    while time.perf_counter() < end:
        try:
            t, m = await link.get(max(0.05, end - time.perf_counter()))
        except asyncio.TimeoutError:
            break
        if isinstance(m, Exception):
            return {"error": type(m).__name__, "echo": echo}
        if m[0] == T_FRAME:
            f = parse_frame(m)
            if f["reason"] != 1:
                continue
            times.append(t)
            seqs.append(f["seq"])
            sizes.append(len(f["jpeg"]))
            bad += 0 if f["valid"] else 1
        elif m[0] == T_STATUS:
            rssi.append(struct.unpack("b", m[3:4])[0])
            dropped.append(struct.unpack_from("<H", m, 6)[0])
    await link.ws.send(bytes([T_STREAM_CTL, 1, fps, 12]))  # pause between runs
    await asyncio.sleep(0.5)
    span = (times[-1] - times[0]) if len(times) > 1 else 0
    gaps = [(b - a) * 1000 for a, b in zip(times, times[1:])]
    period = 1000.0 / fps
    seq_lost = (seqs[-1] - seqs[0] + 1 - len(seqs)) if seqs else None
    return {"requested_fps": fps, "seconds": seconds, "echo_stream_state": echo,
            "frames_received": len(times), "expected_frames": fps * seconds,
            "received_fps": round((len(times) - 1) / span, 2) if span else None,
            "seq_gap_lost": seq_lost, "invalid_jpeg": bad,
            "interval_ms": stats(gaps), "interval_ideal_ms": round(period, 1),
            "interval_stdev_ms": round(statistics.pstdev(gaps), 2) if len(gaps) > 1 else None,
            "interval_max_dev_ms": round(max(abs(g - period) for g in gaps), 1) if gaps else None,
            "jpeg_bytes_mean": round(statistics.fmean(sizes)) if sizes else None,
            "jpeg_bytes_max": max(sizes) if sizes else None,
            "status_rssi_dbm": stats(rssi), "status_frames_dropped_last": dropped[-1] if dropped else None,
            "elapsed_s": round(time.perf_counter() - t_start, 1)}


async def main(a):
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    res = {"started": time.strftime("%Y-%m-%d %H:%M:%S"), "conditions": "antenna on, no ToF/motors, PC client"}
    tap = SerialTap(a.serial) if a.serial else None
    if tap:
        res["serial"] = "ok" if not tap.error else "unavailable: " + tap.error
        t_ser = time.time()
        for _ in range(130):  # wait up to ~13 s for one [stat] line
            if tap.last_stat(t_ser):
                break
            await asyncio.sleep(0.1)
        res["board_start"] = tap.last_stat(t_ser) or "not seen"
    link = Link(a.uri)
    try:
        await link.open()
    except Exception as e:
        print("Baglanti kurulamadi (%s). PC EyeCon agina bagli mi?" % type(e).__name__)
        res["error"] = "connect failed: " + type(e).__name__
        finish(out, res, tap)
        return
    print("1/5 HELLO ..."); res["hello"] = await link.handshake()
    print("2/5 %d CAPTURE_REQUEST ..." % a.captures)
    res["capture"], frame = await capture_test(link, a.captures)
    if frame:
        (out / "frame_01.jpg").write_bytes(frame["jpeg"])
        res["frame_saved"] = {"file": "frame_01.jpg", "w": frame["w"], "h": frame["h"], "bytes": len(frame["jpeg"])}
    print("3/5 stream 10 fps ..."); res["stream_10fps"] = await stream_test(link, 10, a.seconds)
    print("4/5 stream 15 fps ..."); res["stream_15fps"] = await stream_test(link, 15, a.seconds)
    await link.ws.send(bytes([T_MODE_SET, 0]))  # back to Home
    await asyncio.sleep(0.3)
    print("5/5 WebSocket reconnect (HELLO renewal, not a Wi-Fi drop) ...")
    await link.close()
    await asyncio.sleep(1.0)
    link2 = Link(a.uri)
    try:
        await link2.open()
        res["ws_reconnect"] = await link2.handshake()
        await link2.close()
    except Exception as e:
        res["ws_reconnect"] = {"error": type(e).__name__}
    if tap:
        t_ser = time.time()
        for _ in range(130):
            if tap.last_stat(t_ser):
                break
            await asyncio.sleep(0.1)
        res["board_end"] = tap.last_stat(t_ser) or "not seen"
    finish(out, res, tap)


def finish(out, res, tap):
    if tap:
        res["board_events"] = tap.events()[-40:]
        tap.close()
    res["finished"] = time.strftime("%Y-%m-%d %H:%M:%S")
    (out / "bench_results.json").write_text(json.dumps(res, indent=2, ensure_ascii=False), "utf8")
    (out / "bench_results.txt").write_text(summary(res), "utf8")
    print(summary(res))
    print("Kaydedildi: %s" % (out / "bench_results.json"))


def summary(r):
    L = ["v2 SoftAP bench, PC istemci sonucu (%s)" % r.get("started", "")]
    if "error" in r:
        return "\n".join(L + [r["error"]])
    h = r["hello"]
    L.append("HELLO: %s ms after open, proto=%s min=%s caps=0x%02X fw=%s, ack->MODE_STATE %s ms"
             % (h["hello_ms_after_open"], h["proto"], h["min_compat"], h["caps"], h["firmware"], h["ack_to_mode_state_ms"]))
    c = r["capture"]
    L.append("CAPTURE VGA q12 x%d: ok=%d timeouts=%d over2s=%d idMismatch=%d invalid=%d"
             % (c["requests"], c["ok"], c["timeouts_5s"], c["over_2s"], c["id_mismatch_frames"], c["invalid_jpeg_or_size"]))
    L.append("  latency ms: %s" % c["latency_ms"])
    L.append("  jpeg bytes: %s" % c["jpeg_bytes"])
    for k in ("stream_10fps", "stream_15fps"):
        s = r[k]
        L.append("%s: %s" % (k, json.dumps(s, ensure_ascii=False)))
    L.append("ws_reconnect: %s" % json.dumps(r.get("ws_reconnect"), ensure_ascii=False))
    for k in ("board_start", "board_end"):
        if k in r:
            L.append("%s: %s" % (k, r[k]))
    if r.get("board_events"):
        L.append("board events (last):")
        L += ["  " + e for e in r["board_events"]]
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--uri", default=DEFAULT_URI)
    p.add_argument("--serial", default=None, help="COM port to read [stat] lines from (optional)")
    p.add_argument("--out", default="scratch")
    p.add_argument("--captures", type=int, default=50)
    p.add_argument("--seconds", type=int, default=60)
    asyncio.run(main(p.parse_args()))
