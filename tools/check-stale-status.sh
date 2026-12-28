#!/bin/sh
# A retry after an error must show Loading instead of the previous message.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-stale-status: missing $1" >&2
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

data="$root/data/stale-status-check"
rm -rf "$data"
mkdir -p "$data"
mode_file=/tmp/kosu-stale-status-mode
echo ok >"$mode_file"
mock_log=/tmp/kosu-stale-status-mock.log
qml_log=/tmp/kosu-stale-status-qml.log
backend_log=/tmp/kosu-stale-status-backend.log
shot_dir=${KOSU_STALE_SHOTS:-"$root/dist/stale-status-check"}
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
    self.rfile = io.BytesIO(raw)
    if mode() == "delay":
        print("delay graphql", flush=True)
        time.sleep(4)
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
display_num=93
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-stale-status-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-stale-status: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3

ocr() {
  import -window "$win" -crop "$2" "$1"
  tesseract "$1" stdout --psm 6 2>/dev/null | tr '\n' ' '
}

# Setup, then Connect while the mock is down so the request fails.
xdotool mousemove --window "$win" 740 46 click 1
sleep 1.0
import -window "$win" "$shot_dir/setup.png"
kill "$mock_pid" 2>/dev/null || true
sleep 0.3
xdotool mousemove --window "$win" 400 730 click 1
sleep 1.6
import -window "$win" "$shot_dir/error-full.png"
error_text=$(ocr "$shot_dir/error.png" "810x70+0+92")
echo "error OCR: $error_text"
echo "$error_text" | grep -qi "Could not reach the Suwayomi server" || {
  echo "check-stale-status: Connect did not show an error" >&2
  exit 1
}
if echo "$error_text" | grep -qiE "dial tcp|connection refused|graphql"; then
  echo "check-stale-status: Connect showed a raw network error" >&2
  exit 1
fi

# Bring the delayed mock back and retry.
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
    self.rfile = io.BytesIO(raw)
    if mode() == "delay":
        print("delay graphql", flush=True)
        time.sleep(4)
    return orig_post(self)

mock.Handler.do_POST = do_POST
mock.ThreadingHTTPServer(("127.0.0.1", 4567), mock.Handler).serve_forever()
PY
mock_pid=$!
sleep 0.4
echo delay >"$mode_file"
# The error line pushes the setup card down, so Connect sits lower.
xdotool mousemove --window "$win" 400 800 click 1
sleep 1.2
import -window "$win" "$shot_dir/retry-full.png"
retry_text=$(ocr "$shot_dir/retry.png" "810x70+0+92")
echo "retry OCR: $retry_text"
echo "$retry_text" | grep -qi "Loading" || {
  echo "check-stale-status: retry left the previous error on screen" >&2
  exit 1
}
if echo "$retry_text" | grep -qiE "reach|failed|Suwayomi"; then
  echo "check-stale-status: retry still showed the previous error" >&2
  exit 1
fi

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Stale status check passed"
