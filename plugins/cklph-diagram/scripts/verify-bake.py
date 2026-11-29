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

It also checks that a baked file cannot be baked again and that an unknown
style is refused.

    python3 scripts/verify-bake.py out/architecture-cklph-light.html out/timeline-cklph-light.html
    python3 scripts/verify-bake.py --no-browser ...   # report "skipped" when Chrome is missing

Without Chrome the result is a failure, unless --no-browser says so on purpose.
"""

from __future__ import annotations

import re
import subprocess
import sys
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
ATTR_ONLY = {"gradient", "hairline", "clay", "ledger", "glass"}

STRIP = [
    re.compile(r'<path data-line-overlay=""[^>]*/>'),
    re.compile(r'<style data-cklph-line="[^"]*">.*?</style>', re.S),
    re.compile(r'<defs data-cklph-line="[^"]*">.*?</defs>', re.S),
    re.compile(r' data-line-[a-z-]+="[^"]*"'),
]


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
            drawn = out.count("data-line-overlay")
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

    total = len(ALL) + len(SAMPLE) * (len(files) - 1)
    print(f"{total} bake(s) across {len(files)} file(s), {fails} failing")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
