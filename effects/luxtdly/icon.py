"""Pixel-art icon for luxtdly (twin tape reels feeding a 3-head tape echo loop)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import BG, INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Twin tape reels (top-left & top-right)
    r_out = max(5, scale(6, sc))
    r_in = max(2, scale(2, sc))
    rx_off = max(6, scale(8, sc))
    ry = cy - scale(4, sc)

    for sx in (-1, 1):
        rcx = cx + sx * rx_off
        d.ellipse([rcx - r_out, ry - r_out, rcx + r_out, ry + r_out], outline=INK, width=2)
        d.ellipse([rcx - r_in, ry - r_in, rcx + r_in, ry + r_in], fill=INK)
        # 3 reel spokes
        d.line([(rcx, ry - r_out + 2), (rcx, ry - r_in)], fill=INK, width=1)
        d.line([(rcx - r_out + 2, ry + 2), (rcx - r_in, ry + 1)], fill=INK, width=1)
        d.line([(rcx + r_out - 2, ry + 2), (rcx + r_in, ry + 1)], fill=INK, width=1)

    # Tape loop path running down across 3 playheads
    hy = cy + scale(7, sc)
    span = max(8, scale(11, sc))
    d.line([(cx - rx_off - r_out + 1, ry + 2), (cx - span, hy)], fill=INK, width=1)
    d.line([(cx + rx_off + r_out - 1, ry + 2), (cx + span, hy)], fill=INK, width=1)
    d.line([(cx - span, hy), (cx + span, hy)], fill=INK, width=1)

    # 3 multi-head magnetic playhead blocks along the tape path
    hh = max(3, scale(4, sc))
    hw = max(2, scale(3, sc))
    h_step = max(4, scale(6, sc))
    for offset in (-h_step, 0, h_step):
        hx = cx + offset
        d.rectangle([hx - hw // 2, hy - hh, hx + hw // 2, hy + 1], fill=INK)
        # Tiny magnetic gap slit in each head
        d.line([(hx, hy - hh + 1), (hx, hy)], fill=BG, width=1)
