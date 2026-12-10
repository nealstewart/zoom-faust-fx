"""Pixel-art icon for badsamp (dying 90s sampler floppy disk with crack & spark)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # 3.5" floppy disk shell (with top-right chamfer)
    bw = scale(10, sc)
    bh = scale(10, sc)
    c = scale(3, sc)
    poly = [
        (cx - bw, cy - bh),
        (cx + bw - c, cy - bh),
        (cx + bw, cy - bh + c),
        (cx + bw, cy + bh),
        (cx - bw, cy + bh),
    ]
    d.polygon(poly, outline=INK, width=2)

    # Bent metal shutter at top
    d.rectangle([cx - scale(5, sc), cy - bh, cx + scale(4, sc), cy - bh + scale(6, sc)], fill=INK)

    # Label area at bottom
    d.rectangle([cx - scale(7, sc), cy + scale(1, sc), cx + scale(7, sc), cy + bh - scale(2, sc)], outline=INK, width=1)

    # Fault lightning bolt cracking across the disk
    bolt = [
        (cx - scale(6, sc), cy - scale(2, sc)),
        (cx, cy),
        (cx - scale(2, sc), cy + scale(3, sc)),
        (cx + scale(6, sc), cy + scale(6, sc)),
    ]
    d.line(bolt, fill=INK, width=2)
