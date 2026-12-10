"""Pixel-art icon for badbus (failing I2S serial clock wave with fault spark)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2
    pad = scale(3, sc)

    # Top bus trace: clean square clock -> broken gap -> jittered pulse
    ty = cy - scale(6, sc)
    bh = scale(4, sc)
    pts_l = [
        (x0 + pad, ty),
        (x0 + pad + scale(4, sc), ty),
        (x0 + pad + scale(4, sc), ty - bh),
        (cx - scale(4, sc), ty - bh),
        (cx - scale(4, sc), ty),
    ]
    d.line(pts_l, fill=INK, width=2)

    pts_r = [
        (cx + scale(4, sc), ty - bh),
        (cx + scale(8, sc), ty - bh),
        (cx + scale(8, sc), ty),
        (x1 - pad, ty),
    ]
    d.line(pts_r, fill=INK, width=2)

    # Bottom bus trace: stepped ZOH staircase
    by = cy + scale(7, sc)
    stair = [
        (x0 + pad, by),
        (cx - scale(6, sc), by),
        (cx - scale(6, sc), by - scale(4, sc)),
        (cx + scale(2, sc), by - scale(4, sc)),
        (cx + scale(2, sc), by + scale(2, sc)),
        (x1 - pad, by + scale(2, sc)),
    ]
    d.line(stair, fill=INK, width=2)

    # Fault lightning bolt across the serial clock gap
    bolt = [
        (cx + scale(1, sc), ty - bh - scale(2, sc)),
        (cx - scale(2, sc), cy - scale(1, sc)),
        (cx + scale(2, sc), cy + scale(1, sc)),
        (cx - scale(1, sc), by - scale(1, sc)),
    ]
    d.line(bolt, fill=INK, width=max(1, scale(1, sc)))
