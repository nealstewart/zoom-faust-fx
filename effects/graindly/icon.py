"""Pixel-art icon for graindly (scattered grain cloud trailing off a delay line)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cy = (y0 + y1) // 2
    w = x1 - x0

    # Shrinking parabolic grain envelopes marching left -> right (delay repeats)
    x = x0 + 2
    gw = max(8, scale(12, sc))
    gh = max(8, scale(13, sc))
    while x + gw < x1 - 1 and gw >= 3:
        d.arc([x, cy - gh, x + gw, cy + gh], 180, 360, fill=INK, width=1)
        d.line([(x, cy), (x + gw, cy)], fill=INK, width=1)
        x += gw + 2
        gw = max(3, int(gw * 0.78))
        gh = max(3, int(gh * 0.72))

    # Sprayed grain dots above / below the line
    pts = ((0.15, -0.30), (0.32, 0.28), (0.48, -0.22), (0.61, 0.33), (0.74, -0.34), (0.86, 0.20), (0.93, -0.12))
    hh = (y1 - y0) // 2
    r = max(1, scale(1, sc))
    for fx, fy in pts:
        px = x0 + int(fx * w)
        py = cy + int(fy * hh)
        d.ellipse([px - r, py - r, px + r, py + r], fill=INK)
