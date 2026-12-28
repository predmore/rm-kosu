#!/bin/sh
# A long chapter-screen title must stay on one line so the author remains readable.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-chapter-title: missing $1" >&2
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

data="$root/data/chapter-title-check"
rm -rf "$data"
mkdir -p "$data"
mock_log=/tmp/kosu-chapter-title-mock.log
qml_log=/tmp/kosu-chapter-title-qml.log
backend_log=/tmp/kosu-chapter-title-backend.log
shot_dir=${KOSU_TITLE_SHOTS:-"$root/dist/chapter-title-check"}
mkdir -p "$shot_dir"

python3 - "$root/tools/mock-suwayomi.py" >"$mock_log" 2>&1 <<'PY' &
import importlib.util
import sys

mock_path = sys.argv[1]
spec = importlib.util.spec_from_file_location("mock", mock_path)
mock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mock)
for manga in mock.MANGAS:
    if manga["id"] == 11:
        manga["title"] = "A Very Long Harbor Title That Wraps Across The Header Line"
mock.TITLES[11] = "A Very Long Harbor Title That Wraps Across The Header Line"
for node in mock.LIBRARY["mangas"]["nodes"]:
    if node["id"] == 11:
        node["title"] = mock.TITLES[11]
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
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-chapter-title-xvfb.log 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-chapter-title: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3
xdotool mousemove --window "$win" 140 440 click 1
sleep 1.8
import -window "$win" "$shot_dir/chapters.png"
import -window "$win" -crop "810x92+0+0" "$shot_dir/bar.png"
convert "$shot_dir/chapters.png" -crop "100x44+28+24" +repage -resize 400% "$shot_dir/exit.png"
convert "$shot_dir/chapters.png" -crop "140x44+650+24" +repage -resize 400% "$shot_dir/library.png"
import -window "$win" -crop "620x160+150+160" "$shot_dir/header.png"

python3 - "$shot_dir/bar.png" "$shot_dir/header.png" "$shot_dir/exit.png" "$shot_dir/library.png" <<'PY'
import subprocess
import sys

def ocr(path, psm="6"):
    return subprocess.check_output(
        ["tesseract", path, "stdout", "--psm", psm],
        stderr=subprocess.DEVNULL,
        text=True,
    )

bar = ocr(sys.argv[1])
text = ocr(sys.argv[2])
exit_text = ocr(sys.argv[3], "7")
library_text = ocr(sys.argv[4], "7")
print("bar OCR:", " ".join(bar.split()))
print("header OCR:", " ".join(text.split()))
print("Exit OCR:", " ".join(exit_text.split()))
print("Library OCR:", " ".join(library_text.split()))
if "Exit" not in exit_text:
    raise SystemExit("chapters header lost Exit")
if "Library" not in library_text:
    raise SystemExit("chapters header lost Library")
if "Harbor Title" not in bar and "Long Harbor" not in bar:
    raise SystemExit("chapters header crowded the long title")
if "Mira" not in text or "Chen" not in text:
    raise SystemExit("long title covered the author line")
if "unread" not in text.lower() and "chapter" not in text.lower():
    raise SystemExit("long title covered the chapter count")
print("long chapter title left the header, author, and count readable")
PY

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Chapter title check passed"
