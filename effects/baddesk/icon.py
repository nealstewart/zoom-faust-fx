"""Pixel-art icon for baddesk (sparking broken console fader)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # Two vertical mixer fader slots (left normal, right tilted/broken)
    lx = cx - scale(6, sc)
    rx = cx + scale(6, sc)
    top = y0 + scale(3, sc)
    bot = y1 - scale(3, sc)
    d.line([(lx, top), (lx, bot)], fill=INK, width=2)
    d.line([(rx, top), (rx, bot)], fill=INK, width=2)

    # Left fader cap (pushed high)
    cap_w = scale(4, sc)
    cap_h = scale(3, sc)
    ly = top + scale(5, sc)
    d.rectangle([lx - cap_w, ly - cap_h, lx + cap_w, ly + cap_h], fill=INK)

    # Right fader cap (sagged low)
    ry = bot - scale(6, sc)
    d.rectangle([rx - cap_w, ry - cap_h, rx + cap_w, ry + cap_h], fill=INK)

    # Electric arc bolt between the two faders
    bolt = [
        (lx + scale(3, sc), cy - scale(5, sc)),
        (cx + scale(1, sc), cy - scale(2, sc)),
        (cx - scale(1, sc), cy + scale(1, sc)),
        (rx - scale(3, sc), cy + scale(4, sc)),
    ]
    d.line(bolt, fill=INK, width=max(1, scale(1, sc)))
