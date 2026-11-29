"""Sources and drawings for the planning types: sitemap, wireframe, accountability,
scope tiers and scope boundary. Each module exports ``source(brand, mode)`` and
``draw(src)``; build-planning-examples.py renders them like build-examples.py.
"""

from __future__ import annotations

import html
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
_spec = importlib.util.spec_from_file_location("build_examples", ROOT / "scripts/build-examples.py")
build_examples = importlib.util.module_from_spec(_spec)
assert _spec.loader is not None
_spec.loader.exec_module(build_examples)

base = build_examples.base
route = build_examples.route
dash_attr = build_examples.dash_attr
draw_legend = build_examples.draw_legend
snap = build_examples.snap


def esc(s: object) -> str:
    return html.escape(str(s), quote=True)


def text(x: float, y: float, body: str, *, size: int = 12, face: str = "mono", fill: str = "muted",
         weight: int | None = None, anchor: str = "start", tracking: str | None = None,
         extra: str = "") -> str:
    """One <text>. Faces map to the brand's font tokens."""
    w = f' font-weight="{weight}"' if weight else ""
    t = f' letter-spacing="{tracking}"' if tracking else ""
    a = f' text-anchor="{anchor}"' if anchor != "start" else ""
    return (f'<text x="{x}" y="{y}" fill="var(--{fill})" font-size="{size}"{w}'
            f' font-family="var(--font-{face})"{a}{t}{extra}>{esc(body)}</text>')


def lines(*parts: str) -> str:
    return "\n" + "\n".join(p for p in parts if p) + "\n  "
