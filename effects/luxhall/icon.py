"""Pixel-art icon for luxhall (cathedral arch + expanding cloud waves)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import BG, INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Outer cathedral arch frame
    aw = max(10, scale(14, sc))
    ah = max(12, scale(16, sc))
    top_y = cy - ah // 2 - scale(1, sc)
    bot_y = cy + ah // 2 + scale(2, sc)
    d.arc([cx - aw, top_y, cx + aw, top_y + aw * 2], 180, 360, fill=INK, width=2)
    d.line([(cx - aw, top_y + aw), (cx - aw, bot_y)], fill=INK, width=2)
    d.line([(cx + aw, top_y + aw), (cx + aw, bot_y)], fill=INK, width=2)
    d.line([(cx - aw - scale(3, sc), bot_y), (cx + aw + scale(3, sc), bot_y)], fill=INK, width=1)

    # Inner glowing starburst / cloud shimmer
    r1 = max(3, scale(5, sc))
    d.ellipse([cx - r1, cy - r1, cx + r1, cy + r1], outline=INK, width=1)
    for dx, dy in ((0, -1), (0, 1), (-1, 0), (1, 0)):
        d.line(
            [(cx + dx * (r1 + 1), cy + dy * (r1 + 1)), (cx + dx * (r1 + scale(4, sc)), cy + dy * (r1 + scale(4, sc)))],
            fill=INK,
            width=1,
        )

    # Expanding reverb reflection arcs
    for rad in (scale(9, sc), scale(13, sc)):
        d.arc([cx - rad, bot_y - rad - 1, cx + rad, bot_y + rad - 1], 205, 335, fill=INK, width=1)
