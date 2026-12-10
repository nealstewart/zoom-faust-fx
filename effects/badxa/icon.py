"""Pixel-art icon for badxa (cracked 32-bit optical disc with twisted Gaussian bell)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Optical disc outer ring & center spindle hole
    r = min(x1 - x0, y1 - y0) // 2 - scale(2, sc)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=INK, width=2)
    ir = max(2, scale(3, sc))
    d.ellipse([cx - ir, cy - ir, cx + ir, cy + ir], outline=INK, width=2)

    # Jagged scratch / crack cutting through the XA data track
    crack = [
        (cx - r + scale(2, sc), cy - scale(5, sc)),
        (cx - scale(3, sc), cy - scale(2, sc)),
        (cx + scale(1, sc), cy - scale(5, sc)),
        (cx + r - scale(2, sc), cy - scale(1, sc)),
    ]
    d.line(crack, fill=INK, width=2)

    # Inverted/twisted Gaussian spike at bottom half of disc
    bell = [
        (cx - scale(6, sc), cy + scale(4, sc)),
        (cx - scale(2, sc), cy + scale(3, sc)),
        (cx, cy + scale(8, sc)),
        (cx + scale(2, sc), cy + scale(3, sc)),
        (cx + scale(6, sc), cy + scale(4, sc)),
    ]
    d.line(bell, fill=INK, width=2)
