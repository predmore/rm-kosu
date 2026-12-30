#!/bin/sh
# A late page reply must not reopen the reader, and a reader retry must hide the old badge.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-reader-race: missing $1" >&2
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

data="$root/data/reader-race-check"
rm -rf "$data"
mkdir -p "$data"
mode_file=/tmp/kosu-reader-race-mode
echo ok >"$mode_file"
mock_log=/tmp/kosu-reader-race-mock.log
qml_log=/tmp/kosu-reader-race-qml.log
backend_log=/tmp/kosu-reader-race-backend.log
shot_dir=${KOSU_READER_SHOTS:-"$root/dist/reader-race-check"}
mkdir -p "$shot_dir"

python3 - "$root/tools/mock-suwayomi.py" "$mode_file" >"$mock_log" 2>&1 <<'PY' &
import importlib.util
import sys
import time

mock_path, mode_file = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("mock", mock_path)
mock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mock)
orig_get = mock.Handler.do_GET

def mode():
    try:
        return open(mode_file).read().strip()
    except Exception:
        return "ok"

def do_GET(self):
    if self.path.startswith("/api/v1/page/"):
        parts = self.path.split("?")[0].split("/")
        page_index = int(parts[-1]) if parts[-1].isdigit() else 0
        current = mode()
        # Harbor Lights is chapter 103 and has 4 pages. Index 3 is the last page,
        # which prefetch does not download when the chapter opens.
        if page_index == 3 and current == "delay-last":
            print("delay last page", flush=True)
            time.sleep(5)
        if page_index == 2 and current == "delay-prev":
            print("delay previous page", flush=True)
            time.sleep(5)
        if page_index == 3 and current == "fail-last":
            print("fail last page", flush=True)
            self._send(500, "page unavailable", "text/plain")
            return
        return orig_get(self)
    return orig_get(self)

mock.Handler.do_GET = do_GET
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
display_num=92
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-reader-race-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-reader-race: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3

ocr_full() {
  import -window "$win" "$1"
  tesseract "$1" stdout --psm 6 2>/dev/null | tr '\n' ' '
}

open_harbor_lights() {
  xdotool mousemove --window "$win" 140 440 click 1
  sleep 1.6
  xdotool mousemove --window "$win" 240 410 click 1
  sleep 1.8
  # Center tap shows the reader footer.
  xdotool mousemove --window "$win" 400 540 click 1
  sleep 0.4
}

echo delay-last >"$mode_file"
open_harbor_lights
import -window "$win" "$shot_dir/reader-open.png"
# Next waits on prefetch of the delayed last page.
xdotool mousemove --window "$win" 700 1020 click 1
sleep 0.4
xdotool mousemove --window "$win" 700 46 click 1
sleep 6.0
after_close=$(ocr_full "$shot_dir/after-close.png")
echo "after close OCR: $after_close"
echo "$after_close" | grep -qi "Harbor Lights" || {
  echo "check-reader-race: late page reply left the chapter screen" >&2
  exit 1
}
if echo "$after_close" | grep -qiE "BOTTOM|1 / 4|Close"; then
  echo "check-reader-race: late page reply reopened the reader" >&2
  exit 1
fi

# Reach the end of the chapter, then make Previous download slowly.
echo ok >"$mode_file"
xdotool mousemove --window "$win" 240 410 click 1
sleep 2.2
xdotool mousemove --window "$win" 400 540 click 1
sleep 0.3
for _ in 1 2 3 4; do
  xdotool mousemove --window "$win" 700 1020 click 1
  sleep 0.8
done
import -window "$win" -crop "810x90+0+860" "$shot_dir/reader-end-badge.png"
end_text=$(tesseract "$shot_dir/reader-end-badge.png" stdout --psm 6 2>/dev/null | tr '\n' ' ')
echo "reader end OCR: $end_text"
echo "$end_text" | grep -qi "End of chapter" || {
  echo "check-reader-race: reader never showed End of chapter" >&2
  exit 1
}
find "$data" -name '0002.*' -delete
echo delay-prev >"$mode_file"
xdotool mousemove --window "$win" 110 1020 click 1
sleep 0.8
import -window "$win" "$shot_dir/reader-retry.png"
import -window "$win" -crop "810x90+0+860" "$shot_dir/reader-retry-badge.png"
retry_text=$(tesseract "$shot_dir/reader-retry-badge.png" stdout --psm 6 2>/dev/null | tr '\n' ' ')
echo "reader retry OCR: $retry_text"
if echo "$retry_text" | grep -qi "End of chapter"; then
  echo "check-reader-race: reader turn kept the previous message" >&2
  exit 1
fi
if echo "$retry_text" | grep -qi "Loading"; then
  echo "check-reader-race: reader retry flashed Loading" >&2
  exit 1
fi

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Reader race check passed"
