"""Pixel-art icon for samp950 (classic 1988 12-bit rack sampler with floppy slot & LCD)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2
    pad = scale(2, sc)

    # Rack sampler faceplate outline
    rx0, ry0 = x0 + pad, cy - scale(9, sc)
    rx1, ry1 = x1 - pad, cy + scale(9, sc)
    d.rectangle([rx0, ry0, rx1, ry1], outline=INK, width=2)

    # Top-left green/mono LCD screen
    d.rectangle([rx0 + scale(3, sc), ry0 + scale(3, sc), cx + scale(2, sc), cy - scale(1, sc)], fill=INK)

    # Bottom-left 3.5" floppy drive slot + eject button
    fy = cy + scale(4, sc)
    d.line([(rx0 + scale(3, sc), fy), (cx + scale(1, sc), fy)], fill=INK, width=2)
    d.rectangle([cx - scale(2, sc), fy + scale(2, sc), cx + scale(1, sc), fy + scale(4, sc)], fill=INK)

    # Right-side data wheel / S950 filter knob
    kx = rx1 - scale(6, sc)
    kr = scale(4, sc)
    d.ellipse([kx - kr, cy - kr, kx + kr, cy + kr], outline=INK, width=2)
    d.line([(kx, cy), (kx + scale(2, sc), cy - scale(2, sc))], fill=INK, width=2)
