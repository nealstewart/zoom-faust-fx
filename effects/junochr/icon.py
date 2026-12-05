"""Pixel-art icon for junochr (Roland Juno I / II BBD chorus buttons)."""

from typing import Tuple

from PIL import ImageDraw
from pixel_icons import INK, BG, scale


def draw_art(d: ImageDraw.ImageDraw, box: Tuple[int, int, int, int], sc: float) -> None:
    x0, y0, x1, y1 = box
    w = max(1, x1 - x0)
    h = max(1, y1 - y0)

    # Top Juno-style striped panel bar
    bar_h = max(2, scale(3, sc))
    d.rectangle([x0, y0 + scale(2, sc), x1, y0 + scale(2, sc) + bar_h], fill=INK)

    # Two iconic Juno Chorus push-buttons: "I" (left) and "II" (right, pressed/filled)
    gap = max(3, scale(4, sc))
    btn_w = max(8, (w - gap * 3) // 2)
    btn_h = max(10, int(h * 0.48))
    by0 = y0 + scale(9, sc)
    by1 = min(y1 - scale(6, sc), by0 + btn_h)

    # Button I (outline)
    b1x0 = x0 + gap
    b1x1 = b1x0 + btn_w
    d.rectangle([b1x0, by0, b1x1, by1], outline=INK, width=max(1, scale(1.5, sc)))
    cx1 = (b1x0 + b1x1) // 2
    iy0, iy1 = by0 + scale(4, sc), by1 - scale(4, sc)
    d.line([(cx1, iy0), (cx1, iy1)], fill=INK, width=max(1, scale(2, sc)))

    # Button II (solid ink with inverted Roman II)
    b2x0 = b1x1 + gap
    b2x1 = min(x1 - gap, b2x0 + btn_w)
    d.rectangle([b2x0, by0, b2x1, by1], fill=INK)
    cx2 = (b2x0 + b2x1) // 2
    off = max(2, scale(2.5, sc))
    d.line([(cx2 - off, iy0), (cx2 - off, iy1)], fill=BG, width=max(1, scale(1.5, sc)))
    d.line([(cx2 + off, iy0), (cx2 + off, iy1)], fill=BG, width=max(1, scale(1.5, sc)))

    # Bottom dual opposite-phase triangle BBD wave hint
    wy = y1 - scale(3, sc)
    amp = max(2, scale(2.5, sc))
    segs = 4
    pts = []
    for i in range(segs + 1):
        px = x0 + int(round(w * i / segs))
        py = wy - amp if (i % 2 == 1) else wy + amp
        pts.append((px, py))
    d.line(pts, fill=INK, width=1)
