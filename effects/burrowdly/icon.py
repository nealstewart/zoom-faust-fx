"""Pixel-art icon for burrowdly (twin burrowing tunnel arches with staggered dual-delay echoes)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    w = x1 - x0
    h = y1 - y0
    cy = y0 + int(h * 0.62)

    # Ground horizon line
    d.line([(x0 + 2, cy), (x1 - 2, cy)], fill=INK, width=1)

    # Two nested/offset burrow arches representing Delay 1 (larger) and Delay 2 (Golden Ratio)
    r1 = max(7, scale(11, sc))
    r2 = max(5, int(r1 * 0.68))
    c1x = x0 + int(w * 0.34)
    c2x = x0 + int(w * 0.68)

    # Outer and inner arch for Delay 1 burrow
    d.arc([c1x - r1, cy - r1, c1x + r1, cy + r1], 180, 360, fill=INK, width=max(1, scale(2, sc)))
    ri1 = max(3, r1 - max(3, scale(4, sc)))
    d.arc([c1x - ri1, cy - ri1, c1x + ri1, cy + ri1], 180, 360, fill=INK, width=1)

    # Outer and inner arch for Delay 2 burrow
    d.arc([c2x - r2, cy - r2, c2x + r2, cy + r2], 180, 360, fill=INK, width=max(1, scale(2, sc)))
    ri2 = max(2, r2 - max(2, scale(3, sc)))
    d.arc([c2x - ri2, cy - ri2, c2x + ri2, cy + ri2], 180, 360, fill=INK, width=1)

    # Underground dual-delay echo trails beneath the horizon (staggered pulses)
    y_t1 = cy + max(4, scale(5, sc))
    y_t2 = min(y1 - 2, cy + max(8, scale(10, sc)))
    # Delay 1 pulse ticks
    for fx in (0.14, 0.34, 0.54, 0.74):
        px = x0 + int(w * fx)
        d.line([(px, y_t1 - 1), (px, y_t1 + 2)], fill=INK, width=max(1, scale(2, sc)))
    # Delay 2 Golden Ratio offset pulse ticks
    for fx in (0.26, 0.49, 0.68, 0.86):
        px = x0 + int(w * fx)
        d.line([(px, y_t2 - 1), (px, y_t2 + 1)], fill=INK, width=1)
