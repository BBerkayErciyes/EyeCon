"""Live distance window for tof_motor_simple (host script, not firmware).

Reads "A=1.234 B=0.870" lines ("--" = invalid reading) from the serial port and shows
ToF A and ToF B side by side. Only one program can hold the port: close any serial
monitor first. Opening the port does not reset the board.

Usage: tof_ui.py [--port COM5] [--seconds N]   (N > 0 closes the window after N s)
"""
import argparse
import queue
import re
import threading
import time
import tkinter as tk

import serial

# "A=0.870 80 B=1.700 50" (meters, duty percent); the duty numbers are optional so the
# older "A=0.870 B=1.700" format still parses.
LINE_RE = re.compile(
    r"^A=(--|-?\d+\.\d+)(?:\s+(\d+))?\s+B=(--|-?\d+\.\d+)(?:\s+(\d+))?\s*$")
BAR_MAX_M = 3.0
ON_BELOW_M = 2.0   # firmware thresholds, drawn as marks only
OFF_ABOVE_M = 2.5
NO_DATA_S = 1.0
BAR_W, BAR_H = 360, 26


def reader(port, out, stop):
    """Serial thread: puts (a, b) tuples (float or None) and ('err', text) in the queue."""
    try:
        ser = serial.Serial()
        ser.port, ser.baudrate, ser.timeout = port, 115200, 0.3
        ser.dtr = False
        ser.rts = False
        ser.open()
    except serial.SerialException as exc:
        out.put(("err", f"Port açılamadı: {exc}"))
        return
    with ser:
        while not stop.is_set():
            try:
                raw = ser.readline().decode("utf-8", "replace").strip()
            except serial.SerialException as exc:
                out.put(("err", f"Seri bağlantı koptu: {exc}"))
                return
            m = LINE_RE.match(raw)
            if m:
                a, duty_a, b, duty_b = m.groups()
                out.put((None if a == "--" else float(a),
                         None if duty_a is None else int(duty_a),
                         None if b == "--" else float(b),
                         None if duty_b is None else int(duty_b)))


class Panel:
    def __init__(self, parent, title):
        self.frame = tk.Frame(parent, padx=18, pady=14, relief="groove", bd=2)
        tk.Label(self.frame, text=title, font=("Segoe UI", 16, "bold")).pack()
        self.value = tk.Label(self.frame, text="--", font=("Segoe UI", 44, "bold"), width=8)
        self.value.pack()
        self.note = tk.Label(self.frame, text="Veri bekleniyor", font=("Segoe UI", 12))
        self.note.pack()
        self.bar = tk.Canvas(self.frame, width=BAR_W, height=BAR_H, bg="#eeeeee",
                             highlightthickness=0)
        self.bar.pack(pady=(10, 0))
        self.fill = self.bar.create_rectangle(0, 0, 0, BAR_H, fill="#3a7bd5", width=0)
        for mark in (1.0, 1.5, ON_BELOW_M, OFF_ABOVE_M):  # band edges from the firmware
            x = mark / BAR_MAX_M * BAR_W
            self.bar.create_line(x, 0, x, BAR_H, fill="#444444")
        tk.Label(self.frame, text="0 m     çizgiler: 1,0 / 1,5 / 2,0 / 2,5 m     3 m",
                 font=("Segoe UI", 9)).pack()

    def show(self, meters, duty=None):
        # duty is the value the firmware reported (None if the line had no duty number)
        duty_text = "" if duty is None else (f"  |  Motor duty: %{duty}" if duty else "  |  Motor kapalı")
        if meters is None:
            self.value.config(text="--")
            self.note.config(text="Geçersiz okuma" + duty_text)
            self.bar.coords(self.fill, 0, 0, 0, BAR_H)
        else:
            self.value.config(text=f"{meters:.3f} m")
            self.note.config(text="Okuma var" + duty_text)
            w = max(0.0, min(meters, BAR_MAX_M)) / BAR_MAX_M * BAR_W
            self.bar.coords(self.fill, 0, 0, w, BAR_H)

    def waiting(self):
        self.value.config(text="--")
        self.note.config(text="Veri yok")
        self.bar.coords(self.fill, 0, 0, 0, BAR_H)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM5")
    ap.add_argument("--seconds", type=float, default=0)
    args = ap.parse_args()

    root = tk.Tk()
    root.title("EyeCon ToF A / ToF B canlı mesafe")
    row = tk.Frame(root, padx=10, pady=10)
    row.pack()
    panel_a = Panel(row, "ToF A")
    panel_b = Panel(row, "ToF B")
    panel_a.frame.grid(row=0, column=0, padx=8)
    panel_b.frame.grid(row=0, column=1, padx=8)
    status = tk.Label(root, text=f"{args.port} dinleniyor", font=("Segoe UI", 10))
    status.pack(pady=(0, 8))

    q = queue.Queue()
    stop = threading.Event()
    threading.Thread(target=reader, args=(args.port, q, stop), daemon=True).start()
    state = {"last": None}
    started = time.time()

    def tick():
        err = None
        while True:
            try:
                item = q.get_nowait()
            except queue.Empty:
                break
            if item[0] == "err":
                err = item[1]
            else:
                panel_a.show(item[0], item[1])
                panel_b.show(item[2], item[3])
                state["last"] = time.time()
        if err:
            status.config(text=err)
            panel_a.waiting()
            panel_b.waiting()
        elif state["last"] is not None and time.time() - state["last"] > NO_DATA_S:
            status.config(text="Seri veri gelmiyor")
            panel_a.waiting()
            panel_b.waiting()
        elif state["last"] is not None:
            status.config(text=f"{args.port} dinleniyor")
        if args.seconds > 0 and time.time() - started >= args.seconds:
            root.destroy()
            return
        root.after(50, tick)

    root.after(50, tick)
    try:
        root.mainloop()
    finally:
        stop.set()


if __name__ == "__main__":
    main()
