#!/bin/sh
# Launching with a saved server must never show the connection screen.
# Logged-out launches, failed sessions, and Setup still open it, and a
# backend that never answers leaves a way out.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-startup: missing $1" >&2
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

data="$root/data/startup-check"
rm -rf "$data"
mkdir -p "$data/store" "$data/imports/net/asivery/AppLoad"
mode_file="$data/mode"
echo ok >"$mode_file"
qml_log="$data/qml.log"
shot_dir=${KOSU_STARTUP_SHOTS:-"$root/dist/startup-check"}
mkdir -p "$shot_dir"

go build -o "$data/kosu-backend" ./cmd/kosu-backend

# Mock Suwayomi on 4567 and a proxy on 8765 in front of the backend on 8766.
# The mode file delays, holds, or breaks replies.
cat >"$data/servers.py" <<'PY'
import importlib.util
import json
import sys
import threading
import time
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

mock_path, mode_file = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("mock", mock_path)
mock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mock)
orig_post = mock.Handler.do_POST

def mode():
    with open(mode_file) as f:
        return f.read().strip()

def do_POST(self):
    if mode() == "reject":
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        self._send(401, "unauthorized", "text/plain")
        return
    return orig_post(self)

mock.Handler.do_POST = do_POST

class Proxy(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        op = json.loads(raw).get("op")
        if mode() == "hold-" + op:
            while mode() in ("hold-" + op, "hold-earlier"):
                time.sleep(0.1)
        if mode() == "garbage-" + op:
            body = b"not json"
        else:
            conn = HTTPConnection("127.0.0.1", 8766)
            conn.request("POST", "/rpc", body=raw)
            body = conn.getresponse().read()
            conn.close()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except OSError:
            pass

ThreadingHTTPServer.daemon_threads = True
server = ThreadingHTTPServer(("127.0.0.1", 4567), mock.Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
ThreadingHTTPServer(("127.0.0.1", 8765), Proxy).serve_forever()
PY

# Same stub as the desktop preview. With "drop", the first request is lost
# and the backend's own greeting arrives on type 100, as AppLoad can do.
# With "flaky", the first request fails only after a retry is sent.
cp "$root/desktop/net/asivery/AppLoad/qmldir" "$data/imports/net/asivery/AppLoad/"
cat >"$data/stub.qml" <<'QML'
import QtQuick 2.5

Item {
    id: stub
    property string applicationID: ""
    property bool drop: DROP
    property bool flaky: FLAKY
    property int held: 0
    signal messageReceived(int type, string contents)

    function sendMessage(type, contents) {
        var replyType = type + 1000
        if (stub.flaky) {
            stub.flaky = false
            stub.held = replyType
            return
        }
        if (stub.held) {
            stub.messageReceived(stub.held, "not json")
            stub.messageReceived(stub.held, "{\"ok\":false,\"error\":\"network\"}")
            stub.held = 0
        }
        if (stub.drop) {
            stub.drop = false
            replyType = 100
        }
        var xhr = new XMLHttpRequest()
        xhr.open("POST", "http://127.0.0.1:8765/rpc")
        xhr.setRequestHeader("Content-Type", "application/json")
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE)
                stub.messageReceived(replyType, xhr.responseText || "{\"ok\":false,\"error\":\"network\"}")
        }
        xhr.send(contents)
    }

    function terminate() {
    }
}
QML

# Logs every screen the app shows, so a one-frame flash is caught.
cat >"$data/harness.in" <<QML
import QtQuick 2.5
import QtQuick.Window 2.2

Window {
    visible: true
    width: 810
    height: 1080
    title: "Kosu startup check"
    Loader {
        id: ui
        anchors.fill: parent
        source: "file://$root/app/ui/main.qml"
        onLoaded: {
            console.log("SCREEN=" + ui.item.screen)
            ui.item.screenChanged.connect(function() {
                console.log("SCREEN=" + ui.item.screen)
            })
            ui.item.statusTextChanged.connect(function() {
                console.log("STATUS=" + ui.item.statusText)
            })
            ui.item.close.connect(function() { Qt.quit() })
            if (SHORT)
                ui.item.startupTimeout = 1000
        }
    }
}
QML

python3 "$data/servers.py" "$root/tools/mock-suwayomi.py" "$mode_file" >"$data/servers.log" 2>&1 &
servers_pid=$!
backend_pid=""
qml_pid=""
xvfb_pid=""
cleanup() {
  for pid in $qml_pid $servers_pid $backend_pid $xvfb_pid; do
    kill "$pid" 2>/dev/null || true
  done
}
trap cleanup EXIT INT TERM

fail() {
  echo "check-startup: $1" >&2
  cat "$qml_log" >&2 2>/dev/null || true
  exit 1
}

rpc() {
  curl -sf -X POST http://127.0.0.1:8766/rpc -d "$1" | grep -q '"ok":true' || fail "rpc failed: $1"
}

stop_backend() {
  if [ -n "$backend_pid" ]; then
    kill "$backend_pid" 2>/dev/null || true
    wait "$backend_pid" 2>/dev/null || true
    backend_pid=""
  fi
}

start_backend() {
  stop_backend
  "$data/kosu-backend" --http 127.0.0.1:8766 --data "$data/store" >>"$data/backend.log" 2>&1 &
  backend_pid=$!
  i=0
  while [ "$i" -lt 40 ]; do
    if curl -sf http://127.0.0.1:8766/health >/dev/null && curl -sf -X POST http://127.0.0.1:8765/rpc -d '{"op":"hello"}' >/dev/null; then
      return
    fi
    i=$((i + 1))
    sleep 0.25
  done
  fail "backend did not start"
}

export QML2_IMPORT_PATH="$data/imports"
export QT_LOGGING_TO_CONSOLE=1
export QT_ASSUME_STDERR_HAS_CONSOLE=1
display_num=88
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >"$data/xvfb.log" 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"

stop_app() {
  if [ -n "$qml_pid" ]; then
    if grep -Eiq "is not a type|unavailable|does not exist|ReferenceError|TypeError" "$qml_log"; then
      fail "QML error"
    fi
    kill "$qml_pid" 2>/dev/null || true
    wait "$qml_pid" 2>/dev/null || true
    qml_pid=""
  fi
}

wait_screen() {
  i=0
  while [ "$i" -lt 60 ]; do
    if grep -q "SCREEN=$1\$" "$qml_log"; then
      return
    fi
    i=$((i + 1))
    sleep 0.2
  done
  fail "never reached $1"
}

launch() {
  stop_app
  echo "$1" >"$mode_file"
  shift
  drop=false
  flaky=false
  [ "${1:-}" = flaky ] && flaky=true
  short=false
  [ "${1:-}" = drop ] && drop=true
  [ "${1:-}" = short ] || [ "${1:-}" = flaky ] && short=true
  sed "s/DROP/$drop/; s/FLAKY/$flaky/" "$data/stub.qml" >"$data/imports/net/asivery/AppLoad/AppLoad.qml"
  sed "s/SHORT/$short/" "$data/harness.in" >"$data/harness.qml"
  qmlscene "$data/harness.qml" >"$qml_log" 2>&1 &
  qml_pid=$!
  i=0
  win=""
  while [ "$i" -lt 40 ] && [ -z "$win" ]; do
    sleep 0.2
    win=$(xdotool search --name "Kosu startup check" 2>/dev/null | head -n 1 || true)
    i=$((i + 1))
  done
  [ -n "$win" ] || fail "preview window missing"
  xdotool windowmove "$win" 40 40 || true
}

screens() {
  sed -n 's/.*SCREEN=//p' "$qml_log" | tr '\n' ' ' | sed 's/ $//'
}

expect_screens() {
  got=$(screens)
  echo "$1: $got"
  [ "$got" = "$2" ] || fail "$1 showed '$got', expected '$2'"
}

ocr() {
  sleep 0.5
  import -window "$win" "$shot_dir/$1.png"
  text=$(tesseract "$shot_dir/$1.png" stdout --psm 6 2>/dev/null | tr '\n' ' ')
  echo "$1 OCR: $text"
}

expect_text() {
  echo "$text" | grep -qiE "$1" || fail "expected '$1' on screen"
}

ocr_button() {
  convert "$shot_dir/$1.png" -crop "170x50+$(($2 - 85))+595" +repage -resize 300% "$shot_dir/$1-button.png"
  text=$(tesseract "$shot_dir/$1-button.png" stdout --psm 7 2>/dev/null | tr '\n' ' ')
  echo "$1 button OCR: $text"
}

tap() {
  xdotool mousemove --window "$win" "$1" "$2" click 1
}

start_backend

# Logged out: the connection screen opens.
launch ok
wait_screen setup
ocr logged-out
expect_text "Connect to your"
expect_screens "logged out" "startup setup"

# Saved server: loading, then the library, with no connection screen.
stop_app
rpc '{"op":"save_server","base_url":"http://127.0.0.1:4567","auth_mode":"none"}'
start_backend
launch hold-library
sleep 1
ocr loading
expect_text "Loading"
if echo "$text" | grep -qiE "Connect|Server address"; then
  fail "connection screen showed while the library loaded"
fi
echo ok >"$mode_file"
wait_screen library
ocr library
expect_text "Harbor"
expect_screens "saved server" "startup library"

# Setup from the library still opens the connection screen.
tap 740 46
wait_screen setup
ocr reconnect
expect_text "Connect to your"
expect_screens "reconnect" "startup library setup"

# AppLoad can drop the first request; the backend's greeting is enough.
launch ok drop
wait_screen library
expect_screens "dropped hello" "startup library"

# A slow library offers Setup and still opens the library when it arrives.
launch hold-library short
sleep 1.5
ocr slow-library
expect_text "longer than expected"
ocr_button slow-library 405
expect_text "Setup"
echo ok >"$mode_file"
wait_screen library
expect_screens "slow library" "startup library"

# Choosing Setup during a slow load keeps Setup open after the reply.
launch hold-library short
sleep 2
tap 405 620
wait_screen setup
echo ok >"$mode_file"
sleep 1.5
ocr slow-setup
expect_text "Connect to your"
expect_screens "setup during slow load" "startup setup"

# A backend that never greets offers a retry. The first request stays held.
launch hold-hello short
sleep 1.5
ocr silent
expect_text "longer than expected"
ocr_button silent 300
expect_text "Try again"
ocr_button silent 510
expect_text "Setup"
echo hold-earlier >"$mode_file"
tap 300 620
wait_screen library
expect_screens "retry after silence" "startup library"
echo ok >"$mode_file"

# A failed first request does not cancel the retry.
launch ok flaky
sleep 2
tap 300 620
wait_screen library
expect_screens "failed request before retry" "startup library"

# Choosing Setup before any greeting keeps Setup open after the greeting.
launch hold-hello short
sleep 2
tap 510 620
wait_screen setup
echo ok >"$mode_file"
sleep 1.5
expect_screens "setup before greeting" "startup setup"

# Exit works while waiting.
launch hold-hello
sleep 0.5
tap 77 46
sleep 1
if xdotool search --name "Kosu startup check" >/dev/null 2>&1; then
  fail "Exit left the startup screen open"
fi

# Unreadable replies fall back to the connection screen.
launch garbage-library
wait_screen setup
grep -q "STATUS=Kosu could not start" "$qml_log" || fail "unreadable reply had no message"
expect_screens "unreadable reply" "startup setup"

# A rejected session with no cached library opens the filled-in form.
stop_app
rm -f "$data/store/library.json"
echo ok >"$mode_file"
start_backend
launch reject
wait_screen setup
ocr rejected
expect_text "rejected"
expect_text "127.0.0.1"
expect_screens "rejected session" "startup setup"

# A backend that is gone also falls back to the connection screen.
stop_app
stop_backend
launch ok
wait_screen setup
expect_screens "missing backend" "startup setup"

stop_app
echo "Startup check passed"
