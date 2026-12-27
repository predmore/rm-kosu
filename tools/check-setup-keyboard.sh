#!/bin/sh
# Connect must drop text-field focus so later typing does not edit the form.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-setup-keyboard: missing $1" >&2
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

data="$root/data/setup-keyboard-check"
rm -rf "$data"
mkdir -p "$data"
mock_log=/tmp/kosu-setup-keyboard-mock.log
qml_log=/tmp/kosu-setup-keyboard-qml.log
backend_log=/tmp/kosu-setup-keyboard-backend.log
shot_dir=${KOSU_KEYBOARD_SHOTS:-"$root/dist/setup-keyboard-check"}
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

export QML2_IMPORT_PATH="$root/desktop"
display_num=94
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-setup-keyboard-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-setup-keyboard: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3

ocr_full() {
  import -window "$win" "$shot_dir/$1.png"
  tesseract "$shot_dir/$1.png" stdout --psm 6 2>/dev/null | tr '\n' ' '
}

ocr_field() {
  import -window "$win" "$shot_dir/$1-full.png"
  convert "$shot_dir/$1-full.png" -crop "700x120+55+470" +repage "$shot_dir/$1.png"
  tesseract "$shot_dir/$1.png" stdout --psm 6 2>/dev/null | tr '\n' ' '
}

import -window "$win" "$shot_dir/setup.png"
setup_text=$(tesseract "$shot_dir/setup.png" stdout --psm 6 2>/dev/null | tr '\n' ' ')
echo "setup OCR: $setup_text"
echo "$setup_text" | grep -qi "Connect" || {
  echo "check-setup-keyboard: setup screen missing" >&2
  exit 1
}

xdotool mousemove --window "$win" 400 500 click 1
sleep 0.3
xdotool key --window "$win" ctrl+a
xdotool type --window "$win" --delay 15 "http://127.0.0.1:4567"
sleep 0.3
typed=$(ocr_full typed)
echo "typed OCR: $typed"
echo "$typed" | grep -q "127.0.0.1:4567" || {
  echo "check-setup-keyboard: address field did not take typing" >&2
  exit 1
}

# Fail the connect so Setup stays on screen with the field still filled.
kill "$mock_pid" 2>/dev/null || true
sleep 0.3
xdotool mousemove --window "$win" 400 740 click 1
sleep 1.4
after_connect=$(ocr_field after-connect)
echo "after connect OCR: $after_connect"
echo "$after_connect" | grep -q "127.0.0.1:4567" || {
  echo "check-setup-keyboard: Connect discarded the address" >&2
  exit 1
}

xdotool type --window "$win" --delay 15 "ZZZZ"
sleep 0.3
after_type=$(ocr_field after-type)
echo "after type OCR: $after_type"
echo "$after_type" | grep -q "127.0.0.1:4567" || {
  echo "check-setup-keyboard: address disappeared after Connect" >&2
  exit 1
}
if echo "$after_type" | grep -q "ZZZZ"; then
  echo "check-setup-keyboard: typing after Connect still edited the address" >&2
  exit 1
fi

# The field must still accept typing after it is tapped again.
# The error line shifts the form down.
xdotool mousemove --window "$win" 400 540 click 1
sleep 0.3
xdotool type --window "$win" --delay 15 "ZZZZ"
sleep 0.3
refocused=$(ocr_field refocused)
echo "refocused OCR: $refocused"
echo "$refocused" | grep -q "ZZZZ" || {
  echo "check-setup-keyboard: address field stayed uneditable after a later tap" >&2
  exit 1
}

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Setup keyboard check passed"
