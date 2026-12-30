#!/bin/sh
# The last category chip must scroll fully into view, including the right inset.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-category-scroll: missing $1" >&2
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
need go

data="$root/data/category-scroll-check"
rm -rf "$data"
mkdir -p "$data"
mock_log=/tmp/kosu-category-scroll-mock.log
qml_log=/tmp/kosu-category-scroll-qml.log
backend_log=/tmp/kosu-category-scroll-backend.log
shot_dir=${KOSU_CATEGORY_SHOTS:-"$root/dist/category-scroll-check"}
mkdir -p "$shot_dir"

python3 - "$root/tools/mock-suwayomi.py" >"$mock_log" 2>&1 <<'PY' &
import importlib.util
import sys

mock_path = sys.argv[1]
spec = importlib.util.spec_from_file_location("mock", mock_path)
mock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mock)
mock.LIBRARY["categories"]["nodes"] = [
    {"id": 1, "name": "Shonen", "order": 0, "default": False},
    {"id": 2, "name": "Mystery", "order": 1, "default": False},
    {"id": 3, "name": "Adventure", "order": 2, "default": False},
    {"id": 4, "name": "Slice of Life", "order": 3, "default": False},
    {"id": 5, "name": "Historical Drama", "order": 4, "default": False},
    {"id": 6, "name": "Science Fiction", "order": 5, "default": False},
]
mock.ThreadingHTTPServer(("127.0.0.1", 4567), mock.Handler).serve_forever()
PY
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
display_num=95
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-category-scroll-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-category-scroll: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3
import -window "$win" "$shot_dir/before.png"

# Drag the category bar to the end.
flick_left() {
  xdotool mousemove --window "$win" 720 210
  xdotool mousedown 1
  x=720
  while [ "$x" -gt 60 ]; do
    x=$((x - 40))
    xdotool mousemove --window "$win" "$x" 210
    sleep 0.02
  done
  xdotool mouseup 1
  sleep 0.35
}
flick_left
flick_left
flick_left
sleep 0.4
import -window "$win" "$shot_dir/after.png"

python3 - "$shot_dir/after.png" <<'PY'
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

paper = (247, 244, 238)
ink = (22, 22, 22)
card = (255, 253, 248)
# Category chips sit around y=210. After a full scroll the last chip should
# end before the right inset, so the far edge stays paper.
edge = pixel(sys.argv[1], 802, 210)
inset = pixel(sys.argv[1], 770, 210)
print("edge", edge, "inset", inset)
if dist(edge, paper) > 18:
    raise SystemExit(f"last category chip is still clipped at the right edge: {edge}")
if dist(inset, paper) < 12 and dist(inset, card) > 18 and dist(inset, ink) > 40:
    raise SystemExit(f"last category chip did not scroll into view: {inset}")
print("last category chip scrolled fully into view")
PY

# Refresh while the bar is scrolled must keep the selected end of the row in view.
import -window "$win" "$shot_dir/scrolled.png"
xdotool mousemove --window "$win" 350 136 click 1
sleep 1.6
import -window "$win" "$shot_dir/after-refresh.png"

python3 - "$shot_dir/before.png" "$shot_dir/scrolled.png" "$shot_dir/after-refresh.png" <<'PY'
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

ink = (22, 22, 22)
start_all = pixel(sys.argv[1], 50, 210)
scrolled_all = pixel(sys.argv[2], 50, 210)
after_all = pixel(sys.argv[3], 50, 210)
print("all", start_all, scrolled_all, after_all)
if dist(start_all, ink) > 30:
    raise SystemExit(f"library did not start with the All chip: {start_all}")
if dist(scrolled_all, ink) < 30:
    raise SystemExit("category bar did not scroll away from All")
if dist(after_all, ink) < 30:
    raise SystemExit("refresh snapped the category bar back to the start")
print("category bar stayed scrolled after refresh")
PY

# Choosing the last chip must also keep the bar where it was scrolled.
xdotool mousemove --window "$win" 700 210 click 1
sleep 1.6
import -window "$win" "$shot_dir/after-category.png"

python3 - "$shot_dir/after-refresh.png" "$shot_dir/after-category.png" <<'PY'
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

ink = (22, 22, 22)
before_all = pixel(sys.argv[1], 50, 210)
after_all = pixel(sys.argv[2], 50, 210)
print("category", before_all, after_all)
if dist(before_all, ink) < 30:
    raise SystemExit("category bar was already back at All before the chip tap")
if dist(after_all, ink) < 30:
    raise SystemExit("choosing a scrolled category snapped the bar back to the start")
print("category bar stayed scrolled after choosing the last chip")
PY

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Category scroll check passed"
