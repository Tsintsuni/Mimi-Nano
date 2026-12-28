"""Generate Mimi Nano PWA icons (pure stdlib PNG writer, 32x32 pixel grid)."""
import os
import struct
import sys
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "web", "icons")
INK = (0x12, 0x14, 0x1C)
DEEP = (0x1E, 0x23, 0x33)
SLATE = (0x34, 0x3B, 0x52)
ACCENT = (0xFF, 0x8A, 0x2B)
PAPER = (0xE8, 0xEC, 0xF4)
GOLD = (0xFF, 0xD7, 0x5E)


def write_png(path, width, height, pixels):
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        raw.extend(pixels[y])
    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as fh:
        fh.write(png)


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def render(size, maskable):
    # 32x32 logical grid, nearest-scaled.
    grid = [[None] * 32 for _ in range(32)]

    def rect(x0, y0, x1, y1, color):
        for y in range(max(0, y0), min(32, y1)):
            for x in range(max(0, x0), min(32, x1)):
                grid[y][x] = color

    if not maskable:
        # Rounded dark card with border.
        rect(0, 0, 32, 32, INK)
        rect(2, 2, 30, 30, SLATE)
        rect(3, 3, 29, 29, DEEP)
        for cx, cy in ((2, 2), (29, 2), (2, 29), (29, 29)):
            grid[cy][cx] = INK
    else:
        rect(0, 0, 32, 32, INK)
        rect(6, 6, 26, 26, SLATE)
        rect(7, 7, 25, 25, DEEP)

    # Pixel "N" glyph in the accent orange, inside the safe zone.
    art = [
        (9, 8, 12, 24),
        (20, 8, 23, 24),
        (12, 10, 14, 13),
        (14, 13, 16, 16),
        (16, 15, 18, 18),
        (18, 17, 20, 20),
    ]
    if not maskable:
        art = [(x0 - 2, y0, x1 - 2, y1) for (x0, y0, x1, y1) in
               [(9, 8, 12, 24), (20, 8, 23, 24), (12, 10, 14, 13),
                (14, 13, 16, 16), (16, 15, 18, 18), (18, 17, 20, 20)]]
        # center the glyph horizontally (x 11..24 -> 11..24)
        art = [(x0 + 1, y0, x1 + 1, y1) for (x0, y0, x1, y1) in
               [(9, 8, 12, 24), (20, 8, 23, 24), (12, 10, 14, 13),
                (14, 13, 16, 16), (16, 15, 18, 18), (18, 17, 20, 20)]]
    for x0, y0, x1, y1 in art:
        rect(x0, y0, x1, y1, ACCENT)

    # Two small button dots (gold) at bottom right of the glyph zone.
    dots = [(18, 8, 21, 10), (21, 8, 24, 9)]
    for x0, y0, x1, y1 in dots:
        dx = 0 if maskable else -2
        rect(x0 + dx, y0 - 0, x1 + dx, y1 - 0, GOLD)

    # Scale to target.
    pixels = []
    for y in range(size):
        gy = min(31, y * 32 // size)
        row = bytearray()
        for x in range(size):
            gx = min(31, x * 32 // size)
            c = grid[gy][gx] or INK
            row.extend(c)
        pixels.append(row)
    return pixels


def main():
    os.makedirs(OUT, exist_ok=True)
    targets = [
        ("icon_144.png", 144, False),
        ("icon_180.png", 180, False),
        ("icon_192.png", 192, False),
        ("icon_512.png", 512, False),
        ("icon_maskable_512.png", 512, True),
    ]
    for name, size, maskable in targets:
        path = os.path.join(OUT, name)
        write_png(path, size, size, render(size, maskable))
        print("wrote", path, os.path.getsize(path), "bytes")
    project_icon = os.path.join(ROOT, "icon.png")
    write_png(project_icon, 256, 256, render(256, False))
    print("wrote", project_icon, os.path.getsize(project_icon), "bytes")


if __name__ == "__main__":
    main()
    sys.exit(0)
