"""Pixel-art icon for disruptor (broken contact switch with electric arc spark)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Left & right horizontal contact leads
    pad = scale(4, sc)
    gap = scale(6, sc)
    lead_y = cy + scale(3, sc)
    d.line([(x0 + pad, lead_y), (cx - gap, lead_y)], fill=INK, width=2)
    d.line([(cx + gap, lead_y), (x1 - pad, lead_y)], fill=INK, width=2)

    # Contact terminals (filled dots)
    r = max(2, scale(2, sc))
    d.ellipse([cx - gap - r, lead_y - r, cx - gap + r, lead_y + r], fill=INK)
    d.ellipse([cx + gap - r, lead_y - r, cx + gap + r, lead_y + r], fill=INK)

    # Hinged switch blade lifted slightly (intermittent contact gap)
    blade_x1 = cx + gap - scale(2, sc)
    blade_y1 = lead_y - scale(7, sc)
    d.line([(cx - gap, lead_y), (blade_x1, blade_y1)], fill=INK, width=2)

    # Jagged arc lightning bolt jumping across the air gap
    bolt = [
        (cx - scale(2, sc), lead_y - scale(13, sc)),
        (cx + scale(3, sc), lead_y - scale(13, sc)),
        (cx - scale(1, sc), lead_y - scale(7, sc)),
        (cx + scale(4, sc), lead_y - scale(7, sc)),
        (cx + scale(1, sc), lead_y - scale(1, sc)),
    ]
    d.line(bolt, fill=INK, width=max(1, scale(1, sc)))

    # Small oxide spark ticks around the gap
    sp = scale(3, sc)
    d.line([(cx + gap + sp, lead_y - scale(8, sc)), (cx + gap + sp + 2, lead_y - scale(10, sc))], fill=INK, width=1)
    d.line([(cx - gap - sp, lead_y - scale(8, sc)), (cx - gap - sp - 2, lead_y - scale(10, sc))], fill=INK, width=1)
