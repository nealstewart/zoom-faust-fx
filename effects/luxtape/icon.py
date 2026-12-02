"""Pixel-art icon for luxtape (twin reel-to-reel tape deck spools + magnetic head)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import BG, INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Twin tape reels (top-left & top-right)
    r_out = max(5, scale(7, sc))
    r_in = max(2, scale(2, sc))
    rx_off = max(6, scale(8, sc))
    ry = cy - scale(3, sc)

    for sx in (-1, 1):
        rcx = cx + sx * rx_off
        d.ellipse([rcx - r_out, ry - r_out, rcx + r_out, ry + r_out], outline=INK, width=2)
        d.ellipse([rcx - r_in, ry - r_in, rcx + r_in, ry + r_in], fill=INK)
        # 3 reel spokes
        d.line([(rcx, ry - r_out + 2), (rcx, ry - r_in)], fill=INK, width=1)
        d.line([(rcx - r_out + 2, ry + 2), (rcx - r_in, ry + 1)], fill=INK, width=1)
        d.line([(rcx + r_out - 2, ry + 2), (rcx + r_in, ry + 1)], fill=INK, width=1)

    # Tape path down to capstan/head block
    hy = cy + scale(7, sc)
    hw = max(4, scale(6, sc))
    d.line([(cx - rx_off - r_out + 1, ry + 2), (cx - hw - scale(2, sc), hy)], fill=INK, width=1)
    d.line([(cx + rx_off + r_out - 1, ry + 2), (cx + hw + scale(2, sc), hy)], fill=INK, width=1)
    d.line([(cx - hw - scale(2, sc), hy), (cx + hw + scale(2, sc), hy)], fill=INK, width=1)

    # Magnetic head block (centered below reels)
    hh = max(3, scale(4, sc))
    d.rectangle([cx - hw // 2, hy - hh, cx + hw // 2, hy + 1], fill=INK)
    # Gap line in the head
    d.line([(cx, hy - hh + 1), (cx, hy)], fill=BG, width=1)
