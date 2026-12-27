#!/bin/sh
set -eu
dest=${1:-/tmp/apk-extract/sbin/apk.static}
mkdir -p "$(dirname "$dest")" /tmp/apk-static-dl
base=https://dl-cdn.alpinelinux.org/alpine/latest-stable/main/x86_64
name=$(curl -fsSL "$base/" | sed -n 's/.*href="\(apk-tools-static-[^"]*\.apk\)".*/\1/p' | head -n 1)
if [ -z "$name" ]; then
  echo "could not find apk-tools-static in $base" >&2
  exit 1
fi
curl -fsSL -o /tmp/apk-static-dl/apk-tools-static.apk "$base/$name"
python3 - "$dest" <<'PY'
import gzip, io, sys, tarfile
from pathlib import Path
raw = gzip.decompress(Path("/tmp/apk-static-dl/apk-tools-static.apk").read_bytes())
member = tarfile.open(fileobj=io.BytesIO(raw)).extractfile("sbin/apk.static")
Path(sys.argv[1]).write_bytes(member.read())
PY
chmod +x "$dest"
echo "$dest"
