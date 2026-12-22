#!/usr/bin/env python3
"""Generate the halftone Syncter mark SVGs used by the landing page.

Mirrors tone.halftone_logo() from design/figcraft: a dot screen masked by the
Syncter mark. Output: site/public/art/mark-<variant>-<dark|light>.svg.

    python3 site/scripts/generate_marks.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

SITE = Path(__file__).resolve().parent.parent
ROOT = SITE.parent
FIG = ROOT / "design" / "figcraft"
sys.path.insert(0, str(FIG))

from revamp_art import dots_d  # noqa: E402
from revamp_quiet import DARK, LIGHT, acc  # noqa: E402
from revamp_sys import screen  # noqa: E402

OUT = SITE / "public" / "art"
LOGO = FIG / "assets" / "logos" / "syncter-logo-white.svg"

# name -> (size, step, c1 role, c2 role)
VARIANTS = {
    "mark-hero": (640, 7.5, "device", "violet"),
    "mark-hinge": (104, 3.2, "device", "teal"),
    "mark-lane": (56, 2.6, "device", "violet"),
    "mark-lane-phone": (40, 2.4, "device", "violet"),
    "mark-cta": (560, 8.0, "device", "violet"),
    "mark-phone": (330, 4.6, "device", "violet"),
}


def logo_paths() -> str:
    raw = LOGO.read_text()
    paths = re.findall(r"<path\b[^>]*/>", raw)
    return "".join(re.sub(r'fill="#[0-9A-Fa-f]{3,6}"', 'fill="#FFFFFF"', p) for p in paths)


def mark_svg(size: float, step: float, c1: str, c2: str) -> str:
    rad = lambda u, v: step * 0.46 * (0.45 + 0.55 * v)  # noqa: E731
    dots = screen(0, 0, size, size, 0, step, rad, 45)
    scale = size / 936.0
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{size:g}" height="{size:g}" viewBox="0 0 {size:g} {size:g}">'
        f'<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">'
        f'<stop offset="0" stop-color="{c1}"/><stop offset="1" stop-color="{c2}"/>'
        f'</linearGradient>'
        f'<mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="{size:g}" height="{size:g}">'
        f'<g transform="scale({scale:.6f})">{logo_paths()}</g></mask></defs>'
        f'<g mask="url(#m)"><path d="{dots}" fill="url(#g)"/></g></svg>'
    )


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (size, step, r1, r2) in VARIANTS.items():
        for theme, T in (("dark", DARK), ("light", LIGHT)):
            svg = mark_svg(size, step, acc(T, r1), acc(T, r2))
            (OUT / f"{name}-{theme}.svg").write_text(svg)
    print(f"wrote {len(VARIANTS) * 2} marks to {OUT}")


if __name__ == "__main__":
    main()
