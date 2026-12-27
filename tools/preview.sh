#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"
data=${KOSU_DATA:-"$root/data/preview"}
mkdir -p "$data"
python3 tools/mock-suwayomi.py 4567 &
mock_pid=$!
go run ./cmd/kosu-backend --http 127.0.0.1:8765 --data "$data" &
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
export QML2_IMPORT_PATH="$root/desktop"
if [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
  qmlscene "$root/desktop/preview.qml"
else
  xvfb-run -a qmlscene "$root/desktop/preview.qml"
fi
