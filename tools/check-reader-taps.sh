#!/bin/sh
# Right advances, left goes back, center shows the overlay, and overlay taps stay on the overlay.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-reader-taps: missing $1" >&2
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

data="$root/data/reader-taps-check"
rm -rf "$data"
mkdir -p "$data"
mock_log=/tmp/kosu-reader-taps-mock.log
qml_log=/tmp/kosu-reader-taps-qml.log
backend_log=/tmp/kosu-reader-taps-backend.log
shot_dir=${KOSU_TAPS_SHOTS:-"$root/dist/reader-taps-check"}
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
display_num=95
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-reader-taps-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-reader-taps: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3

ocr_header() {
  import -window "$win" "$shot_dir/$1.png"
  convert "$shot_dir/$1.png" -crop "810x90+0+0" "$shot_dir/$1-header.png"
  tesseract "$shot_dir/$1-header.png" stdout --psm 6 2>/dev/null | tr '\n' ' '
}

page_count() {
  convert "$shot_dir/$1.png" -crop "400x80+205+980" "$shot_dir/$1-count.png"
  tesseract "$shot_dir/$1-count.png" stdout --psm 7 2>/dev/null | tr -d ' \n'
}

overlay_visible() {
  header=$(ocr_header "$1")
  echo "$1 header OCR: $header"
  echo "$header" | grep -qi "Harbor Lights"
}

show_overlay() {
  xdotool mousemove --window "$win" 400 540 click 1
  sleep 0.4
}

hide_overlay() {
  xdotool mousemove --window "$win" 400 540 click 1
  sleep 0.3
}

# Harbor, then Harbor Lights, which has 4 pages.
xdotool mousemove --window "$win" 140 360 click 1
sleep 1.6
xdotool mousemove --window "$win" 240 330 click 1
sleep 1.8

show_overlay
overlay_visible reader-open || {
  echo "check-reader-taps: center tap did not show the overlay" >&2
  exit 1
}
open_count=$(page_count reader-open)
echo "open count: $open_count"
echo "$open_count" | grep -q "1/4" || {
  echo "check-reader-taps: reader did not open on page 1" >&2
  exit 1
}
hide_overlay

# Right third advances.
xdotool mousemove --window "$win" 730 540 click 1
sleep 0.8
show_overlay
overlay_visible after-right || {
  echo "check-reader-taps: could not read the overlay after the right tap" >&2
  exit 1
}
right_count=$(page_count after-right)
echo "after right count: $right_count"
echo "$right_count" | grep -q "2/4" || {
  echo "check-reader-taps: right tap did not advance" >&2
  exit 1
}
hide_overlay

# Left third goes back.
xdotool mousemove --window "$win" 80 540 click 1
sleep 0.8
show_overlay
overlay_visible after-left || {
  echo "check-reader-taps: could not read the overlay after the left tap" >&2
  exit 1
}
left_count=$(page_count after-left)
echo "after left count: $left_count"
echo "$left_count" | grep -q "1/4" || {
  echo "check-reader-taps: left tap did not go back" >&2
  exit 1
}

# Overlay Next must turn the page and leave the overlay up.
xdotool mousemove --window "$win" 700 1020 click 1
sleep 0.8
overlay_visible after-next || {
  echo "check-reader-taps: overlay Next fell through and hid the overlay" >&2
  exit 1
}
next_count=$(page_count after-next)
echo "after next count: $next_count"
echo "$next_count" | grep -q "2/4" || {
  echo "check-reader-taps: overlay Next did not advance" >&2
  exit 1
}

# A tap on the page while the overlay is open hides it and does not turn.
xdotool mousemove --window "$win" 730 540 click 1
sleep 0.4
if overlay_visible after-overlay-dismiss; then
  echo "check-reader-taps: page tap left the overlay open" >&2
  exit 1
fi
show_overlay
overlay_visible after-dismiss-overlay || {
  echo "check-reader-taps: could not reopen the overlay after dismissing it" >&2
  exit 1
}
dismiss_count=$(page_count after-dismiss-overlay)
echo "after dismiss count: $dismiss_count"
echo "$dismiss_count" | grep -q "2/4" || {
  echo "check-reader-taps: dismissing the overlay also turned the page" >&2
  exit 1
}
hide_overlay

# A swipe must turn once. The release must not also count as a side tap.
python3 - "$win" <<'PY'
import subprocess
import sys
import time

win = sys.argv[1]

def run(*args):
    subprocess.check_call(["xdotool", *args])

run("mousemove", "--window", win, "180", "540")
time.sleep(0.1)
run("mousedown", "1")
time.sleep(0.05)
for x in range(180, 621, 10):
    run("mousemove", "--window", win, str(x), "540")
    time.sleep(0.02)
time.sleep(0.05)
run("mouseup", "1")
PY
sleep 0.8
show_overlay
overlay_visible after-swipe || {
  echo "check-reader-taps: could not read the overlay after the swipe" >&2
  exit 1
}
swipe_count=$(page_count after-swipe)
echo "after swipe count: $swipe_count"
echo "$swipe_count" | grep -q "3/4" || {
  echo "check-reader-taps: swipe release also counted as a page tap" >&2
  exit 1
}

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Reader taps check passed"
