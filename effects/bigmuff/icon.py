"""Pixel-art icon for bigmuff (classic 3-knob Big Muff Pi with square-ish fuzz wave)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, draw_knob, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Three iconic Big Muff knobs across upper half
    kr = max(3, scale(4, sc))
    ky = y0 + scale(9, sc)
    dx = max(9, scale(12, sc))
    draw_knob(d, cx - dx, ky, kr, angle_deg=-35)
    draw_knob(d, cx,      ky, kr, angle_deg=10)
    draw_knob(d, cx + dx, ky, kr, angle_deg=45)

    # Thick squared-off fuzz waveform ("wall of fuzz") across lower half
    wy = cy + scale(6, sc)
    amp = max(4, scale(6, sc))
    w = max(14, scale(18, sc))
    pts = [
        (cx - w,           wy),
        (cx - w + scale(3, sc), wy - amp),
        (cx - scale(3, sc),     wy - amp),
        (cx,                    wy + amp),
        (cx + w - scale(4, sc), wy + amp),
        (cx + w,                wy),
    ]
    d.line(pts, fill=INK, width=2)
