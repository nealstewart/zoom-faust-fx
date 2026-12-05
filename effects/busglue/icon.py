"""Pixel-art icon for busglue (classic analog VCA bus compressor VU meter)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import BG, INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Meter bezel rectangle
    mw = max(14, scale(20, sc))
    mh = max(10, scale(13, sc))
    mx0, my0 = cx - mw, cy - mh
    mx1, my1 = cx + mw, cy + mh - scale(2, sc)
    d.rectangle([mx0, my0, mx1, my1], outline=INK, width=2)

    # Meter scale arc (upper sweep inside bezel)
    arc_r = max(8, scale(13, sc))
    py = my1 + scale(2, sc)
    d.arc([cx - arc_r, py - arc_r, cx + arc_r, py + arc_r], start=215, end=325, fill=INK, width=1)

    # Gain-reduction needle angled left-of-center (subtle -3 dB glue)
    nx = cx - scale(5, sc)
    ny = my0 + scale(4, sc)
    d.line([(cx, my1 - 1), (nx, ny)], fill=INK, width=2)

    # Pivot cap at bottom center of meter
    pr = max(2, scale(2, sc))
    d.ellipse([cx - pr, my1 - pr, cx + pr, my1 + pr], fill=INK)
