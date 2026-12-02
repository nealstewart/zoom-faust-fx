"""Pixel-art icon for wavefold (West-Coast multi-folded sine wave)."""

import math
from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    w = max(1, x1 - x0)
    h = max(1, y1 - y0 - 4)
    cy = (y0 + y1) // 2

    # Dashed fold threshold rails
    for x in range(x0, x1 + 1, 4):
        d.line([x, y0 + 4, min(x1, x + 1), y0 + 4], fill=INK, width=1)
        d.line([x, y1 - 4, min(x1, x + 1), y1 - 4], fill=INK, width=1)

    # Folded waveform: sin(3.6 * sin(2*pi*u))
    pts = []
    amp = max(2.0, h * 0.42)
    for x in range(x0, x1 + 1):
        u = (x - x0) / w
        v = math.sin(3.6 * math.sin(2.0 * math.pi * u))
        py = int(round(cy - v * amp))
        pts.append((x, py))
    d.line(pts, fill=INK, width=2)
