#!/bin/sh
# Cover replies must not clear Loading or replace the reader status.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-reply-status: missing $1" >&2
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

data="$root/data/reply-status-check"
rm -rf "$data"
mkdir -p "$data"
mode_file=/tmp/kosu-reply-status-mode
echo fail >"$mode_file"
mock_log=/tmp/kosu-reply-status-mock.log
qml_log=/tmp/kosu-reply-status-qml.log
backend_log=/tmp/kosu-reply-status-backend.log
shot_dir=${KOSU_STATUS_SHOTS:-"$root/dist/reply-status-check"}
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
        print("cover", current, self.path, flush=True)
        if current == "fail":
            self._send(500, "cover unavailable", "text/plain")
            return
        if current == "delay-fail-cover":
            time.sleep(6)
            self._send(500, "cover unavailable", "text/plain")
            return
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
    if mode() == "delay-chapters" and ("KosuChapters" in query or "KosuFetchChapters" in query):
        print("delay chapters", flush=True)
        time.sleep(4)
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
display_num=96
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-reply-status-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-reply-status: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3

ocr() {
  import -window "$win" -crop "$2" "$1"
  tesseract "$1" stdout --psm 6 2>/dev/null | tr '\n' ' '
}

echo delay-chapters >"$mode_file"
xdotool mousemove --window "$win" 140 360 click 1
sleep 1.4
loading_text=$(ocr "$shot_dir/loading.png" "810x56+0+92")
echo "loading OCR: $loading_text"
echo "$loading_text" | grep -qi "Loading" || {
  echo "check-reply-status: cover reply cleared Loading" >&2
  exit 1
}
sleep 4.2
import -window "$win" "$shot_dir/chapters.png"

# Reopen the library with letter tiles, then fail the cover after the reader is open.
xdotool mousemove --window "$win" 740 46 click 1
sleep 1.2
echo fail >"$mode_file"
# Refresh so missing covers stay missing.
xdotool mousemove --window "$win" 620 46 click 1
sleep 1.6
echo delay-fail-cover >"$mode_file"
xdotool mousemove --window "$win" 140 360 click 1
sleep 1.8
import -window "$win" "$shot_dir/chapters-before-reader.png"
xdotool mousemove --window "$win" 240 430 click 1
sleep 1.4
# Default reading direction is rtl, so the left third turns forward.
for _ in 1 2 3 4; do
  xdotool mousemove --window "$win" 80 540 click 1
  sleep 0.7
done
sleep 0.4
end_before=$(ocr "$shot_dir/reader-end-before.png" "810x80+0+980")
echo "end before OCR: $end_before"
echo "$end_before" | grep -qi "End of chapter" || {
  echo "check-reply-status: reader never showed End of chapter" >&2
  exit 1
}
sleep 6.2
end_after=$(ocr "$shot_dir/reader-end-after.png" "810x80+0+980")
echo "end after OCR: $end_after"
echo "$end_after" | grep -qi "End of chapter" || {
  echo "check-reply-status: cover failure replaced the reader status" >&2
  exit 1
}
if echo "$end_after" | grep -qiE "reach|network|failed|Suwayomi"; then
  echo "check-reply-status: cover failure appeared on the reader" >&2
  exit 1
fi

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Reply status check passed"
