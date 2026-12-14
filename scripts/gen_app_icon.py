#!/usr/bin/env python3
"""Generates the Timbre app icon: an accent-coloured EQ curve on the dark
background of the app (Global Constraints: the curve runs from #2F6BFF to
#22E4F0, background a radial gradient #06303C -> #020509).

Standard library only, so the icon is reproducible and never downloaded. With
--check, `scripts/lint.sh` fails if the checked-in PNGs drift from this script.
The check compares decoded pixels, not file bytes: zlib builds (zlib, zlib-ng)
may compress the same pixels to different bytes.

Usage: gen_app_icon.py [--check] [output-dir]   (default: App/Resources)
"""

import argparse
import math
import struct
import sys
import zlib
from pathlib import Path

BG_CENTER = (0x06, 0x30, 0x3C)
BG_EDGE = (0x02, 0x05, 0x09)
ACCENT = (0x2F, 0x6B, 0xFF)
SECONDARY = (0x22, 0xE4, 0xF0)

# iPhone home-screen icon (60 pt) at 2x and 3x; CFBundleIconFiles names the base.
SIZES = {"AppIcon60x60@2x.png": 120, "AppIcon60x60@3x.png": 180}

# The curve, in unit coordinates: a low-shelf lift, a mid dip and a presence peak.
BUMPS = ((0.18, 0.13, 0.16), (0.50, 0.12, -0.13), (0.78, 0.09, 0.15))


def curve(u: float) -> float:
    """Height of the curve at u in [0, 1]; 0.5 is the vertical centre."""
    return 0.5 - sum(a * math.exp(-(((u - c) / w) ** 2)) for c, w, a in BUMPS)


def mix(a: tuple, b: tuple, t: float) -> tuple:
    return tuple(x + (y - x) * t for x, y in zip(a, b))


def pixel(x: int, y: int, size: int) -> tuple:
    u, v = (x + 0.5) / size, (y + 0.5) / size
    # Radial background, lit slightly above centre.
    r = min(1.0, math.hypot(u - 0.5, v - 0.42) / 0.75)
    color = mix(BG_CENTER, BG_EDGE, r)
    # Anti-aliased stroke: perpendicular distance from the curve, approximated
    # by the vertical distance scaled by the local slope.
    if 0.1 <= u <= 0.9:
        h = 1e-3
        slope = (curve(u + h) - curve(u - h)) / (2 * h)
        dist_px = abs(v - curve(u)) / math.sqrt(1 + slope * slope) * size
        half_width = size * 0.035
        coverage = max(0.0, min(1.0, half_width + 0.5 - dist_px))
        stroke = mix(ACCENT, SECONDARY, (u - 0.1) / 0.8)
        color = mix(color, stroke, coverage)
    return tuple(int(round(c)) for c in color)


def scanlines(size: int) -> bytes:
    """Raw PNG image data: each row is filter type 0 (none) then RGB bytes."""
    rows = bytearray()
    for y in range(size):
        rows.append(0)
        for x in range(size):
            rows.extend(pixel(x, y, size))
    return bytes(rows)


def png(size: int) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    header = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)  # 8-bit RGB, opaque
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(scanlines(size), 9))
        + chunk(b"IEND", b"")
    )


def decoded_scanlines(data: bytes) -> bytes:
    """The decompressed IDAT data of a PNG this script wrote (no filters)."""
    pos, idat = 8, b""
    while pos < len(data):
        (length,) = struct.unpack(">I", data[pos : pos + 4])
        kind = data[pos + 4 : pos + 8]
        if kind == b"IDAT":
            idat += data[pos + 8 : pos + 8 + length]
        pos += 12 + length
    return zlib.decompress(idat)


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate the Timbre app icon.")
    parser.add_argument(
        "--check", action="store_true", help="fail if the PNGs are stale"
    )
    parser.add_argument("out", nargs="?", type=Path, default=Path("App/Resources"))
    args = parser.parse_args()

    stale = []
    for name, size in SIZES.items():
        path = args.out / name
        if args.check:
            try:
                if decoded_scanlines(path.read_bytes()) != scanlines(size):
                    stale.append(path)
            except (OSError, zlib.error, struct.error):
                stale.append(path)
        else:
            args.out.mkdir(parents=True, exist_ok=True)
            path.write_bytes(png(size))
            print(path)
    for path in stale:
        print(f"{path} is out of date: run scripts/gen_app_icon.py", file=sys.stderr)
    return 1 if stale else 0


if __name__ == "__main__":
    sys.exit(main())
