"""Pixel-art icon for deadram (cracked DIP SRAM IC chip with lifted pin)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2

    # IC body
    bw = scale(8, sc)
    bh = scale(10, sc)
    d.rectangle([cx - bw, cy - bh, cx + bw, cy + bh], outline=INK, width=2)

    # Pin-1 notch at top center
    nw = scale(2, sc)
    d.arc([cx - nw, cy - bh - nw, cx + nw, cy - bh + nw], 0, 180, fill=INK, width=2)

    # Left & right IC pins (4 per side, bottom-right pin lifted/broken!)
    pin_len = scale(4, sc)
    for i in range(4):
        py = cy - bh + scale(3, sc) + i * scale(5, sc)
        d.line([(cx - bw - pin_len, py), (cx - bw, py)], fill=INK, width=2)
        if i == 2:
            # Lifted / cold-soldered address pin with spark
            d.line([(cx + bw, py), (cx + bw + pin_len, py - scale(2, sc))], fill=INK, width=2)
            d.line([(cx + bw + pin_len + scale(1, sc), py - scale(4, sc)),
                    (cx + bw + pin_len + scale(3, sc), py - scale(5, sc))], fill=INK, width=1)
        else:
            d.line([(cx + bw, py), (cx + bw + pin_len, py)], fill=INK, width=2)

    # Diagonal crack across the IC package
    crack = [
        (cx - bw + scale(2, sc), cy - scale(4, sc)),
        (cx - scale(1, sc), cy - scale(1, sc)),
        (cx + scale(1, sc), cy + scale(2, sc)),
        (cx + bw - scale(2, sc), cy + scale(5, sc)),
    ]
    d.line(crack, fill=INK, width=max(1, scale(1, sc)))
