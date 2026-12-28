"""Rasterize the Mimi Nano icon from icon.svg for the PWA / Android launcher.

Single source of truth: icon.svg at the project root (512x512 pixel-art
checkerboard, orange Mimi accent palette). Outputs (pure stdlib PNG writer,
box-filtered downscale, opaque RGB):
  icon.png                   256x256  Godot project icon / favicon / apple-touch
  web/icons/icon_144.png     144x144  PWA splash / legacy launcher
  web/icons/icon_180.png     180x180  Apple touch icon
  web/icons/icon_192.png     192x192  manifest "any"
  web/icons/icon_512.png     512x512  manifest "any" / splash
  web/icons/icon_maskable_512.png 512x512 manifest "maskable" (full-bleed art)

Usage: python scripts/make_icons.py [--svg path/to/icon.svg]
"""
import math
import os
import struct
import sys
import xml.etree.ElementTree as ET
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "web", "icons")
DEFAULT_SVG = os.path.join(ROOT, "icon.svg")


def write_png(path, width, height, rows):
    raw = bytearray()
    for row in rows:
        raw.append(0)
        raw.extend(row)

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as fh:
        fh.write(png)


def load_svg(path):
    """Rasterize the flat <rect> list of icon.svg into a 512x512 RGB grid."""
    tree = ET.parse(path)
    root = tree.getroot()
    width = int(round(float(root.attrib.get("width", "512"))))
    height = int(round(float(root.attrib.get("height", "512"))))
    if width != 512 or height != 512:
        raise SystemExit("icon.svg must be 512x512, got %dx%d" % (width, height))
    pixels = bytearray(width * height * 3)
    background = (0x12, 0x14, 0x1C)
    for i in range(0, len(pixels), 3):
        pixels[i], pixels[i + 1], pixels[i + 2] = background
    count = 0
    for element in root.iter():
        if not element.tag.endswith("rect"):
            continue
        x = int(round(float(element.attrib.get("x", "0"))))
        y = int(round(float(element.attrib.get("y", "0"))))
        w = int(round(float(element.attrib.get("width", "0"))))
        h = int(round(float(element.attrib.get("height", "0"))))
        fill = element.attrib.get("fill", "#000000")
        if not fill.startswith("#") or len(fill) != 7:
            raise SystemExit("unsupported rect fill: %r" % fill)
        rgb = (int(fill[1:3], 16), int(fill[3:5], 16), int(fill[5:7], 16))
        x0, y0 = max(0, x), max(0, y)
        x1, y1 = min(width, x + w), min(height, y + h)
        for yy in range(y0, y1):
            base = (yy * width) * 3
            for xx in range(x0, x1):
                offset = base + xx * 3
                pixels[offset], pixels[offset + 1], pixels[offset + 2] = rgb
        count += 1
    if count == 0:
        raise SystemExit("icon.svg has no <rect> elements")
    return pixels, width, height


def downscale(pixels, src_w, src_h, size):
    """Nearest-grid supersampled box filter from the 512 grid to size x size."""
    if size == src_w == src_h:
        return [pixels[y * src_w * 3:(y + 1) * src_w * 3] for y in range(size)]
    samples = max(1, int(math.ceil(src_w / float(size))))
    scale = src_w / float(size)
    inv = 1.0 / (samples * samples)
    rows = []
    for oy in range(size):
        row = bytearray(size * 3)
        for ox in range(size):
            r = g = b = 0
            for sy in range(samples):
                fy = min(src_h - 1, int((oy + (sy + 0.5) / samples) * scale))
                ybase = fy * src_w * 3
                for sx in range(samples):
                    fx = min(src_w - 1, int((ox + (sx + 0.5) / samples) * scale))
                    offset = ybase + fx * 3
                    r += pixels[offset]
                    g += pixels[offset + 1]
                    b += pixels[offset + 2]
            offset = ox * 3
            row[offset] = int(round(r * inv))
            row[offset + 1] = int(round(g * inv))
            row[offset + 2] = int(round(b * inv))
        rows.append(row)
    return rows


def main():
    args = sys.argv[1:]
    svg = DEFAULT_SVG
    if "--svg" in args:
        svg = args[args.index("--svg") + 1]
    pixels, src_w, src_h = load_svg(svg)
    os.makedirs(OUT, exist_ok=True)
    targets = [
        (os.path.join(OUT, "icon_144.png"), 144),
        (os.path.join(OUT, "icon_180.png"), 180),
        (os.path.join(OUT, "icon_192.png"), 192),
        (os.path.join(OUT, "icon_512.png"), 512),
        (os.path.join(OUT, "icon_maskable_512.png"), 512),
    ]
    for target, size in targets:
        write_png(target, size, size, downscale(pixels, src_w, src_h, size))
        print("wrote", target, os.path.getsize(target), "bytes")
    project_icon = os.path.join(ROOT, "icon.png")
    write_png(project_icon, 256, 256, downscale(pixels, src_w, src_h, 256))
    print("wrote", project_icon, os.path.getsize(project_icon), "bytes")


if __name__ == "__main__":
    main()
