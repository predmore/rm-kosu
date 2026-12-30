#!/bin/sh
# Open Harbor with a delayed cover, switch to Tideway, and confirm the late
# Harbor reply does not replace Tideway's chapter cover.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-chapter-cover: missing $1" >&2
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
need go

data="$root/data/chapter-cover-check"
rm -rf "$data"
mkdir -p "$data"
mode_file=/tmp/kosu-chapter-cover-mode
echo fail >"$mode_file"
mock_log=/tmp/kosu-chapter-cover-mock.log
qml_log=/tmp/kosu-chapter-cover-qml.log
backend_log=/tmp/kosu-chapter-cover-backend.log
shot_dir=${KOSU_COVER_SHOTS:-"$root/dist/chapter-cover-check"}
mkdir -p "$shot_dir"

python3 - "$root/tools/mock-suwayomi.py" "$mode_file" >"$mock_log" 2>&1 <<'PY' &
import importlib.util
import sys
import time

mock_path, mode_file = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("mock", mock_path)
mock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mock)

state = {"harbor_covers": 0}
orig_get = mock.Handler.do_GET
orig_post = mock.Handler.do_POST

def mode():
    try:
        return open(mode_file).read().strip()
    except Exception:
        return "ok"

def do_GET(self):
    if self.path.startswith("/api/v1/manga/"):
        parts = self.path.split("/")
        manga_id = int(parts[4]) if len(parts) > 4 and parts[4].isdigit() else 11
        current = mode()
        print("cover", manga_id, current, flush=True)
        if current == "fail":
            self._send(500, "cover unavailable", "text/plain")
            return
        if current == "delay-harbor" and manga_id == 11:
            state["harbor_covers"] += 1
            print("harbor cover request", state["harbor_covers"], flush=True)
            if state["harbor_covers"] == 1:
                time.sleep(6)
        return orig_get(self)
    return orig_get(self)

def do_POST(self):
    # Keep the cover request ahead of Harbor's chapter reply so the first
    # Harbor thumbnail GET is the delayed cover op.
    length = int(self.headers.get("Content-Length", "0"))
    raw = self.rfile.read(length)
    self.rfile = __import__("io").BytesIO(raw)
    try:
        payload = __import__("json").loads(raw.decode("utf-8") or "{}")
    except Exception:
        payload = {}
    query = payload.get("query") or ""
    variables = payload.get("variables") or {}
    manga_id = int(variables.get("id") or variables.get("mangaId") or 0)
    if mode() == "delay-harbor" and manga_id == 11 and ("KosuChapters" in query or "KosuFetchChapters" in query):
        time.sleep(1)
    return orig_post(self)

mock.Handler.do_GET = do_GET
mock.Handler.do_POST = do_POST
mock.ThreadingHTTPServer(("127.0.0.1", 4567), mock.Handler).serve_forever()
PY
mock_pid=$!

go run ./cmd/kosu-backend --http 127.0.0.1:8765 --data "$data" >"$backend_log" 2>&1 &
backend_pid=$!
qml_pid=""
cleanup() {
  pkill -f "kosu-backend --http 127.0.0.1:8765" 2>/dev/null || true
  kill "$qml_pid" "$mock_pid" "$backend_pid" 2>/dev/null || true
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
# xvfb-run leaves DISPLAY set for child processes started with -a only for its command.
# Start a dedicated server so xdotool and import can share it.
display_num=97
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >/tmp/kosu-chapter-cover-xvfb.log 2>&1 &
xvfb_pid=$!
trap 'cleanup; kill "$xvfb_pid" 2>/dev/null || true' EXIT INT TERM
sleep 0.3
export DISPLAY=":$display_num"
qmlscene "$root/desktop/preview.qml" >"$qml_log" 2>&1 &
qml_pid=$!
sleep 2.2
win=$(xdotool search --name "Kosu desktop preview" | head -n 1)
if [ -z "$win" ]; then
  echo "check-chapter-cover: preview window missing" >&2
  cat "$qml_log" >&2
  exit 1
fi
xdotool windowmove "$win" 40 40 || true
sleep 0.3
import -window "$win" "$shot_dir/library.png"

echo delay-harbor >"$mode_file"
# Harbor is the first Shonen cell.
xdotool mousemove --window "$win" 140 440 click 1
sleep 2.2
import -window "$win" "$shot_dir/harbor.png"
# Library, then Tideway on the second Shonen row.
xdotool mousemove --window "$win" 740 46 click 1
sleep 1.4
xdotool mousemove --window "$win" 140 780 click 1
sleep 1.4
import -window "$win" "$shot_dir/tideway-before.png"
sleep 6.5
import -window "$win" "$shot_dir/tideway-after.png"

python3 - "$shot_dir/tideway-before.png" "$shot_dir/tideway-after.png" "$shot_dir/harbor.png" <<'PY'
import subprocess
import sys

def pixel(path, x, y):
    out = subprocess.check_output(
        ["convert", path, "-format", f"%[pixel:p{{{x},{y}}}]", "info:"],
        text=True,
    ).strip()
    if out.startswith("srgb(") or out.startswith("rgb("):
        body = out[out.find("(") + 1 : out.find(")")]
        parts = [int(float(p)) for p in body.split(",")]
        return tuple(parts[:3])
    raise SystemExit(f"unreadable pixel {out} from {path}")

def dist(a, b):
    return sum((x - y) ** 2 for x, y in zip(a, b)) ** 0.5

# Chapter header cover is at pad 28, below the 92px bar and the Continue/Save row.
sample = (82, 230)
harbor_ink = (36, 58, 74)
tideway_ink = (48, 46, 78)
harbor = pixel(sys.argv[3], *sample)
before = pixel(sys.argv[1], *sample)
after = pixel(sys.argv[2], *sample)
print("harbor", harbor, "tideway-before", before, "tideway-after", after)
if dist(harbor, harbor_ink) > 40:
    raise SystemExit(f"Harbor chapter cover was not Harbor ink: {harbor}")
if dist(before, tideway_ink) > 40:
    raise SystemExit(f"Tideway chapter cover was not Tideway ink before the late reply: {before}")
if dist(after, tideway_ink) > 40:
    raise SystemExit(f"late Harbor cover replaced Tideway's chapter cover: {after}")
if dist(after, harbor_ink) <= dist(after, tideway_ink):
    raise SystemExit(f"Tideway chapter cover matched Harbor after the late reply: {after}")
print("chapter cover stayed with the manga on screen")
PY

if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
  cat "$qml_log"
  exit 1
fi
echo "Chapter cover check passed"
