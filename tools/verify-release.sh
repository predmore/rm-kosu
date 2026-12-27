#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"
version=$(tr -d '[:space:]' < VERSION)
pkgrel=0

need() {
  if [ ! -f "$1" ]; then
    echo "missing $1" >&2
    exit 1
  fi
}

need dist/rm-kosu-aarch64.tar.gz
need dist/rm-kosu-armv7.tar.gz
need "dist/rm-kosu-${version}-r${pkgrel}.aarch64.apk"
need "dist/rm-kosu-${version}-r${pkgrel}.armv7.apk"
need dist/VELBUILD
need dist/SHA256SUMS

check_tarball() {
  archive=$1
  tmp=$(mktemp -d)
  tar -tzf "$archive" | grep -qx 'kosu/manifest.json'
  tar -tzf "$archive" | grep -qx 'kosu/resources.rcc'
  tar -tzf "$archive" | grep -qx 'kosu/backend/entry'
  tar -xzf "$archive" -C "$tmp"
  test -x "$tmp/kosu/backend/entry"
  python3 - "$tmp/kosu/manifest.json" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1]))
assert manifest["id"] == "rm-kosu"
assert manifest["loadsBackend"] is True
assert manifest["entry"] == "/ui/main.qml"
PY
  rm -rf "$tmp"
}

check_tarball dist/rm-kosu-aarch64.tar.gz
check_tarball dist/rm-kosu-armv7.tar.gz

python3 - "$version" <<'PY'
import pathlib, sys
version = sys.argv[1]
text = pathlib.Path("dist/VELBUILD").read_text()
assert f"pkgver={version}" in text
assert 'pkgname=rm-kosu' in text
assert 'arch="aarch64 armv7"' in text
assert 'depends="appload"' in text
assert "rm-kosu-aarch64.tar.gz" in text
assert "rm-kosu-armv7.tar.gz" in text
assert "@VERSION@" not in text
assert "@SHA512_" not in text
PY

(cd dist && sha256sum -c SHA256SUMS)

apk_bin=${APK:-}
if [ -z "$apk_bin" ]; then
  if command -v apk >/dev/null 2>&1; then
    apk_bin=$(command -v apk)
  elif [ -x /tmp/apk-extract/sbin/apk.static ]; then
    apk_bin=/tmp/apk-extract/sbin/apk.static
  fi
fi

check_apk() {
  archive=$1
  arch=$2
  tmp=$(mktemp -d)
  if [ -n "$apk_bin" ]; then
    "$apk_bin" verify --allow-untrusted "$archive"
    (
      cd "$tmp"
      "$apk_bin" --allow-untrusted extract "$root/$archive"
    )
  else
    python3 - "$archive" "$tmp" <<'PY'
import gzip, io, sys, tarfile, zlib
from pathlib import Path
data = Path(sys.argv[1]).read_bytes()
off = 0
payloads = []
while off < len(data):
    dec = zlib.decompressobj(16 + zlib.MAX_WBITS)
    payload = dec.decompress(data[off:])
    unused = dec.unused_data
    consumed = len(data) - off - len(unused)
    payloads.append(payload)
    off += consumed
control = tarfile.open(fileobj=io.BytesIO(payloads[0] + b"\0" * 1024))
pkginfo = control.extractfile(".PKGINFO").read().decode()
Path(sys.argv[2], "PKGINFO").write_text(pkginfo)
data_tar = tarfile.open(fileobj=io.BytesIO(payloads[-1]))
data_tar.extractall(sys.argv[2])
PY
  fi
  test -f "$tmp/home/root/xovi/exthome/appload/kosu/manifest.json"
  test -x "$tmp/home/root/xovi/exthome/appload/kosu/backend/entry"
  if [ -f "$tmp/PKGINFO" ]; then
    grep -q "^arch = ${arch}$" "$tmp/PKGINFO"
  else
    python3 - "$archive" "$arch" <<'PY'
import io, sys, tarfile, zlib
from pathlib import Path
data = Path(sys.argv[1]).read_bytes()
dec = zlib.decompressobj(16 + zlib.MAX_WBITS)
payload = dec.decompress(data)
control = tarfile.open(fileobj=io.BytesIO(payload + b"\0" * 1024))
pkginfo = control.extractfile(".PKGINFO").read().decode()
assert f"arch = {sys.argv[2]}" in pkginfo
assert "pkgname = rm-kosu" in pkginfo
assert "depend = appload" in pkginfo
PY
  fi
  rm -rf "$tmp"
}

check_apk "dist/rm-kosu-${version}-r${pkgrel}.aarch64.apk" aarch64
check_apk "dist/rm-kosu-${version}-r${pkgrel}.armv7.apk" armv7

echo "release artifacts look complete for $version"
