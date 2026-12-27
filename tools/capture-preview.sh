#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"
out=${1:-"$root/dist/preview"}
mkdir -p "$out"
data="$root/data/preview-capture"
rm -rf "$data"
mkdir -p "$data"
python3 tools/mock-suwayomi.py 4567 >/tmp/kosu-mock.log 2>&1 &
mock_pid=$!
go run ./cmd/kosu-backend --http 127.0.0.1:8765 --data "$data" >/tmp/kosu-backend.log 2>&1 &
backend_pid=$!
xvfb_pid=""
qml_pid=""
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
export QML2_IMPORT_PATH="$root/desktop"
Xvfb :98 -screen 0 810x1080x24 >/tmp/kosu-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
DISPLAY=:98 qmlscene "$root/desktop/preview.qml" >/tmp/kosu-qml.log 2>&1 &
qml_pid=$!
sleep 1.2
DISPLAY=:98 scrot "$out/setup.png"
kill "$qml_pid" 2>/dev/null || true
curl -sf -X POST http://127.0.0.1:8765/rpc -d '{"op":"save_server","base_url":"http://127.0.0.1:4567","auth_mode":"none"}' >/dev/null
DISPLAY=:98 qmlscene "$root/desktop/preview.qml" >/tmp/kosu-qml.log 2>&1 &
qml_pid=$!
sleep 2
DISPLAY=:98 scrot "$out/library.png"
DISPLAY=:98 xdotool mousemove 140 280 click 1
sleep 1.4
DISPLAY=:98 scrot "$out/chapters.png"
DISPLAY=:98 xdotool mousemove 240 430 click 1
sleep 1.4
DISPLAY=:98 scrot "$out/reader.png"
echo "wrote $out"
