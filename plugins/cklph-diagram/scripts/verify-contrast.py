#!/usr/bin/env python3
"""Text contrast of every page this plugin ships, measured in headless Chrome.

  python3 scripts/verify-contrast.py            every shipped page
  python3 scripts/verify-contrast.py FILE...    only these pages

Each page is drawn at 1440px and at 375px, because text in a drawing that shrinks to
fit a phone can drop below the large-text size. Every visible text node, in HTML and in SVG, is
compared with the colours painted behind it: 4.5:1, or 3:1 for large text. The
measurement is the one check.py uses, so its limits apply here too: it does not
follow filters (so blurred text is measured as if it were sharp), masks or blend
modes, and it skips aria-hidden text inside an SVG. An animated page is measured
with its controller running, at step 0 and at every step after it; a step that is
still at opacity 0 is skipped until it shows. The style lab is measured in its light and dark themes.

Exits 1 on any failing node, and on any page that could not be measured.
"""
from __future__ import annotations

import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "skills/diagram/scripts"))

import browser_check  # noqa: E402

ASSETS = ROOT / "skills/diagram/assets"
GALLERY = ROOT / "gallery"
LAB = GALLERY / "lab/diagram-lab.html"
# Each worker is a whole browser. More than this starves a small CI runner.
WORKERS = 2
# Pages with a script of their own. Any other page may run only the motion controller.
SCRIPTED = {LAB, ASSETS / "index.html"}


def shipped() -> list[Path]:
    return [*sorted(ASSETS.glob("example-*.html")), *sorted(ASSETS.glob("template*.html")),
            ASSETS / "index.html", ASSETS / "icons.html", *sorted(GALLERY.glob("*/*.html"))]


def variants(path: Path) -> list[tuple[str, str]]:
    html = path.read_text(encoding="utf-8")
    if path != LAB:
        return [(path.name, html)]
    root = '<html lang="en">'
    if root not in html:
        raise RuntimeError(f"no {root} to set the theme on")
    return [(f"{path.name} ({theme})", html.replace(root, f'{root[:-1]} data-theme="{theme}">', 1))
            for theme in ("light", "dark")]


def findings(chrome: str, path: Path) -> list[str]:
    out = []
    try:
        for name, html in variants(path):
            for width in browser_check.WIDTHS:
                where = f"{name} @{width}px"
                result = browser_check.measure(chrome, html, width, page_scripts=path in SCRIPTED)
                if not result["read"]:
                    out.append(f"{where}: no visible text was found, so nothing was measured")
                for node in result["faint"]:
                    ratio = f"{node['ratio']:.2f}:1" if node["known"] else "unmeasurable"
                    out.append(f"{where}: \"{node['s']}\" {ratio}, needs {node['need']}:1")
    except (OSError, RuntimeError, ValueError) as exc:
        out.append(f"{path.name}: not measured: {exc}")
    return out


def main(argv: list[str]) -> int:
    if any(a in ("-h", "--help") for a in argv):
        print(__doc__)
        return 0
    paths = [Path(a).resolve() for a in argv] or shipped()
    chrome = browser_check.find_chrome()
    if not chrome:
        print("verify-contrast: no Chrome found, nothing was measured", file=sys.stderr)
        return 1
    with ThreadPoolExecutor(WORKERS) as pool:
        results = list(pool.map(lambda p: findings(chrome, p), paths))
    bad = [line for lines in results for line in lines]
    for line in bad:
        print(f"FAIL {line}")
    print(f"{len(paths)} page(s) checked, {len(bad)} finding(s)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
