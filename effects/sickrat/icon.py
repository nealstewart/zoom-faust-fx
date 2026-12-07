"""Pixel-art icon for sickrat (broken 1N914 diode symbol with spark arc)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Horizontal leads with a cold-solder gap on the right leg
    pad = scale(3, sc)
    d.line([(x0 + pad, cy), (cx - scale(5, sc), cy)], fill=INK, width=2)
    d.line([(cx + scale(7, sc), cy), (x1 - pad, cy)], fill=INK, width=2)

    # Diode triangle (pointing right)
    tri = [
        (cx - scale(5, sc), cy - scale(6, sc)),
        (cx - scale(5, sc), cy + scale(6, sc)),
        (cx + scale(3, sc), cy),
    ]
    d.polygon(tri, outline=INK, fill=INK)

    # Cathode bar (tilted / lifted slightly to suggest broken leg)
    bx = cx + scale(4, sc)
    d.line([(bx, cy - scale(7, sc)), (bx + scale(1, sc), cy + scale(5, sc))], fill=INK, width=2)

    # Spark ticks around the broken diode cathode
    d.line([(cx + scale(6, sc), cy - scale(8, sc)), (cx + scale(8, sc), cy - scale(10, sc))], fill=INK, width=1)
    d.line([(cx + scale(6, sc), cy + scale(7, sc)), (cx + scale(8, sc), cy + scale(9, sc))], fill=INK, width=1)
