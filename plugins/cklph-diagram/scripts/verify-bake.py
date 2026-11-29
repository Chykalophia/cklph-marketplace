#!/usr/bin/env python3
"""Assert that baking a line style only adds, never edits.

For each rendered diagram and each line style, bake.py must produce a file that:

  * returns the source byte for byte once the baked additions are stripped
    (overlay paths, the style and defs block, data-line-* attributes), so no
    text, colour, shape or attribute of the source was changed;
  * passes lint-a11y with no finding the source did not already have;
  * actually draws something, for every style that has something to draw;
  * exports to a standalone SVG that parses as XML;
  * is the same bytes on a second bake with the same seed.

It also checks that a baked file cannot be baked again, that an unknown style
is refused, and a fixture of edge cases: inline style over attribute, relative
subpaths, an element's own transform, data-step and data-motion-item on overlays, zero-area marks,
an empty path, a subpath shorter than the sample step, dashed lines under calligraphy, single-quoted data-line, and
two root SVGs on one page.

    python3 scripts/verify-bake.py out/architecture-cklph-light.html out/timeline-cklph-light.html
    python3 scripts/verify-bake.py --no-browser ...   # report "skipped" when Chrome is missing

Without Chrome the result is a failure, unless --no-browser says so on purpose.
"""

from __future__ import annotations

import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKILL = ROOT / "skills/diagram/scripts"
sys.path.insert(0, str(SKILL))
import bake  # noqa: E402
import browser_check  # noqa: E402
import export_svg  # noqa: E402

ALL = [s for s in bake.STYLES if s != "clean"]
SAMPLE = ["sketch", "crayon", "calligraphy", "double", "extrude", "mission"]
# Styles that restyle through attributes alone; everything else must draw overlays.
ATTR_ONLY = {"gradient", "hairline", "clay", "ledger", "glass", "enterprise"}

STRIP = [
    re.compile(r'<path data-line-overlay=""[^>]*/>'),
    re.compile(r'<style data-cklph-line="[^"]*">.*?</style>', re.S),
    re.compile(r'<defs data-cklph-line="[^"]*">.*?</defs>', re.S),
    re.compile(r' data-line-[a-z-]+="[^"]*"'),
]


OVERLAY_RE = re.compile(r'<path data-line-overlay=""[^>]*/>')

FIXTURE = """<!DOCTYPE html><html><head><meta charset="utf-8"><title>fixture</title></head><body>
<svg viewBox="0 0 300 200" xmlns="http://www.w3.org/2000/svg" data-line='sketch'><title>one</title>
<defs><marker id="f-arrow" markerWidth="8" markerHeight="6" refX="7" refY="3" orient="auto"><polygon points="0 0, 8 3, 0 6" fill="#333"/></marker></defs>
<rect width="100%" height="100%" fill="#fafafa"/>
<path id="rel" d="M10 10 L90 10 m0 20 l-80 0" fill="none" stroke="#777" style="stroke:#369" stroke-width="2"/>
<rect id="moved" x="0" y="0" width="40" height="20" transform="translate(100 80)" fill="#eeeeee" stroke="#333"/>
<line id="stepped" x1="10" y1="150" x2="200" y2="150" stroke="#333" stroke-width="1.5" data-step="2" data-motion-item="" marker-end="url(#f-arrow)"/>
<rect x="250" y="20" width="0" height="30" fill="#cc0000"/><rect x="260" y="20" width="0" height="0" fill="#cc0000"/>
<path d="" fill="none" stroke="#333"/>
<path id="short" d="M150 40 L230 40 m0 20 l-0.5 0 m0 20 l-80 0" fill="none" stroke="#333" stroke-width="2"/>
<line id="dashed" x1="10" y1="180" x2="200" y2="180" stroke="#333" stroke-width="1.5" stroke-dasharray="5,4"/>
</svg>
<svg viewBox="0 0 120 60" xmlns="http://www.w3.org/2000/svg"><title>two</title>
<rect x="10" y="10" width="80" height="30" fill="#ffffff" stroke="#123456"/>
</svg></body></html>"""


def fixture_cases(case) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "fixture.html"
        src.write_text(FIXTURE, encoding="utf-8")
        case("single-quoted data-line is read", bake.declared_line(FIXTURE) == "sketch", bake.declared_line(FIXTURE))
        out, rep = bake.bake_text(src, FIXTURE, "sketch")
        case("edge cases bake without dropping a shape", not rep.get("skipped"), rep.get("skipped"))
        rel = [o for o in OVERLAY_RE.findall(out) if "#369" in o]
        case("inline style wins over the stroke attribute", rel and not any("#777" in o for o in OVERLAY_RE.findall(out)))
        ys = [float(y) for o in rel for y in re.findall(r"[ML]\s*[-\d.]+ ([-\d.]+)", o)]
        case("a relative subpath is redrawn", any(abs(y - 30) < 3 for y in ys), sorted(set(round(y) for y in ys))[:8])
        short = [o for o in OVERLAY_RE.findall(out) if re.search(r"M\s*2(2[89]|3[01])[.\d]* (5[89]|6[01])", o)]
        case("a subpath shorter than the sample step is redrawn", bool(short), "no overlay near 229.5 60")
        ovs = OVERLAY_RE.findall(out)
        case("an overlay keeps its shape's transform", any('transform="translate(100 80)"' in o for o in ovs))
        stepped = [o for o in ovs if 'data-step="2"' in o]
        case("an overlay keeps its shape's data-step", bool(stepped))
        case("an overlay keeps its shape's data-motion-item", bool(stepped) and all("data-motion-item" in o for o in stepped))
        heads = re.findall(r'<style data-cklph-line="[^"]*">(.*?)</style>', out, re.S)
        scoped = len(heads) == 2 and all(f'data-line-scope="{k}"' in h and f"cklph-{1 - k}-" not in h for k, h in enumerate(heads))
        case("each root SVG gets rules scoped to itself", scoped)
        out, rep = bake.bake_text(src, FIXTURE, "extrude")
        case("extrude survives an empty path and zero-area marks", not rep.get("skipped"), rep.get("skipped"))
        out, _ = bake.bake_text(src, FIXTURE, "calligraphy")
        tag = re.search(r'<line id="dashed"[^>]*>', out).group(0)
        case("calligraphy keeps a dashed line dashed", "data-line-hidden" not in tag, tag)


def unbake(text: str) -> str:
    for rx in STRIP:
        text = rx.sub("", text)
    return text


def lint(path: Path, brand: str, mode: str) -> set[str]:
    r = subprocess.run([sys.executable, str(SKILL / "lint-a11y.py"), str(path), "--brand", brand, "--mode", mode],
                       capture_output=True, text=True)
    return {ln.strip() for ln in r.stdout.splitlines() if re.match(r"\s*(FAIL|warn)\b", ln)}


def brand_mode(path: Path) -> tuple[str, str]:
    m = re.search(r"-([a-z0-9_]+)-(light|dark)\.html$", path.name)
    return (m.group(1), m.group(2)) if m else ("_default", "light")


def main(argv: list[str]) -> int:
    files = [Path(a) for a in argv if not a.startswith("--")]
    if not files:
        print(__doc__)
        return 2
    if not browser_check.find_chrome():
        if "--no-browser" in argv:
            print("skipped: no Chrome (--no-browser); nothing was verified")
            return 0
        print("FAIL no Chrome; set $CHROME, or pass --no-browser to skip on purpose")
        return 1

    fails = 0

    def case(name: str, ok: bool, detail: object = "") -> None:
        nonlocal fails
        if not ok:
            fails += 1
            print(f"FAIL {name}" + (f": {detail}" if detail != "" else ""))

    for i, src in enumerate(files):
        text = src.read_text(encoding="utf-8")
        brand, mode = brand_mode(src)
        base = lint(src, brand, mode)
        tmp = src.with_name(f".verify-bake-{src.stem}.html")
        for style in ALL if i == 0 else SAMPLE:
            out, report = bake.bake_text(src, text, style)
            where = f"{src.name} [{style}]"
            case(f"{where} only adds", unbake(out) == text)
            drawn = len(OVERLAY_RE.findall(out))
            marked = len(re.findall(r' data-line-(?!baked|overlay)[a-z-]+=""', out))
            if style in ATTR_ONLY:
                case(f"{where} restyles something", marked > 0, "no data-line attributes")
            elif i == 0:
                case(f"{where} draws something", drawn > 0, "no overlays")
            tmp.write_text(out, encoding="utf-8")
            new = lint(tmp, brand, mode) - base
            case(f"{where} adds no lint finding", not new, sorted(new))
            try:
                svg = export_svg.export_svg_document(out, src)
                ET.fromstring(svg.split("?>", 1)[-1])
            except ET.ParseError as e:
                case(f"{where} exports a well-formed SVG", False, e)
        tmp.unlink(missing_ok=True)

    src = files[0]
    text = src.read_text(encoding="utf-8")
    a, _ = bake.bake_text(src, text, "sketch", seed=1)
    b, _ = bake.bake_text(src, text, "sketch", seed=1)
    c, _ = bake.bake_text(src, text, "sketch", seed=2)
    case("the same seed bakes the same bytes", a == b)
    case("another seed bakes different strokes", a != c)
    for name, args in (("a baked file is refused", (src, a, "sketch")), ("an unknown style is refused", (src, text, "plaid"))):
        try:
            bake.bake_text(*args)
            case(name, False, "it baked")
        except SystemExit:
            pass

    fixture_cases(case)

    total = len(ALL) + len(SAMPLE) * (len(files) - 1)
    print(f"{total} bake(s) across {len(files)} file(s), {fails} failing")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
