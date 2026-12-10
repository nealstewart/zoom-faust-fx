"""Pixel-art icon for harmtrm (two out-of-phase harmonic tremolo sine waves)."""

import math
from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    w = max(14, scale(18, sc))
    amp = max(5, scale(7, sc))
    steps = 16

    # Solid high-band wave and dashed out-of-phase low-band wave
    pts_hi = []
    pts_lo = []
    for i in range(steps + 1):
        t = i / steps
        px = int(cx - w + 2 * w * t)
        s = math.sin(2.0 * math.pi * t)
        pts_hi.append((px, int(cy - amp * s)))
        pts_lo.append((px, int(cy + amp * s)))

    d.line(pts_hi, fill=INK, width=2)
    for i in range(0, steps, 2):
        d.line([pts_lo[i], pts_lo[i + 1]], fill=INK, width=1)
