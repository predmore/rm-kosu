# Kosu

Kosu is a manga reader for reMarkable tablets. It connects to a [Suwayomi](https://github.com/Suwayomi/Suwayomi-Server) server on your network, shows that library, and lets you read the chapters on the tablet.

Kosu is for people who already keep manga in Suwayomi and want to read it on a reMarkable 1, reMarkable 2, Paper Pro, Paper Pro Move, or Paper Pure. The current release is 0.1.3.

If you already read in KOReader, use the [Kosu KOReader plugin](https://github.com/predmore/kosu.koplugin). This app is the standalone reMarkable reader.

## What you can do

- Connect to your Suwayomi server. Authentication can be none, Basic, UI login, or Simple login.
- Tap **Continue** at the top of the library to reopen the title you read last, at the same chapter and page. When that chapter is finished, the card offers the next unread one. **Close** then returns to the library. The card ignores the category and unread filters and stays hidden until you have read something.
- Browse the library as a cover grid, grouped by Suwayomi category. Titles with unread chapters show a count on the cover. A title in more than one category appears in each group.
- Filter by category, sort by title, reverse title, unread count, or last read, and hide titles with nothing unread.
- Open a title to see its cover, author, chapter count, and chapter list. Chapters are listed newest first. **Continue** and **Save** sit under the header, and **Continue** resumes the last chapter you were reading.
- Read with the page filling the screen. A page whose orientation differs from the screen rotates 90 degrees so it can fill the display; square pages stay upright. Tap the right third of the screen to advance, the left third to go back, or swipe. Tap the center to show the title, page count, **Previous**, **Next**, **Close**, and **Exit**. Tap the center again to hide that overlay and return to the full page.
- Leave Kosu with **Exit**. Other screens keep **Exit** in the header. **Close** on the reader overlay returns to the chapter list, or to the library if you opened the chapter from there.
- Resume at the last page you opened. Progress is kept on the tablet and sent back to Suwayomi when the server is reachable.
- Tap **Save** on a title to download its chapters and keep those files on the tablet. Other pages stay in a 256 MB cache. Older cached pages are removed when that cache is full. Saved titles stay outside that limit.

Kosu reads the library on your Suwayomi server. The tablet needs Wi-Fi access to that server to load titles and chapter lists. If the server is down after a library has already loaded, Kosu can still show that last library. When a chapter's pages are already stored on the tablet, opening that chapter uses those files.

## Before you install

Kosu installs as extra software after xovi and AppLoad are on the tablet.

You need:

- A supported tablet: reMarkable 1, reMarkable 2, Paper Pro, Paper Pro Move, or Paper Pure.
- SSH access to the tablet. On Paper Pro, Paper Pro Move, and Paper Pure, that means turning on developer mode, which factory-resets the device.
- [xovi](https://github.com/asivery/xovi) and [AppLoad](https://github.com/asivery/rm-appload). [reManager](https://remanager.io/guide) or [Vellum](https://vellum.delivery/) is the usual way to install those on current software.
- A Suwayomi server the tablet can reach over Wi-Fi.

After a reboot, start xovi again before AppLoad will show Kosu.

## Install

Install Vellum first. reManager can do that when it connects.

Pick the package for the tablet:

- Paper Pro, Paper Pro Move, and Paper Pure: `aarch64`
- reMarkable 1 and 2: `armv7`

Kosu is not in the Vellum catalog yet. Download the matching `.apk` from the [latest GitHub Release](https://github.com/predmore/rm-kosu/releases/latest), copy it to the tablet, and install it:

```sh
vellum add --allow-untrusted rm-kosu-0.1.3-r0.aarch64.apk
```

Use the `armv7` file on reMarkable 1 or 2. Reload AppLoad, then open **Kosu**.

Without Vellum, download `rm-kosu-aarch64.tar.gz` or `rm-kosu-armv7.tar.gz`, extract it, and copy the `kosu` directory to `/home/root/xovi/exthome/appload/`.

## First run

1. Enter the Suwayomi address, for example `http://192.168.1.20:4567`.
2. Choose the server's authentication and enter credentials if it uses them.
3. Tap **Connect**. The library loads from the server.

Later launches go straight to the library. Tap **Setup** in the library header to change the server or sign in again. If Kosu cannot load the library and has no saved copy, it opens the connection screen with the error.

Settings, progress, and the page cache live in `/home/root/.local/share/rm-kosu` on the tablet.

## For developers

This repository is an [AppLoad](https://github.com/asivery/rm-appload) app. The screen is QML. A Go backend talks to Suwayomi, stores the page cache, and keeps reading progress.

```sh
go test ./...
./tools/preview.sh
```

The preview needs `qmlscene` (Qt 5), and `xvfb-run` when there is no display. Connect to `http://127.0.0.1:4567` with authentication **None**. The preview is a desktop window, so touch, e-ink refresh, and AppLoad still need a tablet.

To build and copy from Linux with Go and Qt's `rcc`:

```sh
./tools/build.sh
./tools/install.sh root@10.11.99.1 aarch64
```

Use `armv7` on reMarkable 1 or 2. The files land in `/home/root/xovi/exthome/appload/kosu/`.

To publish a release, set `VERSION` to the new `MAJOR.MINOR.PATCH`, merge that change to `main`, then tag `v` plus that version on the `main` commit and push the tag. GitHub Actions tests, builds the AppLoad tarballs and Vellum `.apk` files, and publishes the GitHub Release. The current release is `v0.1.3`. After a person submits the release `VELBUILD` to [vellum-dev/vellum](https://github.com/vellum-dev/vellum) and the maintainers publish it, the same app installs with `vellum add rm-kosu` or from reManager.

## License

MIT. See `LICENSE`.
