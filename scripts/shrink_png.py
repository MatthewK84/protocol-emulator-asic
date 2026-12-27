#!/usr/bin/env python3
"""Reduce PNG files in place to a 256-colour palette. Needs Pillow."""

from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image

COLORS = 256


def shrink(path: Path) -> int:
    """Rewrite one PNG and return its new size in bytes."""
    with Image.open(path) as image:
        rgb = image.convert("RGB")
    small = rgb.quantize(colors=COLORS, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.FLOYDSTEINBERG)
    small.save(path, optimize=True)
    return path.stat().st_size


def main() -> int:
    for name in sys.argv[1:]:
        path = Path(name)
        print(f"{path.name}: {path.stat().st_size // 1024} KB to {shrink(path) // 1024} KB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
