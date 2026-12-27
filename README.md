# Kosu for Remarkable

Kosu reads manga from a [Suwayomi](https://github.com/Suwayomi/Suwayomi-Server) server on Remarkable tablets: reMarkable 1, reMarkable 2, Paper Pro, Paper Pro Move, and Paper Pure.

This repository is an [AppLoad](https://github.com/asivery/rm-appload) app. The screen is QML. A Go backend logs into Suwayomi, loads the library, streams chapter pages, caches those images, and writes reading progress back to the server.

The KOReader plugin lives in [predmore/kosu.koplugin](https://github.com/predmore/kosu.koplugin). Use that plugin if you already read inside KOReader. This app is the standalone Remarkable reader.

## What it does

- Connect to a Suwayomi server with no auth, basic auth, UI login, or simple login.
- Show the library as a cover grid grouped by category, with Uncategorized last.
- Sort by title, unread count, or last read, and hide titles with nothing unread.
- Open a chapter and stream pages. The current page is downloaded first; the next pages are stored on disk, not kept decoded in memory.
- Turn pages with the left and right thirds of the screen. Manga defaults to right-to-left: the left side moves forward. A center tap shows the page bar, with Previous, Next, and Close. Close returns to the chapter list.
- Resume at the last opened page. Progress is stored locally and pushed to Suwayomi when the server is reachable.
- Keep a 256 MB automatic cache. **Save** on a title stores that manga for offline use and keeps those files out of the automatic budget.

A title in more than one category appears in each section.

## Requirements

- SSH access to the tablet. On Paper Pro, Paper Pro Move, and Paper Pure that means developer mode, which factory-resets the device.
- [xovi](https://github.com/asivery/xovi) and AppLoad installed. [reManager](https://remanager.io/guide) or Vellum is the usual way to install those on current software. Toltec does not support Paper Pro and is the wrong installer for current OS versions.
- A Suwayomi server the tablet can reach over Wi-Fi.

## Install on a tablet

Install [Vellum](https://vellum.delivery/) first. [reManager](https://remanager.io/guide) can do that when it connects. Then pick the package for the tablet:

- Paper Pro, Paper Pro Move, and Paper Pure: `aarch64`
- reMarkable 1 and 2: `armv7`

Until Kosu is listed in the Vellum index, download the matching `.apk` from the [latest GitHub Release](https://github.com/predmore/rm-kosu/releases/latest), copy it to the tablet, and install it:

```sh
vellum add --allow-untrusted rm-kosu-0.1.1-r0.aarch64.apk
```

Use the `armv7` file on reMarkable 1 or 2. Reload AppLoad, then open **Kosu**. After a person submits the release `VELBUILD` to [vellum-dev/vellum](https://github.com/vellum-dev/vellum) and the maintainers publish it, the same app installs with `vellum add rm-kosu` or from reManager.

A manual AppLoad install still works. Download `rm-kosu-aarch64.tar.gz` or `rm-kosu-armv7.tar.gz`, extract it, and copy the `kosu` directory to `/home/root/xovi/exthome/appload/`.

To build and copy from a Linux machine with Go and Qt's `rcc`:

```sh
./tools/build.sh
./tools/install.sh root@10.11.99.1 aarch64
```

Use `armv7` as the second argument on reMarkable 1 or 2. The files land in `/home/root/xovi/exthome/appload/kosu/`. Reload AppLoad, then open **Kosu**.

xovi is tethered: after a reboot, start xovi again before AppLoad will show the app.

## Cut a release

1. Set `VERSION` to the new `MAJOR.MINOR.PATCH`.
2. Merge that change to `main`.
3. Tag that commit and push the tag:

```sh
git checkout main
git pull origin main
git tag v0.1.1
git push origin v0.1.1
```

The tag must be `v` plus the `VERSION` file, and the tagged commit must already be on `main`. GitHub Actions then tests, builds the AppLoad tarballs and Vellum `.apk` files, and publishes a GitHub Release. Do not create the tag from a feature branch.

The first release tag is `v0.1.0`. The current release is `v0.1.1`.

## First run

1. Enter the Suwayomi base URL, for example `http://192.168.1.20:4567`.
2. Choose the server's auth mode and credentials if it uses them.
3. Tap **Connect**. The library loads from the server.

Settings, progress, and the page cache live in `~/.local/share/rm-kosu` on the tablet (`/home/root/.local/share/rm-kosu`).

## Checks on this computer

Protocol, cache, AppLoad framing, and a mock Suwayomi session:

```sh
go test ./...
```

Desktop preview, with a mock Suwayomi server and the same QML the tablet loads:

```sh
./tools/preview.sh
```

The preview uses a stub `AppLoad` object and talks to the backend over HTTP. It needs `qmlscene` (Qt 5) and, when there is no display, `xvfb-run`. Connect to `http://127.0.0.1:4567` with auth mode **none**.

The preview is not a Remarkable tablet. Touch timing, e-ink refresh, color on Paper Pro, Marker input, and AppLoad's own loader still need a device.

## Layout

```
app/                 AppLoad package sources
  manifest.json
  application.qrc
  ui/main.qml
cmd/kosu-backend     AppLoad socket backend, or --http for preview
internal/kosu        Suwayomi client, library, cache, progress
internal/appload     SOCK_SEQPACKET message framing
desktop/             qmlscene preview and AppLoad stub
packaging/           Vellum VELBUILD template and apk scripts
tools/               build, preview, mock server, tablet copy, apk packaging
```

## License

MIT. See `LICENSE`.
