#!/usr/bin/env python3
"""Generate the MJR CloudFlow app icon (no binary assets in the repo).

Draws the same concept as the AI logo: a deep-navy square, a
Drive-style triangle in green / yellow / blue, and a bold white
upload arrow through the centre. Run in CI before the Xcode build so
the AppIcon.appiconset PNGs exist at compile time; the PNGs themselves
are git-ignored on purpose (the snapshot push path cannot carry
binaries).

Standard library only: the GitHub macOS runner has no Pillow
(run #1 failed with ModuleNotFoundError: No module named 'PIL'),
so the icon is rasterised with scanline polygon fills and encoded
as PNG via zlib/struct. The background is full-bleed navy; iOS
applies the corner mask itself.
"""
import math
import os
import struct
import zlib

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(BASE, "Sources", "Assets.xcassets", "AppIcon.appiconset")

NAVY = (11, 23, 71)
GREEN = (52, 168, 83)
YELLOW = (251, 188, 4)
BLUE = (66, 133, 244)
WHITE = (255, 255, 255)

SIZES = [(1024, "icon-1024.png"), (180, "icon-180.png"),
         (167, "icon-167.png"), (152, "icon-152.png"),
         (120, "icon-120.png"), (87, "icon-87.png"),
         (80, "icon-80.png"), (60, "icon-60.png"),
         (58, "icon-58.png"), (40, "icon-40.png")]


def fill_polygon(buf, size, pts, color):
    """Scanline-fill a polygon given in 1024-space coordinates."""
    s = size / 1024.0
    pts = [(x * s, y * s) for x, y in pts]
    miny = max(0, int(math.floor(min(y for _, y in pts))))
    maxy = min(size - 1, int(math.ceil(max(y for _, y in pts))))
    r, g, b = color
    n = len(pts)
    for y in range(miny, maxy + 1):
        yc = y + 0.5
        xs = []
        for i in range(n):
            x1, y1 = pts[i]
            x2, y2 = pts[(i + 1) % n]
            if (y1 <= yc < y2) or (y2 <= yc < y1):
                xs.append(x1 + (yc - y1) * (x2 - x1) / (y2 - y1))
        xs.sort()
        base = y * size * 3
        for i in range(0, len(xs) - 1, 2):
            x0 = max(0, int(math.ceil(xs[i] - 0.5)))
            x1 = min(size - 1, int(math.floor(xs[i + 1] - 0.5)))
            for x in range(x0, x1 + 1):
                o = base + x * 3
                buf[o] = r
                buf[o + 1] = g
                buf[o + 2] = b


def render(size):
    buf = bytearray(bytes(NAVY) * (size * size))
    a, b, c = (512, 218), (842, 800), (182, 800)
    a2, b2, c2 = (512, 380), (700, 700), (324, 700)
    fill_polygon(buf, size, [a, a2, c2, c], YELLOW)
    fill_polygon(buf, size, [a, b, b2, a2], GREEN)
    fill_polygon(buf, size, [b, c, c2, b2], BLUE)
    arrow = [(512, 296), (648, 470), (560, 470), (560, 700),
             (464, 700), (464, 470), (376, 470)]
    fill_polygon(buf, size, arrow, WHITE)
    return buf


def write_png(path, size, buf):
    raw = b"".join(b"\x00" + bytes(buf[y * size * 3:(y + 1) * size * 3])
                   for y in range(size))

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 6))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def main() -> None:
    os.makedirs(OUT, exist_ok=True)
    for px, name in SIZES:
        write_png(os.path.join(OUT, name), px, render(px))
        print(name, px)
    print("icon done:", OUT)


if __name__ == "__main__":
    main()
