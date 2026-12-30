#!/bin/sh
# An in-flight library refresh must not close Setup or discard the form.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-reply-overrides: missing $1" >&2
    exit 1
  fi
}
need python3
need curl
need qmlscene
need Xvfb
need xdotool
need import
need tesseract
need go

data="$root/data/reply-overrides-check"
rm -rf "$data"
mkdir -p "$data"
mode_file=/tmp/kosu-reply-overrides-mode
echo ok >"$mode_file"
mock_log=/tmp/kosu-reply-overrides-mock.log
qml_log=/tmp/kosu-reply-overrides-qml.log
backend_log=/tmp/kosu-reply-overrides-backend.log
shot_dir=${KOSU_OVERRIDE_SHOTS:-"$root/dist/reply-overrides-check"}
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
        time.sleep(5)
    if "KosuChapters" in query and mode() == "delay-chapters":
        print("delay chapters", flush=True)
        time.sleep(5)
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
curl -sf -X POST http://127.0.0.1:8765/rpc -d '{"op":"save_server","base_url":"http://127.0.0.1:4567","auth_mode":"none"}' | grep -q '"ok":true'

export QML2_IMPORT_PATH="$root/desktop"
display_num=91
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-reply-overrides-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-reply-overrides: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3

echo delay-library >"$mode_file"
xdotool mousemove --window "$win" 350 136 click 1
sleep 0.3
xdotool mousemove --window "$win" 760 46 click 1
sleep 0.6
import -window "$win" "$shot_dir/setup-open.png"
# Edit the address while the refresh is still in flight.
xdotool mousemove --window "$win" 400 510 click 1
sleep 0.2
xdotool key --window "$win" ctrl+a
xdotool type --window "$win" "http://127.0.0.1:4999"
sleep 5.5
import -window "$win" "$shot_dir/after-refresh.png"
text=$(tesseract "$shot_dir/after-refresh.png" stdout --psm 6 2>/dev/null | tr '\n' ' ')
echo "after refresh OCR: $text"
echo "$text" | grep -qi "Connect" || {
  echo "check-reply-overrides: late library reply closed Setup" >&2
  exit 1
}
echo "$text" | grep -q "4999" || {
  echo "check-reply-overrides: late library reply discarded the Setup edit" >&2
  exit 1
}

# A chapter reply that finishes after Setup opens must leave Setup in place.
echo ok >"$mode_file"
xdotool mousemove --window "$win" 760 46 click 1
sleep 1.4
echo delay-chapters >"$mode_file"
xdotool mousemove --window "$win" 140 440 click 1
sleep 0.3
xdotool mousemove --window "$win" 760 46 click 1
sleep 0.6
import -window "$win" "$shot_dir/setup-during-chapters.png"
sleep 5.5
import -window "$win" "$shot_dir/after-chapters.png"
chapter_text=$(tesseract "$shot_dir/after-chapters.png" stdout --psm 6 2>/dev/null | tr '\n' ' ')
echo "after chapters OCR: $chapter_text"
echo "$chapter_text" | grep -qi "Connect" || {
  echo "check-reply-overrides: late chapter reply closed Setup" >&2
  exit 1
}
if echo "$chapter_text" | grep -qi "Harbor Lights"; then
  echo "check-reply-overrides: late chapter reply replaced Setup with the chapter list" >&2
  exit 1
fi

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Reply override check passed"
