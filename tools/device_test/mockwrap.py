"""Runs the ESP32 mock in the background and lets a test script send console commands.

Usage: python mockwrap.py [scenario]   (default: streaming)
Output dir: $OUT (default ./out). Writes mock.log; append command lines to cmd.txt to send them.
"""
import os, subprocess, sys, threading, time

OUT = os.path.abspath(os.environ.get("OUT", "out"))
os.makedirs(OUT, exist_ok=True)
scenario = sys.argv[1] if len(sys.argv) > 1 else "streaming"
mock_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "mock_esp32")
log = open(os.path.join(OUT, "mock.log"), "ab", buffering=0)
dart = "dart.bat" if os.name == "nt" else "dart"
p = subprocess.Popen([dart, "run", "bin/mock_esp32.dart", "--scenario", scenario],
                     cwd=mock_dir, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

def pump():
    for line in iter(p.stdout.readline, b""):
        log.write(line)

threading.Thread(target=pump, daemon=True).start()
cmd_file = os.path.join(OUT, "cmd.txt")
open(cmd_file, "w").close()
pos = 0
while p.poll() is None:
    with open(cmd_file, "rb") as f:
        f.seek(pos)
        data = f.read()
        pos += len(data)
    for line in data.splitlines():
        if line.strip():
            log.write(b">>> " + line + b"\n")
            p.stdin.write(line + b"\n")
            p.stdin.flush()
    time.sleep(0.2)
log.write(b"[wrapper] mock exited %d\n" % p.returncode)
