"""Pixel-art icon for solina (ARP/Eminent Solina 3-phase dual-LFO string ensemble)."""

import math
from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, BG, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    w = max(1, x1 - x0)
    h = max(1, y1 - y0)

    # Top 70s string-machine wooden/rocker tab strip (3 tabs: VIOLA / VIOLIN / CELLO)
    ty0 = y0 + scale(2, sc)
    ty1 = ty0 + max(7, int(h * 0.24))
    gap = max(2, scale(2.5, sc))
    tab_w = max(5, (w - gap * 2) // 3)
    for i in range(3):
        tx0 = x0 + i * (tab_w + gap)
        tx1 = min(x1, tx0 + tab_w)
        if i == 1:
            d.rectangle([tx0, ty0, tx1, ty1], fill=INK)
        else:
            d.rectangle([tx0, ty0, tx1, ty1], outline=INK, width=max(1, scale(1.2, sc)))

    # Lower area: 3-phase (0 / 120 / 240 deg) dual-LFO (slow + fast vibrato) string waves
    cy = (ty1 + y1) // 2 + scale(1, sc)
    amp_lo = max(4, (y1 - ty1 - scale(8, sc)) * 0.34)
    amp_hi = max(1.5, amp_lo * 0.24)
    for phase, lw in [(0.0, 2), (2.094, 1), (4.188, 1)]:
        pts = []
        for x in range(x0, x1 + 1):
            t = (x - x0) / w
            val = (
                math.sin(t * math.pi * 2.0 + phase) * amp_lo
                + math.sin(t * math.pi * 10.0 + phase) * amp_hi
            )
            y = cy - int(round(val))
            pts.append((x, y))
        d.line(pts, fill=INK, width=lw)
