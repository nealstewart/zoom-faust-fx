"""Pixel-art icon for jnglcmp (Diamond-style optical compressor diamond + Tilt EQ seesaw)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Diamond outline (nod to Diamond CPR-1 optical compressor)
    rx = max(10, scale(14, sc))
    ry = max(9, scale(12, sc))
    d.polygon(
        [(cx, cy - ry), (cx + rx, cy), (cx, cy + ry), (cx - rx, cy)],
        outline=INK,
        width=2,
    )

    # Tilt EQ seesaw line angled upward to the right (bright jangle tilt)
    tw = max(7, scale(9, sc))
    th = max(3, scale(4, sc))
    d.line([(cx - tw, cy + th), (cx + tw, cy - th)], fill=INK, width=2)

    # Fulcrum dot at center (900 Hz)
    pr = max(2, scale(2, sc))
    d.ellipse([cx - pr, cy - pr, cx + pr, cy + pr], fill=INK)
