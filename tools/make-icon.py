#!/usr/bin/env python3
"""Write a small PNG launcher icon without third-party libraries."""

import struct
import zlib
from pathlib import Path


def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def write_png(path, width, height, rgba_rows):
    raw = b"".join(b"\x00" + row for row in rgba_rows)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    Path(path).write_bytes(png)


def main():
    size = 256
    rows = []
    for y in range(size):
        row = bytearray()
        for x in range(size):
            border = x < 12 or y < 12 or x >= size - 12 or y >= size - 12
            page = 48 <= x <= 208 and 36 <= y <= 220
            spine = 48 <= x <= 68 and 36 <= y <= 220
            if border:
                row.extend((17, 17, 17, 255))
            elif spine:
                row.extend((17, 17, 17, 255))
            elif page:
                row.extend((244, 241, 234, 255))
            else:
                row.extend((210, 204, 190, 255))
        rows.append(bytes(row))
    out = Path(__file__).resolve().parents[1] / "app" / "icon.png"
    write_png(out, size, size, rows)
    print(out)


if __name__ == "__main__":
    main()
