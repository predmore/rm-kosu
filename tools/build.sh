#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"
version=$(tr -d '[:space:]' < VERSION)
pkgrel=0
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
    CGO_ENABLED=0 GOOS=linux GOARCH="$arch" GOARM="$goarm" go build -trimpath -ldflags="-s -w" -o "$out" ./cmd/kosu-backend
  else
    CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go build -trimpath -ldflags="-s -w" -o "$out" ./cmd/kosu-backend
  fi
}
host_arch=$(uname -m)
case "$host_arch" in
  x86_64|amd64) build_one amd64 "" dist/kosu-backend-amd64 ;;
  aarch64|arm64) build_one arm64 "" dist/kosu-backend-arm64 ;;
esac
build_one arm64 "" dist/kosu-backend-arm64
build_one arm 7 dist/kosu-backend-arm

stage_app() {
  src_backend=$1
  dest=$2
  rm -rf "$dest"
  mkdir -p "$dest/backend"
  cp app/manifest.json app/icon.png "$dest/"
  cp dist/kosu/resources.rcc "$dest/"
  cp "$src_backend" "$dest/backend/entry"
  chmod +x "$dest/backend/entry"
}

stage_apk() {
  arch=$1
  appdir=$2
  pkgdir="dist/apk-$arch"
  rm -rf "$pkgdir"
  mkdir -p "$pkgdir/home/root/xovi/exthome/appload" \
    "$pkgdir/home/root/.vellum/licenses/rm-kosu"
  cp -a "$appdir" "$pkgdir/home/root/xovi/exthome/appload/kosu"
  cp LICENSE "$pkgdir/home/root/.vellum/licenses/rm-kosu/LICENSE"
  commit=${GITHUB_SHA:-}
  if [ -z "$commit" ]; then
    commit=$(git rev-parse HEAD 2>/dev/null || true)
  fi
  python3 tools/make-apk.py \
    --pkgdir "$pkgdir" \
    --arch "$arch" \
    --pkgver "$version" \
    --pkgrel "$pkgrel" \
    --commit "$commit" \
    --script-dir packaging/apk \
    -o "dist/rm-kosu-${version}-r${pkgrel}.${arch}.apk"
}

# Default unpacked tree uses the Paper Pro / Move / Pure binary.
cp dist/kosu-backend-arm64 dist/kosu/backend/entry
chmod +x dist/kosu/backend/entry
stage_app dist/kosu-backend-arm64 dist/stage-aarch64/kosu
stage_app dist/kosu-backend-arm dist/stage-armv7/kosu
stage_app dist/kosu-backend-arm dist/kosu-arm

tar -C dist/stage-aarch64 -czf dist/rm-kosu-aarch64.tar.gz kosu
tar -C dist/stage-armv7 -czf dist/rm-kosu-armv7.tar.gz kosu
# Keep the earlier 32-bit archive name as a copy of the armv7 tarball.
cp dist/rm-kosu-armv7.tar.gz dist/rm-kosu-arm.tar.gz

stage_apk aarch64 dist/stage-aarch64/kosu
stage_apk armv7 dist/stage-armv7/kosu

sha512_aarch64=$(sha512sum dist/rm-kosu-aarch64.tar.gz | awk '{print $1}')
sha512_armv7=$(sha512sum dist/rm-kosu-armv7.tar.gz | awk '{print $1}')
sha512_license=$(sha512sum LICENSE | awk '{print $1}')
sed \
  -e "s/@VERSION@/${version}/g" \
  -e "s/@SHA512_AARCH64@/${sha512_aarch64}/g" \
  -e "s/@SHA512_ARMV7@/${sha512_armv7}/g" \
  -e "s/@SHA512_LICENSE@/${sha512_license}/g" \
  packaging/VELBUILD.in > dist/VELBUILD

(
  cd dist
  sha256sum \
    rm-kosu-aarch64.tar.gz \
    rm-kosu-armv7.tar.gz \
    rm-kosu-arm.tar.gz \
    "rm-kosu-${version}-r${pkgrel}.aarch64.apk" \
    "rm-kosu-${version}-r${pkgrel}.armv7.apk" \
    VELBUILD \
    > SHA256SUMS
)
echo "built dist/kosu, AppLoad tarballs, and Vellum apk packages for $version"
