"""Pixel-art icon for badcodec (5-band spectral bars with dropped packet gaps)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    bot = y1 - scale(3, sc)
    top = y0 + scale(3, sc)
    h_max = max(8, bot - top)

    # 5 spectral subband columns; upper bands show dropped/frozen packet gaps
    bar_w = max(2, scale(3, sc))
    gap = max(2, scale(2, sc))
    total_w = 5 * bar_w + 4 * gap
    sx = cx - total_w // 2

    heights = [0.85, 0.72, 0.58, 0.90, 0.65]
    for i, h_frac in enumerate(heights):
        bx0 = sx + i * (bar_w + gap)
        bx1 = bx0 + bar_w
        bh = int(h_max * h_frac)
        by0 = bot - bh
        if i == 0:
            # Solid protected sub-anchor band
            d.rectangle([bx0, by0, bx1, bot], fill=INK)
        elif i in (2, 4):
            # Dropped packet hole in the middle of the band
            mid_y = bot - bh // 2
            d.rectangle([bx0, mid_y + scale(2, sc), bx1, bot], fill=INK)
            d.rectangle([bx0, by0, bx1, mid_y - scale(2, sc)], outline=INK, width=1)
        else:
            # Quantized stepped frame blocks
            step = max(3, scale(3, sc))
            y = bot
            while y > by0 + 1:
                y_next = max(by0, y - step + 1)
                d.rectangle([bx0, y_next, bx1, y], fill=INK)
                y -= step + 1
