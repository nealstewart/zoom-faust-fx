"""Pixel-art icon for bluedrv (Boss BD-2 style compact stompbox with sparkling diode wave)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, draw_knob, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Iconic Boss 3-knob triangle (Level, Tone, Gain)
    kr = max(3, scale(4, sc))
    dx = max(8, scale(11, sc))
    draw_knob(d, cx - dx, y0 + scale(8, sc),  kr, angle_deg=20)
    draw_knob(d, cx + dx, y0 + scale(8, sc),  kr, angle_deg=-25)
    draw_knob(d, cx,      y0 + scale(15, sc), kr, angle_deg=15)

    # Asymmetric soft-clipped wave + sparkle star in lower half
    wy = cy + scale(8, sc)
    amp = max(4, scale(5, sc))
    w = max(13, scale(17, sc))
    pts = [
        (cx - w,                wy),
        (cx - w // 2,           wy - amp),
        (cx,                    wy),
        (cx + w // 2,           wy + amp - 1),
        (cx + w,                wy),
    ]
    d.line(pts, fill=INK, width=2)
