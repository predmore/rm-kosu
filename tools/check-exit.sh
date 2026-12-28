#!/bin/sh
# Other screens must show a labeled Exit, and Exit must leave the app.
# The full-screen reader stays clear of chrome. Center tap shows Exit
# on the overlay, and center tap again hides it.
# Right advances, left goes back, and center still opens the overlay.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-exit: missing $1" >&2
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

data="$root/data/exit-check"
rm -rf "$data"
mkdir -p "$data"
mode_file=/tmp/kosu-exit-mode
echo ok >"$mode_file"
mock_log=/tmp/kosu-exit-mock.log
qml_log=/tmp/kosu-exit-qml.log
backend_log=/tmp/kosu-exit-backend.log
shot_dir=${KOSU_EXIT_SHOTS:-"$root/dist/exit-check"}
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
orig_post = mock.Handler.do_POST

def mode():
    try:
        return open(mode_file).read().strip()
    except Exception:
        return "ok"

def do_POST(self):
    length = int(self.headers.get("Content-Length", "0"))
    raw = self.rfile.read(length)
    query = ""
    try:
        query = (json.loads(raw.decode("utf-8") or "{}").get("query") or "")
    except Exception:
        query = ""
    if "KosuLibrary" in query and mode() == "delay-library":
        print("delay library", flush=True)
        time.sleep(4)
    self.rfile = io.BytesIO(raw)
    self.headers.replace_header("Content-Length", str(len(raw)))
    return orig_post(self)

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

export QML2_IMPORT_PATH="$root/desktop"
display_num=90
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-exit-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"

start_preview() {
  qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
  qml_pid=$!
  sleep 2.2
  win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
  if [ -z "$win" ]; then
    echo "check-exit: preview window missing" >&2
    cat "$qml_log" >&2
    exit 1
  fi
  xdotool windowmove "$win" 40 40 || true
  sleep 0.3
}

ocr_full() {
  import -window "$win" "$shot_dir/$1.png"
  tesseract "$shot_dir/$1.png" stdout --psm 6 2>/dev/null | tr '\n' ' '
}

ocr_exit() {
  convert "$shot_dir/$1.png" -crop "100x44+28+24" +repage -resize 400% "$shot_dir/$1-exit.png"
  tesseract "$shot_dir/$1-exit.png" stdout --psm 7 2>/dev/null | tr '\n' ' '
}

need_exit() {
  text=$(ocr_full "$1")
  exit_text=$(ocr_exit "$1")
  echo "$1 OCR: $text"
  echo "$1 Exit OCR: $exit_text"
  echo "$exit_text" | grep -qi "Exit" || {
    echo "check-exit: $1 has no Exit" >&2
    exit 1
  }
}

window_gone() {
  sleep 0.6
  if xdotool search --name "Kosu desktop preview" >/dev/null 2>&1; then
    echo "check-exit: $1 Exit left the preview open" >&2
    exit 1
  fi
}

# First-run setup, including a failed connect.
start_preview
need_exit setup
echo "$text" | grep -qi "Connect" || {
  echo "check-exit: first screen was not Setup" >&2
  exit 1
}
xdotool mousemove --window "$win" 400 500 click 1
sleep 0.2
xdotool key --window "$win" ctrl+a
xdotool type --window "$win" "not-a-url"
sleep 0.2
xdotool mousemove --window "$win" 400 740 click 1
sleep 1.2
need_exit setup-error
echo "$text" | grep -qiE "address|Connect" || {
  echo "check-exit: setup error lost the form" >&2
  exit 1
}

# Connect, then check library, setup, chapters, reader, and overlay.
xdotool mousemove --window "$win" 400 540 click 1
sleep 0.2
xdotool key --window "$win" ctrl+a
xdotool type --window "$win" "http://127.0.0.1:4567"
sleep 0.2
xdotool mousemove --window "$win" 400 800 click 1
sleep 0.4
need_exit setup-loading
sleep 1.8
need_exit library
echo "$text" | grep -qi "Harbor" || {
  echo "check-exit: library did not load" >&2
  exit 1
}

xdotool mousemove --window "$win" 740 46 click 1
sleep 0.8
need_exit setup-from-library
echo "$text" | grep -qi "Library" || {
  echo "check-exit: setup from the library lost Library" >&2
  exit 1
}
xdotool mousemove --window "$win" 740 46 click 1
sleep 1.2

echo delay-library >"$mode_file"
xdotool mousemove --window "$win" 350 136 click 1
sleep 0.5
need_exit library-loading
echo "$text" | grep -qi "Loading" || {
  echo "check-exit: refresh did not show Loading" >&2
  exit 1
}
sleep 4.2
echo ok >"$mode_file"

xdotool mousemove --window "$win" 140 440 click 1
sleep 1.8
need_exit chapters
echo "$text" | grep -qi "Harbor Lights" || {
  echo "check-exit: chapter list did not open" >&2
  exit 1
}

xdotool mousemove --window "$win" 240 410 click 1
sleep 1.8
text=$(ocr_full reader)
echo "reader OCR: $text"
if echo "$text" | grep -qi "Close"; then
  echo "check-exit: reader overlay was already open" >&2
  exit 1
fi
convert "$shot_dir/reader.png" -crop "100x44+28+24" +repage -resize 400% "$shot_dir/reader-exit.png"
reader_exit=$(tesseract "$shot_dir/reader-exit.png" stdout --psm 7 2>/dev/null | tr '\n' ' ')
echo "reader Exit OCR: $reader_exit"
if echo "$reader_exit" | grep -qi "Exit"; then
  echo "check-exit: full-screen reader still showed Exit chrome" >&2
  exit 1
fi
python3 - "$shot_dir/reader.png" <<'PY'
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
banner = None
for y in range(0, 92):
    sample = pixel(sys.argv[1], 400, y)
    if dist(sample, paper) > 18:
        banner = (y, sample)
        break
print("reader banner", banner)
if banner is None:
    raise SystemExit("full-screen reader page did not reach the top of the screen")
print("full-screen reader stayed clear of chrome")
PY

# Right third still advances on the full-screen page.
xdotool mousemove --window "$win" 730 540 click 1
sleep 0.8
xdotool mousemove --window "$win" 400 540 click 1
sleep 0.4
need_exit reader-overlay
convert "$shot_dir/reader-overlay.png" -crop "120x44+668+26" +repage -resize 400% "$shot_dir/reader-overlay-close.png"
close_text=$(tesseract "$shot_dir/reader-overlay-close.png" stdout --psm 7 2>/dev/null | tr '\n' ' ')
echo "overlay Close OCR: $close_text"
echo "$close_text" | grep -qi "Close" || {
  echo "check-exit: overlay lost Close" >&2
  exit 1
}
convert "$shot_dir/reader-overlay.png" -crop "400x80+205+980" "$shot_dir/reader-overlay-count.png"
overlay_count=$(tesseract "$shot_dir/reader-overlay-count.png" stdout --psm 7 2>/dev/null | tr -d ' \n')
echo "overlay count: $overlay_count"
echo "$overlay_count" | grep -q "2/" || {
  echo "check-exit: right tap did not advance with Exit on the reader" >&2
  exit 1
}

# Left third still goes back after the overlay is dismissed.
xdotool mousemove --window "$win" 400 540 click 1
sleep 0.3
xdotool mousemove --window "$win" 80 540 click 1
sleep 0.8
xdotool mousemove --window "$win" 400 540 click 1
sleep 0.4
need_exit reader-overlay-back
convert "$shot_dir/reader-overlay-back.png" -crop "400x80+205+980" "$shot_dir/reader-overlay-back-count.png"
back_count=$(tesseract "$shot_dir/reader-overlay-back-count.png" stdout --psm 7 2>/dev/null | tr -d ' \n')
echo "back count: $back_count"
echo "$back_count" | grep -q "1/" || {
  echo "check-exit: left tap did not go back with Exit on the reader" >&2
  exit 1
}

# Overlay Exit leaves the app.
xdotool mousemove --window "$win" 77 46 click 1
window_gone overlay

# A later launch can still leave from Setup.
start_preview
need_exit setup-again
xdotool mousemove --window "$win" 77 46 click 1
window_gone setup

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Exit check passed"
