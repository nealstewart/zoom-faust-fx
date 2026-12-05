"""Pixel-art icon for midivb2 (Alesis MidiVerb II 2-digit 7-segment LED rack motif)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, BG, scale


def _draw_7seg(d: ImageDraw.ImageDraw, x0: int, y0: int, w: int, h: int, segs: str, color: int, lw: int) -> None:
    """Draw a crisp 7-segment digit inside [x0, y0, x0+w, y0+h]."""
    x1 = x0 + w
    y1 = y0 + h
    ym = (y0 + y1) // 2
    if "a" in segs:
        d.line([(x0 + 1, y0), (x1 - 1, y0)], fill=color, width=lw)
    if "b" in segs:
        d.line([(x1, y0 + 1), (x1, ym - 1)], fill=color, width=lw)
    if "c" in segs:
        d.line([(x1, ym + 1), (x1, y1 - 1)], fill=color, width=lw)
    if "d" in segs:
        d.line([(x0 + 1, y1), (x1 - 1, y1)], fill=color, width=lw)
    if "e" in segs:
        d.line([(x0, ym + 1), (x0, y1 - 1)], fill=color, width=lw)
    if "f" in segs:
        d.line([(x0, y0 + 1), (x0, ym - 1)], fill=color, width=lw)
    if "g" in segs:
        d.line([(x0 + 1, ym), (x1 - 1, ym)], fill=color, width=lw)


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    w = max(1, x1 - x0)
    h = max(1, y1 - y0)

    # Dark MidiVerb II 1U rack faceplate with iconic "49" (Bloom) 7-segment LED display
    ry0 = y0 + scale(2, sc)
    ry1 = ry0 + max(14, int(h * 0.56))
    d.rectangle([x0, ry0, x1, ry1], fill=INK)

    # Two 7-segment digits "49" centered in the rack window
    dw = max(6, int(w * 0.24))
    dh = max(10, ry1 - ry0 - scale(6, sc))
    gap = max(3, scale(4, sc))
    total_w = dw * 2 + gap
    dx0 = x0 + (w - total_w) // 2
    dy0 = ry0 + (ry1 - ry0 - dh) // 2
    lw = max(1, scale(1.8, sc))
    _draw_7seg(d, dx0, dy0, dw, dh, "fgbc", BG, lw)       # "4"
    _draw_7seg(d, dx0 + dw + gap, dy0, dw, dh, "abfgcd", BG, lw)  # "9"

    # Lower half: rising Bloom multi-tap reverb bars
    by1 = y1 - scale(2, sc)
    bar_area_h = max(6, by1 - ry1 - scale(4, sc))
    heights = [0.22, 0.38, 0.58, 0.80, 1.0, 0.65, 0.38, 0.20]
    n = len(heights)
    step = max(2, w // n)
    bw = max(1, step - max(1, scale(1.5, sc)))
    for i, frac in enumerate(heights):
        bx0 = x0 + i * step + 1
        bx1 = min(x1 - 1, bx0 + bw)
        bh = max(2, int(round(bar_area_h * frac)))
        d.rectangle([bx0, by1 - bh, bx1, by1], fill=INK)
