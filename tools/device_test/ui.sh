#!/bin/bash
# Prints text/content-desc and bounds of every labelled node on the phone screen.
# Needs adb on PATH. $OUT is the output dir (default ./out).
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
OUT="${OUT:-out}"; mkdir -p "$OUT"
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
adb pull /sdcard/ui.xml "$OUT/ui.xml" >/dev/null 2>&1
python - "$OUT/ui.xml" <<'PY'
import re,sys
x=open(sys.argv[1],encoding='utf8').read()
for m in re.finditer(r'<node [^>]*>',x):
    n=m.group(0);g=lambda k:(re.search(r' %s="([^"]*)"'%k,n) or [0,''])[1]
    if g('text') or g('content-desc'): print(repr(g('text')),repr(g('content-desc')),g('bounds'))
PY
