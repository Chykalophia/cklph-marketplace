#!/usr/bin/env python3
"""Bake a line style into a diagram: plain SVG out, no script left behind.

    python3 scripts/bake.py <slug>.html --line sketch            # writes <slug>.sketch.html
    python3 scripts/bake.py <slug>.html --line crayon --fills styled
    python3 scripts/bake.py <slug>.html -o out.html               # style from the root <svg data-line="...">

Line styles are listed in references/components/line-styles.md. Fills are
"flat" (default) or "styled" (box backgrounds drawn in the line style).

How it works: headless Chrome loads the diagram with ?motion=static, runs
bake_engine.js once, and reports what to draw as JSON. The patches are then
applied to the source text, not to Chrome's DOM, so nothing the page's own
scripts did at load time leaks into the file. Text is never touched.

The same seed gives the same bytes, so a re-export does not churn a diff.
Needs Chrome (set $CHROME). Everything else is stdlib.
"""

from __future__ import annotations

import html as htmllib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import browser_check  # noqa: E402
import self_check  # noqa: E402

STYLES = ("clean", "wobbly", "sketch", "crayon", "calligraphy", "double", "gradient", "glow", "hairline",
          "extrude", "clay", "tilt", "heirloom", "schematic", "glass", "boardroom", "ledger", "enterprise",
          "editorial", "swiss", "mission", "botanical")
FILLS = ("flat", "styled")
TIMEOUT_S = 60
SHAPE_RE = re.compile(r"<(rect|polygon|polyline|circle|ellipse|line|path)(?=[\s/>])", re.I)
MASK_RE = re.compile(r"<!--.*?-->|<(script|style|template|textarea)\b.*?</\1\s*>", re.I | re.S)


def masked(text: str) -> str:
    """Blank out comments and raw-text elements, keeping every offset."""
    return MASK_RE.sub(lambda m: " " * len(m.group(0)), text)


def tag_end(text: str, start: int) -> int:
    """Index of the '>' that closes the start tag at `start`, quote-aware."""
    q = None
    for i in range(start, len(text)):
        c = text[i]
        if q:
            if c == q:
                q = None
        elif c in "\"'":
            q = c
        elif c == ">":
            return i
    raise ValueError(f"unclosed tag at offset {start}")


def root_svgs(mtext: str) -> list[tuple[int, int]]:
    """(start, end-of-start-tag) for each <svg> not nested in another."""
    out, depth = [], 0
    for m in re.finditer(r"<(/?)svg(?=[\s/>])", mtext, re.I):
        if m.group(1):
            depth = max(0, depth - 1)
            continue
        end = tag_end(mtext, m.start())
        if depth == 0:
            out.append((m.start(), end))
        if mtext[end - 1] != "/":
            depth += 1
    return out


def declared_line(text: str) -> str | None:
    m = re.search(r"""<svg\b[^>]*\bdata-line\s*=\s*(["'])([a-z-]+)\1""", text, re.I)
    return m.group(2) if m else None


def run_engine(src: Path, text: str, line: str, fills: str, seed: int) -> dict:
    chrome = browser_check.find_chrome()
    if not chrome:
        raise SystemExit("bake needs Chrome (set $CHROME)")
    # The page is about to run in Chrome, so nothing in it may execute.
    errors = self_check.safety_errors(text)
    if errors:
        raise SystemExit(f"{src.name} fails the safety check: {'; '.join(errors[:3])}")
    cfg = json.dumps({"line": line, "fills": fills, "seed": seed})
    engine = (HERE / "bake_engine.js").read_text(encoding="utf-8")
    probe = f"<script>window.__CKLPH_BAKE__={cfg};</script><script>{engine}</script>"
    i = text.lower().rfind("</body>")
    page = text[:i] + probe + text[i:] if i >= 0 else text + probe
    tmp = src.resolve().with_name(f".cklph-bake-{os.getpid()}.html")
    tmp.write_text(page, encoding="utf-8")
    try:
        run = subprocess.run([chrome, "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
                              "--hide-scrollbars", "--window-size=1440,1000", "--virtual-time-budget=5000",
                              "--dump-dom", tmp.as_uri() + "?motion=static"],
                             capture_output=True, text=True, timeout=TIMEOUT_S)
    finally:
        tmp.unlink(missing_ok=True)
    found = re.findall(r'<pre id="cklph-bake-out">(.*?)</pre>', run.stdout, re.S)
    if not found:
        raise SystemExit("the bake engine did not report; Chrome said:\n" + run.stderr[-800:])
    report = json.loads(htmllib.unescape(found[-1]))
    if report.get("error"):
        raise SystemExit(report["error"])
    return report


def svg_head(i: int, info: dict, line: str) -> str:
    ink = info.get("ink") or "currentColor"
    acc = info.get("accent") or ink
    muted = info.get("muted") or ink
    acc2 = info.get("link") or muted
    paper = info.get("paper") or "transparent"
    s = f"cklph-{i}"
    sc = f'svg[data-line-scope="{i}"]'
    rules = [
        f"{sc} [data-line-hidden]{{stroke:transparent!important;marker-start:none!important;marker-mid:none!important;marker-end:none!important}}",
        f"{sc} [data-line-unfilled]{{fill:transparent!important}}",
        f"{sc} [data-line-soft]{{opacity:.5}}",
        f"{sc} [data-line-hair]{{stroke-width:.75px!important}}",
        f"{sc} [data-line-one]{{stroke-width:1px!important}}",
        f"{sc} [data-line-soft-shadow]{{filter:url(#{s}-soft)}}",
        f"{sc} [data-line-glow]{{filter:url(#{s}-glow)}}",
        f"{sc} [data-line-glow-strong]{{filter:url(#{s}-glow2)}}",
        f"{sc} [data-line-gradient]{{stroke:url(#{s}-grad)!important}}",
        f"{sc} [data-line-clay]{{stroke:transparent!important;filter:url(#{s}-clay)}}",
        f"{sc} [data-line-diamond]{{marker-end:url(#{s}-dia)!important}}",
        f"{sc} [data-line-diamond-accent]{{marker-end:url(#{s}-dia-acc)!important}}",
        f"{sc} [data-line-dim]{{stroke-opacity:.55}}",
        f"{sc} [data-line-dots]{{stroke-dasharray:.1 3.5!important;stroke-linecap:round!important}}",
        f"{sc} [data-line-nostroke]{{stroke:transparent!important}}",
        f"{sc} [data-line-glass]{{fill-opacity:.6;stroke:url(#{s}-glass)!important}}",
        f"{sc} [data-line-faint]{{opacity:.6}}",
        f"{sc}[data-line-tilt]{{transform:perspective(1100px) rotateX(30deg) rotateZ(-4deg);transform-origin:50% 55%}}",
        "@keyframes cklph-packet{from{stroke-dashoffset:126}to{stroke-dashoffset:0}}",
        f'{sc}:not([data-motion-mode="loop"]) [data-line-overlay][data-motion-decorative]{{display:none}}',
        f"@media (prefers-reduced-motion:reduce){{{sc} [data-line-overlay][data-motion-decorative]{{display:none;animation:none!important}}}}",
    ]

    def shadow(fid: str, parts: list[tuple[float, float, float, str, float]]) -> str:
        # Colours are the diagram's own tokens; strength is flood-opacity, so no
        # colour literal is added (lint-a11y A2).
        body, merge = "", ""
        for k, (dx, dy, blur, color, op) in enumerate(parts):
            body += (f'<feGaussianBlur in="SourceAlpha" stdDeviation="{blur}"/><feOffset dx="{dx}" dy="{dy}" result="o{k}"/>'
                     f'<feFlood flood-color="{color}" flood-opacity="{op}"/><feComposite in2="o{k}" operator="in" result="s{k}"/>')
            merge += f'<feMergeNode in="s{k}"/>'
        return (f'<filter id="{fid}" x="-40%" y="-50%" width="180%" height="220%">{body}'
                f'<feMerge>{merge}<feMergeNode in="SourceGraphic"/></feMerge></filter>')

    defs = "".join([
        shadow(f"{s}-soft", [(0, 1, .6, ink, .06), (0, 10, 9, ink, .10)]),
        shadow(f"{s}-glow", [(0, 0, 3, acc, .5)]),
        shadow(f"{s}-glow2", [(0, 0, 6, acc, .5), (0, 0, 2, acc, .5)]),
        shadow(f"{s}-clay", [(3, 5, 4, ink, .2), (-2, -3, 3, paper, .9)]),
        f'<linearGradient id="{s}-grad" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="280" y2="90" spreadMethod="reflect">'
        f'<stop offset="0" stop-color="{acc}"/><stop offset="1" stop-color="{acc2}"/></linearGradient>',
        f'<linearGradient id="{s}-glass" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{paper}"/>'
        f'<stop offset="1" stop-color="{muted}" stop-opacity=".3"/></linearGradient>',
        f'<marker id="{s}-dia" viewBox="0 0 10 10" refX="5" refY="5" markerWidth="7" markerHeight="7" markerUnits="userSpaceOnUse" orient="auto">'
        f'<path d="M5 0 L10 5 L5 10 L0 5 Z" fill="{muted}"/></marker>',
        f'<marker id="{s}-dia-acc" viewBox="0 0 10 10" refX="5" refY="5" markerWidth="8" markerHeight="8" markerUnits="userSpaceOnUse" orient="auto">'
        f'<path d="M5 0 L10 5 L5 10 L0 5 Z" fill="{acc}"/></marker>',
    ])
    return f'<style data-cklph-line="{line}">{"".join(rules)}</style><defs data-cklph-line="{line}">{defs}</defs>'


def bake_text(src: Path, text: str, line: str, fills: str = "flat", seed: int = 1) -> tuple[str, dict]:
    if line not in STYLES:
        raise SystemExit(f"unknown line style {line!r}; one of: {', '.join(STYLES)}")
    if fills not in FILLS:
        raise SystemExit(f"--fills is one of: {', '.join(FILLS)}")
    if re.search(r"<svg\b[^>]*\bdata-line-baked=", text, re.I):
        raise SystemExit(f"{src.name} is already baked; bake the source, not the output")
    if line == "clean":
        return text, {"line": "clean", "patches": [], "svgs": []}
    report = run_engine(src, text, line, fills, seed)

    mtext = masked(text)
    tags = list(SHAPE_RE.finditer(mtext))
    if len(tags) != report.get("total", len(tags)):
        raise SystemExit(f"shape count mismatch: source has {len(tags)}, browser saw {report['total']}; not baking")
    edits: list[tuple[int, str]] = []
    for p in report["patches"]:
        m = tags[p["i"]]
        start, name = m.start(), m.group(1)
        end = tag_end(mtext, start)
        close = end
        if mtext[end - 1] != "/":
            c = re.compile(rf"</{name}\s*>", re.I).search(mtext, end)
            if not c:
                raise SystemExit(f"no closing </{name}> for the shape at offset {start}")
            close = c.end() - 1
        if p["attrs"]:
            edits.append((m.end(), "".join(f' {a}=""' for a in p["attrs"])))
        if p["before"]:
            edits.append((start, p["before"]))
        if p["after"]:
            edits.append((close + 1, p["after"]))
    for i, (s, e) in enumerate(root_svgs(mtext)):
        if i >= len(report["svgs"]):
            break
        attrs = f' data-line-baked="{line}" data-line-scope="{i}"' + (' data-line-tilt=""' if report.get("tilt") else "")
        edits.append((s + 4, attrs))
        head = re.compile(r"\s*<title\b.*?</title>(\s*<desc\b.*?</desc>)?", re.I | re.S).match(mtext, e + 1)
        edits.append((head.end() if head else e + 1, svg_head(i, report["svgs"][i], line)))
    for sk in report.get("skipped", []):
        print(f"bake: kept shape #{sk['i']} as drawn ({sk['error']})", file=sys.stderr)
    out = text
    for pos, ins in sorted(edits, key=lambda x: x[0], reverse=True):
        out = out[:pos] + ins + out[pos:]
    return out, report


def bake_file(src: Path, line: str | None = None, fills: str = "flat", seed: int = 1) -> tuple[str, dict]:
    text = src.read_text(encoding="utf-8")
    line = line or declared_line(text) or "clean"
    return bake_text(src, text, line, fills, seed)


def main(argv: list[str]) -> int:
    def opt(name: str, default: str | None = None) -> str | None:
        return argv[argv.index(name) + 1] if name in argv and argv.index(name) + 1 < len(argv) else default

    values = {opt(n) for n in ("--line", "--fills", "--seed", "-o")} - {None}
    paths = [Path(a) for a in argv if not a.startswith("-") and a not in values]
    if len(paths) != 1:
        print(__doc__)
        return 2
    src = paths[0]
    out_text, report = bake_file(src, opt("--line"), opt("--fills", "flat"), int(opt("--seed", "1")))
    line = report["line"]
    dest = Path(opt("-o") or src.with_suffix(f".{line}.html"))
    dest.write_text(out_text, encoding="utf-8")
    overlays = out_text.count("data-line-overlay")
    print(f"wrote {dest.name}  line={line}  overlays={overlays}  patched={len(report['patches'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
