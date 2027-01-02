#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"
data="$root/data/ui-check"
rm -rf "$data"
mkdir -p "$data" "$root/dist"
python3 tools/mock-suwayomi.py 4567 >/tmp/kosu-mock.log 2>&1 &
mock_pid=$!
go run ./cmd/kosu-backend --http 127.0.0.1:8765 --data "$data" >/tmp/kosu-backend.log 2>&1 &
backend_pid=$!
cleanup() {
  pkill -f "kosu-backend --http 127.0.0.1:8765" 2>/dev/null || true
  kill "$mock_pid" "$backend_pid" 2>/dev/null || true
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
set +e
timeout 4 xvfb-run -a qmlscene "$root/desktop/preview.qml" >/tmp/kosu-qml.log 2>&1
status=$?
set -e
# timeout exits 124 after the window has stayed up.
if [ "$status" -ne 0 ] && [ "$status" -ne 124 ]; then
  cat /tmp/kosu-qml.log
  exit 1
fi
if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" /tmp/kosu-qml.log; then
  cat /tmp/kosu-qml.log
  exit 1
fi
echo "UI preview loaded"
cleanup
trap - EXIT INT TERM
if command -v xdotool >/dev/null 2>&1 && command -v import >/dev/null 2>&1 && command -v convert >/dev/null 2>&1 && command -v Xvfb >/dev/null 2>&1; then
  "$root/tools/check-chapter-cover.sh"
  "$root/tools/check-category-scroll.sh"
  "$root/tools/check-library-scroll.sh"
  if command -v tesseract >/dev/null 2>&1; then
    "$root/tools/check-chapter-title.sh"
    "$root/tools/check-reply-overrides.sh"
    "$root/tools/check-reply-status.sh"
    "$root/tools/check-stale-status.sh"
    "$root/tools/check-reader-race.sh"
    "$root/tools/check-startup.sh"
    "$root/tools/check-setup-keyboard.sh"
    "$root/tools/check-reader-taps.sh"
    "$root/tools/check-exit.sh"
    "$root/tools/check-landscape-rotation.sh"
    "$root/tools/check-continue.sh"
  else
    echo "Skipping reply status check; tesseract is missing"
  fi
else
  echo "Skipping preview interaction checks; xdotool, import, convert, or Xvfb is missing"
fi
