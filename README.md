# Kosu for Remarkable

Kosu reads manga from a [Suwayomi](https://github.com/Suwayomi/Suwayomi-Server) server on Remarkable tablets: reMarkable 1, reMarkable 2, Paper Pro, Paper Pro Move, and Paper Pure.

This repository is an [AppLoad](https://github.com/asivery/rm-appload) app. The screen is QML. A Go backend logs into Suwayomi, loads the library, streams chapter pages, caches those images, and writes reading progress back to the server.

The KOReader plugin lives in [predmore/kosu.koplugin](https://github.com/predmore/kosu.koplugin). Use that plugin if you already read inside KOReader. This app is the standalone Remarkable reader.

## What it does

- Connect to a Suwayomi server with no auth, basic auth, UI login, or simple login.
- Show the library as a cover grid grouped by category, with Uncategorized last.
- Sort by title, unread count, or last read, and hide titles with nothing unread.
- Open a chapter and stream pages. The current page is downloaded first; the next pages are stored on disk, not kept decoded in memory.
- Turn pages with the left and right thirds of the screen. Manga defaults to right-to-left: the left side moves forward. A center tap shows the page bar. Close returns to the chapter list.
- Resume at the last opened page. Progress is stored locally and pushed to Suwayomi when the server is reachable.
- Keep a 256 MB automatic cache. **Save** on a title stores that manga for offline use and keeps those files out of the automatic budget.

A title in more than one category appears in each section.

## Requirements

- SSH access to the tablet. On Paper Pro, Paper Pro Move, and Paper Pure that means developer mode, which factory-resets the device.
- [xovi](https://github.com/asivery/xovi) and AppLoad installed. [reManager](https://remanager.io/guide) or Vellum is the usual way to install those on current software. Toltec does not support Paper Pro and is the wrong installer for current OS versions.
- A Suwayomi server the tablet can reach over Wi-Fi.

## Install on a tablet

Build the AppLoad package on a Linux machine with Go and Qt's `rcc`:

```sh
./tools/build.sh
```

That writes:

- `dist/kosu/` with the aarch64 backend, for Paper Pro, Paper Pro Move, and Paper Pure
- `dist/rm-kosu-aarch64.tar.gz`
- `dist/kosu-arm/` with the 32-bit ARM backend, for reMarkable 1 and 2
- `dist/rm-kosu-arm.tar.gz`

Copy the matching directory to the tablet:

```sh
./tools/install.sh root@10.11.99.1 aarch64
```

Use `arm` as the second argument on reMarkable 1 or 2. The files land in `/home/root/xovi/exthome/appload/kosu/`. Reload AppLoad, then open **Kosu**.

xovi is tethered: after a reboot, start xovi again before AppLoad will show the app.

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
tools/               build, preview, mock server, tablet copy
```

## License

MIT. See `LICENSE`.
