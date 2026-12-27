#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"
python3 tools/make-icon.py
mkdir -p dist/kosu dist/kosu/backend
rcc --binary -o dist/kosu/resources.rcc app/application.qrc
cp app/manifest.json app/icon.png dist/kosu/
build_one() {
  arch=$1
  goarm=${2:-}
  out=$3
  echo "building $out"
  if [ -n "$goarm" ]; then
    CGO_ENABLED=0 GOOS=linux GOARCH="$arch" GOARM="$goarm" go build -o "$out" ./cmd/kosu-backend
  else
    CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go build -o "$out" ./cmd/kosu-backend
  fi
}
host_arch=$(uname -m)
case "$host_arch" in
  x86_64|amd64) build_one amd64 "" dist/kosu-backend-amd64 ;;
  aarch64|arm64) build_one arm64 "" dist/kosu-backend-arm64 ;;
esac
build_one arm64 "" dist/kosu-backend-arm64
build_one arm 7 dist/kosu-backend-arm
# Default package uses the Paper Pro / Move / Pure binary.
cp dist/kosu-backend-arm64 dist/kosu/backend/entry
chmod +x dist/kosu/backend/entry
tar -C dist -czf dist/rm-kosu-aarch64.tar.gz kosu
rm -rf dist/kosu-arm
mkdir -p dist/kosu-arm/backend
cp app/manifest.json app/icon.png dist/kosu-arm/
cp dist/kosu/resources.rcc dist/kosu-arm/
cp dist/kosu-backend-arm dist/kosu-arm/backend/entry
chmod +x dist/kosu-arm/backend/entry
tar -C dist -czf dist/rm-kosu-arm.tar.gz -s /^kosu-arm/kosu/ kosu-arm 2>/dev/null || tar -C dist -czf dist/rm-kosu-arm.tar.gz kosu-arm
echo "built dist/kosu and release tarballs"
