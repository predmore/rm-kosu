#!/usr/bin/env python3
"""Minimal Suwayomi stand-in for local Kosu tests and desktop preview."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import struct
import sys
import zlib

# 5x7 glyphs for preview titles and page numbers.
GLYPHS = {
    " ": ["00000"] * 7,
    "0": ["01110", "10001", "10011", "10101", "11001", "10001", "01110"],
    "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
    "2": ["01110", "10001", "00001", "00010", "00100", "01000", "11111"],
    "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
    "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
    "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
    "6": ["01110", "10000", "11110", "10001", "10001", "10001", "01110"],
    "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
    "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
    "9": ["01110", "10001", "10001", "01111", "00001", "00001", "01110"],
    "A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
    "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    "C": ["01110", "10001", "10000", "10000", "10000", "10001", "01110"],
    "D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
    "G": ["01110", "10001", "10000", "10111", "10001", "10001", "01110"],
    "H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
    "I": ["01110", "00100", "00100", "00100", "00100", "00100", "01110"],
    "J": ["00111", "00010", "00010", "00010", "00010", "10010", "01100"],
    "K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
    "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
    "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
    "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
    "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
    "Q": ["01110", "10001", "10001", "10001", "10101", "10010", "01101"],
    "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
    "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    "V": ["10001", "10001", "10001", "10001", "10001", "01010", "00100"],
    "W": ["10001", "10001", "10001", "10101", "10101", "10101", "01010"],
    "X": ["10001", "10001", "01010", "00100", "01010", "10001", "10001"],
    "Y": ["10001", "10001", "01010", "00100", "00100", "00100", "00100"],
    "Z": ["11111", "00001", "00010", "00100", "01000", "10000", "11111"],
    "-": ["00000", "00000", "00000", "11111", "00000", "00000", "00000"],
    "/": ["00001", "00010", "00010", "00100", "01000", "01000", "10000"],
}


def _png(width, height, pixels):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    rows = []
    for y in range(height):
        row = bytearray([0])
        start = y * width * 3
        row.extend(pixels[start:start + width * 3])
        rows.append(bytes(row))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b"")


class Canvas:
    def __init__(self, width, height, rgb):
        self.width = width
        self.height = height
        self.pixels = bytearray(rgb * (width * height))

    def fill_rect(self, x, y, w, h, rgb):
        x0 = max(0, x)
        y0 = max(0, y)
        x1 = min(self.width, x + w)
        y1 = min(self.height, y + h)
        for yy in range(y0, y1):
            row = (yy * self.width + x0) * 3
            for xx in range(x0, x1):
                self.pixels[row:row + 3] = bytes(rgb)
                row += 3

    def stroke_rect(self, x, y, w, h, rgb, t=4):
        self.fill_rect(x, y, w, t, rgb)
        self.fill_rect(x, y + h - t, w, t, rgb)
        self.fill_rect(x, y, t, h, rgb)
        self.fill_rect(x + w - t, y, t, h, rgb)

    def text(self, x, y, message, rgb, scale=4):
        cursor = x
        for char in message.upper():
            glyph = GLYPHS.get(char, GLYPHS[" "])
            for gy, line in enumerate(glyph):
                for gx, bit in enumerate(line):
                    if bit == "1":
                        self.fill_rect(cursor + gx * scale, y + gy * scale, scale, scale, rgb)
            cursor += 6 * scale

    def text_centered(self, y, message, rgb, scale=4):
        width = len(message) * 6 * scale
        self.text((self.width - width) // 2, y, message, rgb, scale)

    def png(self):
        return _png(self.width, self.height, self.pixels)


COVER_COLORS = {
    11: ((36, 58, 74), (232, 220, 196)),
    12: ((92, 48, 42), (236, 214, 186)),
    13: ((58, 72, 52), (226, 222, 196)),
    14: ((48, 46, 78), (224, 216, 232)),
    15: ((78, 62, 36), (236, 224, 188)),
    16: ((32, 70, 68), (214, 228, 220)),
    17: ((70, 42, 64), (232, 214, 224)),
    18: ((42, 42, 42), (220, 216, 208)),
    19: ((64, 56, 48), (230, 222, 210)),
}


def cover_png(manga_id, title):
    ink, paper = COVER_COLORS.get(manga_id, ((40, 40, 40), (230, 224, 214)))
    canvas = Canvas(360, 540, ink)
    canvas.fill_rect(18, 18, 324, 504, paper)
    canvas.stroke_rect(18, 18, 324, 504, ink, 8)
    canvas.fill_rect(48, 70, 264, 280, ink)
    letter = (title[:1] or "?").upper()
    canvas.text_centered(150, letter, paper, 16)
    words = title.upper().split()
    if len(words) == 1 and len(words[0]) <= 8:
        canvas.text_centered(430, words[0], ink, 4)
    elif len(words) > 1:
        canvas.text_centered(418, words[0][:8], ink, 3)
        canvas.text_centered(448, words[1][:8], ink, 3)
    else:
        canvas.text_centered(430, "KOSU", ink, 4)
    return canvas.png()


def landscape_page_png(title, page, count):
    # Wider than tall, so a portrait screen should rotate it 90 degrees.
    # Left is teal and right is rust, which become top and bottom after a
    # clockwise turn.
    canvas = Canvas(1200, 800, (248, 246, 240))
    canvas.stroke_rect(24, 24, 1152, 752, (24, 24, 24), 6)
    canvas.fill_rect(48, 48, 220, 704, (36, 58, 74))
    canvas.fill_rect(932, 48, 220, 704, (180, 40, 40))
    canvas.text_centered(80, title[:16], (24, 24, 24), 5)
    canvas.text_centered(340, "PAGE", (24, 24, 24), 8)
    canvas.text_centered(520, "%d / %d" % (page, count), (24, 24, 24), 6)
    canvas.text_centered(700, "WIDE", (24, 24, 24), 5)
    return canvas.png()


def page_png(title, page, count):
    canvas = Canvas(810, 1080, (248, 246, 240))
    canvas.stroke_rect(28, 28, 754, 1024, (24, 24, 24), 6)
    canvas.fill_rect(52, 52, 706, 88, (24, 24, 24))
    canvas.text_centered(74, title[:16], (248, 246, 240), 5)
    canvas.stroke_rect(52, 164, 340, 400, (24, 24, 24), 5)
    canvas.stroke_rect(418, 164, 340, 400, (24, 24, 24), 5)
    canvas.stroke_rect(52, 588, 706, 360, (24, 24, 24), 5)
    canvas.text_centered(330, "PAGE", (24, 24, 24), 8)
    canvas.text_centered(760, "%d / %d" % (page, count), (24, 24, 24), 6)
    canvas.text_centered(980, "BOTTOM", (24, 24, 24), 4)
    return canvas.png()


MANGAS = [
    {"id": 11, "title": "Harbor", "author": "Mira Chen", "unread": 2, "cats": [1]},
    {"id": 14, "title": "Tideway", "author": "Owen Hale", "unread": 3, "cats": [1]},
    {"id": 15, "title": "North Pier", "author": "S. Adler", "unread": 1, "cats": [1]},
    {"id": 16, "title": "Signal Fire", "author": "Rin Okada", "unread": 0, "cats": [1]},
    {"id": 12, "title": "Lantern", "author": "June Park", "unread": 0, "cats": [2]},
    {"id": 17, "title": "Quiet Room", "author": "Ada Voss", "unread": 3, "cats": [2]},
    {"id": 18, "title": "Night Post", "author": "Leo Marsh", "unread": 1, "cats": [2]},
    {"id": 13, "title": "Loose Leaf", "author": "N. Cole", "unread": 1, "cats": []},
    {"id": 19, "title": "Field Notes", "author": "Priya Sen", "unread": 2, "cats": []},
]

TITLES = {manga["id"]: manga["title"] for manga in MANGAS}

LIBRARY = {
    "categories": {
        "nodes": [
            {"id": 1, "name": "Shonen", "order": 0, "default": False},
            {"id": 2, "name": "Mystery", "order": 1, "default": False},
        ]
    },
    "mangas": {
        "nodes": [
            {
                "id": manga["id"],
                "title": manga["title"],
                "author": manga["author"],
                "status": "ONGOING",
                "unreadCount": manga["unread"],
                "categories": {"nodes": [{"id": cat} for cat in manga["cats"]]},
            }
            for manga in MANGAS
        ],
        "pageInfo": {"hasNextPage": False},
        "totalCount": len(MANGAS),
    },
}


def chapters_payload(manga_id):
    title = TITLES.get(manga_id, "Harbor")
    author = next((manga["author"] for manga in MANGAS if manga["id"] == manga_id), "A")
    nodes = [
        {
            "id": manga_id * 10 + 1,
            "mangaId": manga_id,
            "name": "Start",
            "chapterNumber": 1,
            "sourceOrder": 1,
            "pageCount": 3,
            "lastPageRead": 0,
            "lastReadAt": 0,
            "isRead": False,
            "isDownloaded": False,
        },
        {
            "id": manga_id * 10 + 2,
            "mangaId": manga_id,
            "name": "Next",
            "chapterNumber": 2,
            "sourceOrder": 2,
            "pageCount": 2,
            "lastPageRead": 0,
            "lastReadAt": 0,
            "isRead": False,
            "isDownloaded": False,
        },
        {
            "id": manga_id * 10 + 3,
            "mangaId": manga_id,
            "name": "Harbor Lights",
            "chapterNumber": 3,
            "sourceOrder": 3,
            "pageCount": 4,
            "lastPageRead": 0,
            "lastReadAt": 0,
            "isRead": False,
            "isDownloaded": False,
        },
    ]
    if manga_id == 11:
        nodes[0]["id"] = 101
        nodes[1]["id"] = 102
        nodes[2]["id"] = 103
    return {
        "manga": {
            "id": manga_id,
            "title": title,
            "author": author,
            "status": "ONGOING",
            "unreadCount": next((manga["unread"] for manga in MANGAS if manga["id"] == manga_id), 0),
        },
        "chapters": {"nodes": nodes},
    }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        sys.stderr.write("mock-suwayomi: " + (fmt % args) + "\n")

    def _send(self, code, body, content_type):
        data = body if isinstance(body, bytes) else body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length)
        if self.path != "/api/graphql":
            self._send(404, "missing", "text/plain")
            return
        payload = json.loads(raw.decode("utf-8") or "{}")
        query = payload.get("query") or ""
        variables = payload.get("variables") or {}
        if "aboutServer" in query:
            data = {"aboutServer": {"name": "Mock Suwayomi", "version": "0", "revision": "preview"}}
        elif "KosuLibrary" in query:
            data = LIBRARY
        elif "KosuChapters" in query or "KosuFetchChapters" in query:
            manga_id = int(variables.get("id") or variables.get("mangaId") or 11)
            payload = chapters_payload(manga_id)
            if "KosuFetchChapters" in query:
                data = {"fetchChapters": {"chapters": payload["chapters"]["nodes"]}}
            else:
                data = payload
        elif "fetchChapterPages" in query:
            chapter_id = int(variables.get("chapterId") or variables.get("id") or 101)
            manga_id = 11
            page_count = 3
            for manga in MANGAS:
                for offset, count in ((1, 3), (2, 2), (3, 4)):
                    expected = 101 + offset - 1 if manga["id"] == 11 else manga["id"] * 10 + offset
                    if expected == chapter_id:
                        manga_id = manga["id"]
                        page_count = count
            pages = ["/api/v1/page/%d/0?updateProgress=true" % chapter_id]
            for index in range(1, page_count):
                pages.append("/api/v1/page/%d/%d" % (chapter_id, index))
            data = {
                "fetchChapterPages": {
                    "pages": pages,
                    "chapter": {
                        "id": chapter_id,
                        "mangaId": manga_id,
                        "pageCount": page_count,
                        "lastPageRead": 0,
                        "lastReadAt": 0,
                        "isRead": False,
                    },
                }
            }
        elif "updateChapters" in query:
            data = {
                "updateChapters": {
                    "chapters": [
                        {
                            "id": 101,
                            "lastPageRead": 1,
                            "lastReadAt": 1,
                            "isRead": False,
                            "pageCount": 3,
                        }
                    ]
                }
            }
        else:
            self._send(200, json.dumps({"errors": [{"message": "unknown query"}]}), "application/json")
            return
        self._send(200, json.dumps({"data": data}), "application/json")

    def do_GET(self):
        if self.path.startswith("/api/v1/manga/"):
            parts = self.path.split("/")
            manga_id = int(parts[4]) if len(parts) > 4 and parts[4].isdigit() else 11
            self._send(200, cover_png(manga_id, TITLES.get(manga_id, "Kosu")), "image/png")
            return
        if self.path.startswith("/api/v1/page/"):
            parts = self.path.split("?")[0].split("/")
            chapter_id = int(parts[4]) if len(parts) > 4 and parts[4].isdigit() else 101
            page = 1
            if parts[-1].isdigit():
                page = int(parts[-1]) + 1
            manga_id = 11 if chapter_id in (101, 102, 103) else chapter_id // 10
            title = TITLES.get(manga_id, "Harbor")
            count = 3
            if chapter_id % 10 == 2:
                count = 2
            elif chapter_id % 10 == 3 or chapter_id == 103:
                count = 4
            # Harbor Lights page 2 is a landscape spread.
            if chapter_id == 103 and page == 2:
                self._send(200, landscape_page_png(title, page, count), "image/png")
                return
            self._send(200, page_png(title, page, count), "image/png")
            return
        self._send(404, "missing", "text/plain")


def main():
    host = "127.0.0.1"
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 4567
    server = ThreadingHTTPServer((host, port), Handler)
    print(f"mock Suwayomi on http://{host}:{port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
