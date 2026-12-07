"""Pixel-art icon for peaklim (brickwall ceiling bar & clamped waveform)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2
    w = max(14, scale(20, sc))
    h = max(10, scale(12, sc))

    # Brickwall ceiling & floor bars
    top_y = cy - h // 2 - scale(2, sc)
    bot_y = cy + h // 2 + scale(2, sc)
    d.line([(cx - w, top_y), (cx + w, top_y)], fill=INK, width=2)
    d.line([(cx - w, bot_y), (cx + w, bot_y)], fill=INK, width=2)

    # Dashed center axis
    for dx in range(-w, w, max(3, scale(4, sc))):
        d.line([(cx + dx, cy), (cx + dx + 1, cy)], fill=INK, width=1)

    # Waveform cleanly flattened against the ceiling and floor bars
    pts = [
        (cx - w + 2, cy),
        (cx - w // 2, top_y + 2),
        (cx - w // 4, top_y + 2),
        (cx, cy),
        (cx + w // 4, bot_y - 2),
        (cx + w // 2, bot_y - 2),
        (cx + w - 2, cy),
    ]
    d.line(pts, fill=INK, width=2)
