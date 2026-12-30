#!/bin/sh
# A landscape page on the portrait preview rotates 90 degrees, and taps still work.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-landscape-rotation: missing $1" >&2
    exit 1
  fi
}
need python3
need curl
need qmlscene
need Xvfb
need xdotool
need import
need convert
need tesseract
need go

data="$root/data/landscape-rotation-check"
rm -rf "$data"
mkdir -p "$data"
mock_log=/tmp/kosu-landscape-mock.log
qml_log=/tmp/kosu-landscape-qml.log
backend_log=/tmp/kosu-landscape-backend.log
shot_dir=${KOSU_LANDSCAPE_SHOTS:-"$root/dist/landscape-rotation-check"}
mkdir -p "$shot_dir"

python3 "$root/tools/mock-suwayomi.py" 4567 >"$mock_log" 2>&1 &
mock_pid=$!

go run ./cmd/kosu-backend --http 127.0.0.1:8765 --data "$data" >"$backend_log" 2>&1 &
backend_pid=$!
qml_pid=""
xvfb_pid=""
cleanup() {
  pkill -f "kosu-backend --http 127.0.0.1:8765" 2>/dev/null || true
  kill "$qml_pid" "$mock_pid" "$backend_pid" "$xvfb_pid" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

i=0
while [ "$i" -lt 40 ]; do
  if curl -sf http://127.0.0.1:8765/health >/dev/null; then
    break
  fi
  i=$((i + 1))
  sleep 0.25
done
curl -sf http://127.0.0.1:8765/health >/dev/null
curl -sf -X POST http://127.0.0.1:8765/rpc -d '{"op":"save_server","base_url":"http://127.0.0.1:4567","auth_mode":"none"}' | grep -q '"ok":true'

export QML2_IMPORT_PATH="$root/desktop"
display_num=96
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-landscape-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-landscape-rotation: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3

# Harbor, then Harbor Lights. Page 2 is the landscape spread.
xdotool mousemove --window "$win" 140 440 click 1
sleep 1.6
xdotool mousemove --window "$win" 240 410 click 1
sleep 1.8
import -window "$win" "$shot_dir/portrait.png"

python3 - "$shot_dir/portrait.png" <<'PY'
import subprocess
import sys

def pixel(path, x, y):
    out = subprocess.check_output(
        ["convert", path, "-format", f"%[pixel:p{{{x},{y}}}]", "info:"],
        text=True,
    ).strip()
    body = out[out.find("(") + 1 : out.find(")")]
    return tuple(int(float(p)) for p in body.split(",")[:3])

def dist(a, b):
    return sum((x - y) ** 2 for x, y in zip(a, b)) ** 0.5

teal = (36, 58, 74)
rust = (180, 40, 40)
top = pixel(sys.argv[1], 405, 80)
bottom = pixel(sys.argv[1], 405, 1000)
print("portrait top", top, "bottom", bottom)
if dist(top, teal) < 40 or dist(bottom, rust) < 40:
    raise SystemExit("portrait page was rotated")
print("portrait page stayed upright")
PY

xdotool mousemove --window "$win" 730 540 click 1
sleep 0.9
import -window "$win" "$shot_dir/landscape.png"

python3 - "$shot_dir/landscape.png" <<'PY'
import subprocess
import sys

def pixel(path, x, y):
    out = subprocess.check_output(
        ["convert", path, "-format", f"%[pixel:p{{{x},{y}}}]", "info:"],
        text=True,
    ).strip()
    body = out[out.find("(") + 1 : out.find(")")]
    return tuple(int(float(p)) for p in body.split(",")[:3])

def dist(a, b):
    return sum((x - y) ** 2 for x, y in zip(a, b)) ** 0.5

teal = (36, 58, 74)
rust = (180, 40, 40)
top = pixel(sys.argv[1], 405, 80)
bottom = pixel(sys.argv[1], 405, 1000)
print("landscape top", top, "bottom", bottom)
if dist(top, teal) > 40:
    raise SystemExit(f"landscape page did not rotate clockwise: top {top}")
if dist(bottom, rust) > 40:
    raise SystemExit(f"landscape page did not rotate clockwise: bottom {bottom}")
print("landscape page rotated to fill the portrait screen")
PY

# Right still advances, left still goes back, center still opens the overlay.
xdotool mousemove --window "$win" 730 540 click 1
sleep 0.8
xdotool mousemove --window "$win" 400 540 click 1
sleep 0.4
import -window "$win" "$shot_dir/after-right.png"
convert "$shot_dir/after-right.png" -crop "400x80+205+980" "$shot_dir/after-right-count.png"
right_count=$(tesseract "$shot_dir/after-right-count.png" stdout --psm 7 2>/dev/null | tr -d ' \n')
echo "after right count: $right_count"
echo "$right_count" | grep -q "3/" || {
  echo "check-landscape-rotation: right tap did not advance from the rotated page" >&2
  exit 1
}
xdotool mousemove --window "$win" 400 540 click 1
sleep 0.3
xdotool mousemove --window "$win" 80 540 click 1
sleep 0.8
xdotool mousemove --window "$win" 400 540 click 1
sleep 0.4
import -window "$win" "$shot_dir/after-left.png"
convert "$shot_dir/after-left.png" -crop "400x80+205+980" "$shot_dir/after-left-count.png"
left_count=$(tesseract "$shot_dir/after-left-count.png" stdout --psm 7 2>/dev/null | tr -d ' \n')
echo "after left count: $left_count"
echo "$left_count" | grep -q "2/" || {
  echo "check-landscape-rotation: left tap did not return to the rotated page" >&2
  exit 1
}

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Landscape rotation check passed"
