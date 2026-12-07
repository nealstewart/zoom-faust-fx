"""Pixel-art icon for rotsaw (cracked chainsaw blade with arc gap)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Jagged sawtooth blade split in the middle by an air gap
    pad = scale(3, sc)
    y_base = cy + scale(5, sc)
    y_peak = cy - scale(4, sc)

    left_teeth = [
        (x0 + pad, y_base),
        (x0 + pad + scale(4, sc), y_peak),
        (x0 + pad + scale(5, sc), y_base),
        (cx - scale(3, sc), y_peak),
        (cx - scale(2, sc), y_base),
    ]
    right_teeth = [
        (cx + scale(3, sc), y_base),
        (cx + scale(6, sc), y_peak),
        (cx + scale(7, sc), y_base),
        (x1 - pad, y_peak),
        (x1 - pad, y_base),
    ]
    d.line(left_teeth, fill=INK, width=2)
    d.line(right_teeth, fill=INK, width=2)

    # Spark bolt jumping the cracked blade gap
    bolt = [
        (cx - scale(1, sc), cy - scale(10, sc)),
        (cx + scale(2, sc), cy - scale(5, sc)),
        (cx - scale(1, sc), cy - scale(2, sc)),
        (cx + scale(2, sc), cy + scale(3, sc)),
    ]
    d.line(bolt, fill=INK, width=max(1, scale(1, sc)))
