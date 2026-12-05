"""Pixel-art icon for bussat (bus compressor VU meter + warm transformer coils)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import BG, INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Compact upper VU meter
    mw = max(12, scale(18, sc))
    mh = max(6, scale(8, sc))
    my0 = cy - scale(12, sc)
    my1 = my0 + mh * 2 - scale(4, sc)
    d.rectangle([cx - mw, my0, cx + mw, my1], outline=INK, width=2)
    d.line([(cx, my1 - 1), (cx + scale(5, sc), my0 + scale(3, sc))], fill=INK, width=2)

    # Transformer core & primary/secondary coils below the meter
    ty0 = my1 + scale(3, sc)
    ty1 = cy + scale(12, sc)
    # Dual vertical core bars
    d.line([(cx - 1, ty0), (cx - 1, ty1)], fill=INK, width=1)
    d.line([(cx + 1, ty0), (cx + 1, ty1)], fill=INK, width=1)

    # 3 coil loops on left & right of transformer core
    loops = 3
    step = max(3, (ty1 - ty0) // loops)
    r = max(2, step // 2)
    for i in range(loops):
        ly = ty0 + i * step
        d.arc([cx - scale(9, sc), ly, cx - 2, ly + r * 2], start=270, end=90, fill=INK, width=1)
        d.arc([cx + 2, ly, cx + scale(9, sc), ly + r * 2], start=90, end=270, fill=INK, width=1)
