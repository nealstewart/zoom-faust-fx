"""Pixel-art icon for datdesk (Tascam channel strip into 1990s DAT deck)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import BG, INK, draw_knob, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    # Top half: compact DAT cassette shell with twin reels
    cx0, cy0 = x0 + scale(3, sc), y0 + scale(3, sc)
    cx1, cy1 = x1 - scale(3, sc), y0 + scale(17, sc)
    d.rectangle([cx0, cy0, cx1, cy1], outline=INK, width=1)
    # Cassette window & twin hubs
    my = (cy0 + cy1) // 2
    r = max(2, scale(2.8, sc))
    lx = x0 + scale(11, sc)
    rx = x1 - scale(11, sc)
    d.ellipse([lx - r, my - r, lx + r, my + r], fill=INK)
    d.ellipse([lx - 1, my - 1, lx + 1, my + 1], fill=BG)
    d.ellipse([rx - r, my - r, rx + r, my + r], fill=INK)
    d.ellipse([rx - 1, my - 1, rx + 1, my + 1], fill=BG)
    # Center tape bridge
    d.line([lx + r + 1, my, rx - r - 1, my], fill=INK, width=1)

    # Bottom half: peak LED bargraph pushed into 0 dBFS + trim knob
    ky = y1 - scale(8, sc)
    draw_knob(d, x0 + scale(9, sc), ky, max(3, scale(4, sc)), 40)
    # Horizontal LED meter bars (hot signal hitting 0 dBFS rail!)
    mx0 = x0 + scale(17, sc)
    mx1 = x1 - scale(3, sc)
    for i in range(4):
        bx = mx0 + i * scale(4, sc)
        if bx + 2 <= mx1:
            d.rectangle([bx, ky - 3, bx + 2, ky + 3], fill=INK)
