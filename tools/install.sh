#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
host=${1:-root@10.11.99.1}
arch=${2:-aarch64}
"$root/tools/build.sh"
pkg="$root/dist/kosu"
if [ "$arch" = "arm" ] || [ "$arch" = "armv7" ]; then
  pkg="$root/dist/kosu-arm"
fi
ssh "$host" "mkdir -p /home/root/xovi/exthome/appload/kosu"
scp -r "$pkg/." "$host:/home/root/xovi/exthome/appload/kosu/"
echo "Copied Kosu to $host:/home/root/xovi/exthome/appload/kosu/"
echo "Reload AppLoad on the tablet, then open Kosu."
