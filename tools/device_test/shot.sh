#!/bin/bash
# usage: shot.sh <name>  -> $OUT/shots/<name>.png
export MSYS_NO_PATHCONV=1
OUT="${OUT:-out}"; mkdir -p "$OUT/shots"
adb exec-out screencap -p > "$OUT/shots/$1.png"
