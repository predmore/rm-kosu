#!/bin/sh
# The library's continue card reopens the last chapter and page in one tap,
# survives a restart, offers the next chapter, and Close returns home.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "check-continue: missing $1" >&2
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

data="$root/data/continue-check"
rm -rf "$data"
mkdir -p "$data/store"
qml_log="$data/qml.log"
shot_dir=${KOSU_CONTINUE_SHOTS:-"$root/dist/continue-check"}
mkdir -p "$shot_dir"
: >"$qml_log"

go build -o "$data/kosu-backend" ./cmd/kosu-backend

cat >"$data/harness.qml" <<QML
import QtQuick 2.5
import QtQuick.Window 2.2

Window {
    visible: true
    width: 810
    height: 1080
    title: "Kosu continue check"
    property string last: ""
    Loader {
        id: ui
        anchors.fill: parent
        source: "file://$root/app/ui/main.qml"
    }
    Timer {
        interval: 100
        repeat: true
        running: true
        onTriggered: {
            var app = ui.item
            if (!app || app.busy)
                return
            var line = "STATE " + app.screen
            if (app.screen === "reader")
                line += " " + app.reader.chapter_id + ":" + app.reader.page
            if (app.screen === "library")
                line += " " + (app.resume ? app.resume.state + " " + app.resume.chapter_id + ":" + (app.resume.index + 1) + (app.resume.unavailable ? " unavailable" : "") : "none")
            line += " |" + app.statusText
            if (line !== last) {
                last = line
                console.log(line)
            }
        }
    }
}
QML

mock_pid=""
backend_pid=""
qml_pid=""
xvfb_pid=""
stop() {
  if [ -n "$1" ]; then
    kill "$1" 2>/dev/null || true
    wait "$1" 2>/dev/null || true
  fi
}
cleanup() {
  for pid in $qml_pid $mock_pid $backend_pid $xvfb_pid; do
    kill "$pid" 2>/dev/null || true
  done
}
trap cleanup EXIT INT TERM

fail() {
  echo "check-continue: $1" >&2
  cat "$qml_log" >&2
  exit 1
}

rpc() {
  curl -sf -X POST http://127.0.0.1:8765/rpc -d "$1" | grep -q '"ok":true' || fail "rpc failed: $1"
}

start_mock() {
  python3 tools/mock-suwayomi.py 4567 >>"$data/mock.log" 2>&1 &
  mock_pid=$!
  sleep 0.5
}

start_backend() {
  stop "$backend_pid"
  "$data/kosu-backend" --http 127.0.0.1:8765 --data "$data/store" >>"$data/backend.log" 2>&1 &
  backend_pid=$!
  i=0
  while [ "$i" -lt 40 ]; do
    curl -sf http://127.0.0.1:8765/health >/dev/null && return
    i=$((i + 1))
    sleep 0.25
  done
  fail "backend did not start"
}

export QML2_IMPORT_PATH="$root/desktop"
export QT_LOGGING_TO_CONSOLE=1
export QT_ASSUME_STDERR_HAS_CONSOLE=1
display_num=87
while [ -e "/tmp/.X11-unix/X$display_num" ]; do
  display_num=$((display_num + 1))
done
Xvfb ":$display_num" -screen 0 1024x1280x24 >"$data/xvfb.log" 2>&1 &
xvfb_pid=$!
sleep 0.3
export DISPLAY=":$display_num"

stop_app() {
  if grep -Eiq "is not a type|unavailable:|does not exist|ReferenceError|TypeError|Binding loop" "$qml_log"; then
    fail "QML error"
  fi
  stop "$qml_pid"
  qml_pid=""
}

launch() {
  stop_app
  qmlscene "$data/harness.qml" >"$qml_log" 2>&1 &
  qml_pid=$!
  i=0
  win=""
  while [ "$i" -lt 40 ] && [ -z "$win" ]; do
    sleep 0.2
    win=$(xdotool search --name "Kosu continue check" 2>/dev/null | head -n 1 || true)
    i=$((i + 1))
  done
  [ -n "$win" ] || fail "preview window missing"
  xdotool windowmove "$win" 40 40 || true
}

expect() {
  i=0
  while [ "$i" -lt 50 ]; do
    if grep "STATE" "$qml_log" | tail -n 1 | grep -q "STATE $1"; then
      echo "ok: $1"
      sleep 0.3
      return
    fi
    i=$((i + 1))
    sleep 0.2
  done
  fail "expected $1"
}

tap() {
  xdotool mousemove --window "$win" "$1" "$2" click 1
}

close_reader() {
  tap 405 540
  sleep 0.4
  tap 726 46
}

start_mock
start_backend
rpc '{"op":"save_server","base_url":"http://127.0.0.1:4567","auth_mode":"none"}'

# Nothing read yet: no card.
launch
expect "library none"
stop_app

# Read to page 2 of chapter 3, then restart.
rpc '{"op":"chapters","manga_id":11}'
rpc '{"op":"open","manga_id":11,"chapter_id":103}'
rpc '{"op":"turn","delta":1}'
start_backend
launch
expect "library resume 103:2"
import -window "$win" "$shot_dir/home.png"
convert "$shot_dir/home.png" -crop "470x110+125+118" +repage -resize 200% "$shot_dir/card.png"
text=$(tesseract "$shot_dir/card.png" stdout --psm 6 2>/dev/null | tr '\n' ' ')
echo "card OCR: $text"
echo "$text" | grep -qi "Harbor" || fail "card has no title"
echo "$text" | grep -q "2/4" || fail "card has no page"

# One tap opens the saved page. Close returns to the library.
tap 690 172
expect "reader 103:2"
tap 730 540
expect "reader 103:3"
close_reader
expect "library resume 103:3"

# Opening from the chapter list still closes to the chapter list.
tap 140 600
expect "chapters"
tap 87 136
expect "reader 103:3"
close_reader
expect "chapters"
stop_app

# A finished chapter offers the next one. A filter does not hide the card.
rpc '{"op":"open","manga_id":11,"chapter_id":101}'
rpc '{"op":"turn","delta":1}'
rpc '{"op":"turn","delta":1}'
rpc '{"op":"close_chapter"}'
rpc '{"op":"settings","sort":"title","category_id":2}'
launch
expect "library next 102:1"
import -window "$win" "$shot_dir/next.png"
stop_app

# Offline: an undownloaded chapter explains itself and stays on the library.
stop "$mock_pid"
mock_pid=""
start_backend
launch
expect "library next 102:1 unavailable"
tap 300 172
expect "library next 102:1 unavailable |This chapter isn't downloaded"
import -window "$win" "$shot_dir/offline.png"
stop_app

# Offline: a downloaded chapter opens.
start_mock
rpc '{"op":"open","manga_id":11,"chapter_id":102}'
stop "$mock_pid"
mock_pid=""
start_backend
launch
expect "library resume 102:1 |"
tap 300 172
expect "reader 102:1"
close_reader
expect "library resume 102:1"

stop_app
echo "Continue check passed"
