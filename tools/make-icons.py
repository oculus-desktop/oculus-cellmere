#!/usr/bin/env python3
"""Writes the hand-tuned small app icons (data/icons/{16,24,32,48,64}.svg).

The 128px master (data/icons/128.svg) is drawn by hand. Scaling it down makes mush, so each
small size drops detail, snaps to the pixel grid and trades the soft shadow for a hairline edge,
as the elementary icon guidelines ask.
"""
import os

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data", "icons")


def sheet(x, y, w, h, r, fold, edge):
    """Sheet with a folded top-right corner and a hairline outline."""
    d = (f"M{x+r} {y}h{w-r-fold}l{fold} {fold}v{h-fold-r}a{r} {r} 0 0 1-{r} {r}H{x+r}"
         f"a{r} {r} 0 0 1-{r}-{r}V{y+r}a{r} {r} 0 0 1 {r}-{r}z")
    return (f'  <path d="{d}" fill="#f6faf7" stroke="#000" stroke-opacity="{edge}" stroke-width="1" paint-order="stroke"/>\n'
            f'  <path d="M{x+w-fold} {y}v{fold-1}a1 1 0 0 0 1 1h{fold-1}z" fill="#c4e0cf"/>')


def rect(x, y, w, h, fill, rx=0, stroke=None):
    outline = f' stroke="{stroke}" stroke-width="1" paint-order="stroke"' if stroke else ""
    return f'  <rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}"{outline}/>'


def line(x, y, w, h):
    return rect(x, y, w, h, "#a9c9b6")


def bars(x, bottom, width, heights, gap=0):
    colours = ["#6cc18f", "#33a06a", "#185c37"]
    return [rect(x + i * (width + gap), bottom - h, width, h, colours[i], 0.5, "#fff") for i, h in enumerate(heights)]


ICONS = {
    64: [sheet(11, 5, 41, 54, 3, 13, 0.25), rect(16, 22, 31, 6, "#107c41", 1),
         line(16, 35, 31, 1), line(16, 42, 31, 1), line(16, 49, 31, 1), line(26, 28, 1, 25), line(36, 28, 1, 25),
         *bars(33, 61, 7, [14, 21, 29], 1)],
    48: [sheet(8, 4, 31, 40, 2.5, 10, 0.25), rect(12, 17, 23, 4, "#107c41", 1),
         line(12, 27, 23, 1), line(12, 33, 23, 1), line(19, 21, 1, 18),
         *bars(25, 45, 5, [10, 16, 22], 1)],
    32: [sheet(6, 2.5, 20, 27, 2, 7, 0.3), rect(9, 11, 14, 3, "#107c41"),
         line(9, 18, 14, 1), line(9, 22, 14, 1), line(13, 14, 1, 12),
         *bars(17, 30, 3, [7, 11, 15], 1)],
    24: [sheet(4.5, 1.5, 15, 21, 1.5, 5, 0.3), rect(7, 8, 10, 2, "#107c41"),
         line(7, 13, 10, 1), line(7, 17, 10, 1),
         *bars(12, 22, 2, [5, 8, 11], 1)],
    16: [sheet(3.5, 1.5, 9, 13, 1, 3, 0.35), rect(5, 5, 6, 2, "#107c41"), line(5, 9, 6, 1),
         *bars(8, 15, 2, [3, 5, 7], 1)],
}

for size, parts in ICONS.items():
    body = "\n".join(parts)
    with open(os.path.join(OUT, f"{size}.svg"), "w") as f:
        f.write(f'<?xml version="1.0" encoding="UTF-8"?>\n<svg xmlns="http://www.w3.org/2000/svg" '
                f'width="{size}" height="{size}" viewBox="0 0 {size} {size}">\n{body}\n</svg>\n')
    print("wrote", size)
