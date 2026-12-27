#!/usr/bin/env python3
"""Minimal Suwayomi stand-in for local Kosu tests and desktop preview."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import struct
import sys
import zlib


def _png(width, height, rgb):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    rows = []
    for y in range(height):
        row = bytearray()
        for x in range(width):
            if x < 4 or y < 4 or x >= width - 4 or y >= height - 4:
                row.extend((30, 30, 30))
            else:
                row.extend(rgb)
        rows.append(b"\x00" + bytes(row))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b"")


PNG = _png(80, 120, (220, 210, 190))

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
                "id": 11,
                "title": "Harbor",
                "author": "A",
                "status": "ONGOING",
                "unreadCount": 2,
                "categories": {"nodes": [{"id": 1}]},
            },
            {
                "id": 12,
                "title": "Lantern",
                "author": "B",
                "status": "ONGOING",
                "unreadCount": 0,
                "categories": {"nodes": [{"id": 2}]},
            },
            {
                "id": 13,
                "title": "Loose Leaf",
                "author": "C",
                "status": "ONGOING",
                "unreadCount": 1,
                "categories": {"nodes": []},
            },
        ],
        "pageInfo": {"hasNextPage": False},
        "totalCount": 3,
    },
}

CHAPTERS = {
    "manga": {"id": 11, "title": "Harbor", "author": "A", "status": "ONGOING"},
    "chapters": {
        "nodes": [
            {
                "id": 101,
                "mangaId": 11,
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
                "id": 102,
                "mangaId": 11,
                "name": "Next",
                "chapterNumber": 2,
                "sourceOrder": 2,
                "pageCount": 2,
                "lastPageRead": 0,
                "lastReadAt": 0,
                "isRead": False,
                "isDownloaded": False,
            },
        ]
    },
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
        if "aboutServer" in query:
            data = {"aboutServer": {"name": "Mock Suwayomi", "version": "0", "revision": "preview"}}
        elif "KosuLibrary" in query:
            data = LIBRARY
        elif "KosuChapters" in query:
            data = CHAPTERS
        elif "fetchChapterPages" in query:
            data = {
                "fetchChapterPages": {
                    "pages": [
                        "/api/v1/page/0?updateProgress=true",
                        "/api/v1/page/1",
                        "/api/v1/page/2",
                    ],
                    "chapter": {
                        "id": 101,
                        "mangaId": 11,
                        "pageCount": 3,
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
        if self.path.startswith("/api/v1/"):
            self._send(200, PNG, "image/png")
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
