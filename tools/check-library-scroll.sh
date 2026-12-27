#!/bin/sh
# A late cover reply must not snap the library or category bar back to the start.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-library-scroll: missing $1" >&2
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

data="$root/data/library-scroll-check"
rm -rf "$data"
mkdir -p "$data"
mode_file=/tmp/kosu-library-scroll-mode
echo fail >"$mode_file"
mock_log=/tmp/kosu-library-scroll-mock.log
qml_log=/tmp/kosu-library-scroll-qml.log
backend_log=/tmp/kosu-library-scroll-backend.log
shot_dir=${KOSU_SCROLL_SHOTS:-"$root/dist/library-scroll-check"}
mkdir -p "$shot_dir"

python3 - "$root/tools/mock-suwayomi.py" "$mode_file" >"$mock_log" 2>&1 <<'PY' &
import importlib.util
import io
import json
import sys
import time

mock_path, mode_file = sys.argv[1], sys.argv[2]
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

orig_get = mock.Handler.do_GET
orig_post = mock.Handler.do_POST

def mode():
    try:
        return open(mode_file).read().strip()
    except Exception:
        return "ok"

def do_GET(self):
    if self.path.startswith("/api/v1/manga/"):
        current = mode()
        print("cover", current, flush=True)
        if current == "fail":
            self._send(500, "cover unavailable", "text/plain")
            return
        if current == "delay-cover":
            time.sleep(1.5)
        return orig_get(self)
    return orig_get(self)

def do_POST(self):
    length = int(self.headers.get("Content-Length", "0"))
    raw = self.rfile.read(length)
    self.rfile = io.BytesIO(raw)
    try:
        payload = json.loads(raw.decode("utf-8") or "{}")
    except Exception:
        payload = {}
    query = payload.get("query") or ""
    if mode() == "delay-cover" and ("KosuChapters" in query or "KosuFetchChapters" in query):
        print("delay chapters", flush=True)
        time.sleep(5)
    return orig_post(self)

mock.Handler.do_GET = do_GET
mock.Handler.do_POST = do_POST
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
display_num=94
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-library-scroll-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-library-scroll: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3
import -window "$win" "$shot_dir/start.png"

xdotool mousemove --window "$win" 720 150
xdotool mousedown 1
x=720
while [ "$x" -gt 80 ]; do
  x=$((x - 40))
  xdotool mousemove --window "$win" "$x" 150
  sleep 0.02
done
xdotool mouseup 1
sleep 0.3
xdotool mousemove --window "$win" 400 700
xdotool mousedown 1
y=700
while [ "$y" -gt 280 ]; do
  y=$((y - 40))
  xdotool mousemove --window "$win" 400 "$y"
  sleep 0.02
done
xdotool mouseup 1
sleep 0.4
import -window "$win" "$shot_dir/scrolled.png"

echo delay-cover >"$mode_file"
xdotool mousemove --window "$win" 140 420 click 1
sleep 2.4
import -window "$win" "$shot_dir/after-cover.png"

python3 - "$shot_dir/start.png" "$shot_dir/scrolled.png" "$shot_dir/after-cover.png" <<'PY'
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
# Chosen All chip is ink at the start. After scrolling it leaves the left edge.
start_all = pixel(sys.argv[1], 50, 150)
scrolled_all = pixel(sys.argv[2], 50, 150)
after_all = pixel(sys.argv[3], 50, 168)
print("all", start_all, scrolled_all, after_all)
if dist(start_all, ink) > 30:
    raise SystemExit(f"library did not start with the All chip: {start_all}")
if dist(scrolled_all, ink) < 30:
    raise SystemExit("category bar did not scroll away from All")
if dist(after_all, ink) < 30:
    raise SystemExit("late cover reply snapped the category bar back to the start")

def ocr(path, crop):
    cropped = path + ".crop.png"
    subprocess.check_call(["convert", path, "-crop", crop, cropped])
    return subprocess.check_output(["tesseract", cropped, "stdout", "--psm", "6"], stderr=subprocess.DEVNULL, text=True)

start_grid = ocr(sys.argv[1], "810x420+0+180")
scrolled_grid = ocr(sys.argv[2], "810x420+0+180")
after_grid = ocr(sys.argv[3], "810x420+0+200")
print("start grid:", " ".join(start_grid.split()))
print("scrolled grid:", " ".join(scrolled_grid.split()))
print("after cover grid:", " ".join(after_grid.split()))
if "Shonen" not in start_grid and "Harbor" not in start_grid:
    raise SystemExit("library did not start on the first section")
if "Lantern" not in scrolled_grid or "Harbor" in scrolled_grid:
    raise SystemExit("library grid did not scroll to Lantern")
if "Lantern" not in after_grid or "Harbor" in after_grid:
    raise SystemExit("late cover reply snapped the library grid back to the start")
print("library scroll stayed put after the late cover reply")
PY

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Library scroll check passed"
