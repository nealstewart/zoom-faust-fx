"""Pixel-art icon for symph90 (Yamaha SPX90 1U rack / LED meter + 3-voice shimmer)."""

import math
from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, BG, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    w = max(1, x1 - x0)
    h = max(1, y1 - y0)

    # Top 1U rack faceplate strip with 2-digit LED window + segmented bar meter
    ry0 = y0 + scale(2, sc)
    ry1 = ry0 + max(10, int(h * 0.36))
    d.rectangle([x0, ry0, x1, ry1], fill=INK)

    # Bright LED meter dots inside the rack strip
    seg_n = 5
    seg_w = max(2, scale(2.5, sc))
    seg_gap = max(2, scale(2, sc))
    mx0 = x0 + scale(3, sc)
    my_mid = (ry0 + ry1) // 2
    for i in range(seg_n):
        sx0 = mx0 + i * (seg_w + seg_gap)
        if sx0 + seg_w < x1 - scale(14, sc):
            d.rectangle([sx0, my_mid - scale(2, sc), sx0 + seg_w, my_mid + scale(2, sc)], fill=BG)

    # "90" display box on right of rack faceplate
    dx1 = x1 - scale(3, sc)
    dx0 = dx1 - max(8, scale(10, sc))
    d.rectangle([dx0, ry0 + scale(2, sc), dx1, ry1 - scale(2, sc)], outline=BG, width=1)

    # Lower half: 3-phase crystalline Symphonic chorus waves
    wy = (ry1 + y1) // 2 + scale(1, sc)
    amp = max(4, (y1 - ry1 - scale(6, sc)) * 0.42)
    for phase, lw in [(0.0, 2), (2.094, 1), (4.188, 1)]:
        pts = []
        for x in range(x0, x1 + 1):
            t = (x - x0) / w
            y = wy - int(round(math.sin(t * math.pi * 2.2 + phase) * amp))
            pts.append((x, y))
        d.line(pts, fill=INK, width=lw)
