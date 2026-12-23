#!/usr/bin/env python3
"""Prove lint-a11y.py has teeth: one defect per case, planted in a clean page.

Each case starts from a rendered proof diagram that lints clean, plants one
defect, and asserts the rule that catches it. The last cases assert what must
still pass, so a linter that fails everything cannot look like a good one.

    python3 scripts/test-lint.py
"""

from __future__ import annotations

import importlib.util
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LINT = ROOT / "skills/diagram/scripts/lint-a11y.py"
ASSETS = ROOT / "skills/diagram/assets"
BRAND = "_default"

_spec = importlib.util.spec_from_file_location("build_examples", ROOT / "scripts/build-examples.py")
bx = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(bx)

PAGE = bx.render(bx.SOURCES["architecture"](BRAND, "light"), "light")
ALT = re.search(r'<details class="diagram-alt">.*?</details>', PAGE, re.S).group(0)
LABEL = re.search(r'<text [^>]*fill="var\(--muted\)"[^>]*>POST</text>', PAGE).group(0)


def swap(old: str, new: str) -> str:
    assert old in PAGE, f"the fixture has no {old!r}"
    return PAGE.replace(old, new, 1)


def text_fill(value: str) -> str:
    return swap(LABEL, LABEL.replace('fill="var(--muted)"', f'fill="{value}"'))


def css(rule: str) -> str:
    return swap("</style>", rule + "</style>")


def in_svg(markup: str) -> str:
    return swap("</svg>", markup + "</svg>")


def alt(inner: str) -> str:
    return swap(ALT, inner)


DEFECTS = [
    ("a named colour", "A2", text_fill("lightgray")),
    ("hsl()", "A2", text_fill("hsl(0 0% 85%)")),
    ("rgb() with spaces", "A2", text_fill("rgb(200 200 200)")),
    ("oklch()", "A2", text_fill("oklch(0.9 0 0)")),
    ("a hex outside the palette", "A2", text_fill("#cccccc")),
    ("white outside the high-contrast block", "A2", text_fill("#ffffff")),
    ("a hairline token as text", "A2", text_fill("var(--rule)")),
    ("text with no fill", "A2", text_fill("none")),
    ("a token that is not defined", "A2", text_fill("var(--mutted)")),
    ("a literal hidden in a var() fallback", "A2", text_fill("var(--muted, red)")),
    ("a named stroke", "A2", in_svg('<path d="M0 0H9" stroke="Silver"/>')),
    ("a named stop-color", "A2", in_svg('<linearGradient id="g"><stop stop-color="gold"/></linearGradient>')),
    ("a named flood-color", "A2", in_svg('<filter id="f"><feFlood flood-color="gray"/></filter>')),
    ("a colour in a style attribute", "A2", in_svg('<rect width="9" height="9" style="fill: hsl(1 1% 1%)"/>')),
    ("a colour animated in", "A2", in_svg('<rect width="9" height="9"><set attributeName="fill" to="white"/></rect>')),
    ("a named colour in a CSS rule", "A2", css("text { fill: silver }")),
    ("a named colour in a background shorthand", "A2", css("body { background: url('x') whitesmoke }")),
    ("a named colour in a border", "A2", css("h1 { border: 1px solid tan }")),
    ("a color-mix() with a literal", "A2", css("h1 { color: color-mix(in srgb, var(--ink), white) }")),
    ("black in a mix that the baker did not draw", "A2",
     in_svg('<path d="M0 0H9" style="fill: color-mix(in srgb, var(--ink) 72%, black)"/>')),
    ("a baked face that mixes in another colour", "A2",
     in_svg('<path data-line-overlay="" d="M0 0H9" style="fill: color-mix(in srgb, var(--ink) 72%, red)"/>')),
    ("no lang", "A9", swap('<html lang="en"', "<html")),
    ("an empty lang", "A9", swap('<html lang="en"', '<html lang=""')),
    ("no page title", "A9", re.sub(r"<title>[^<]*</title>", "", PAGE, count=1)),
    ("a placeholder page title", "A9", re.sub(r"<title>[^<]*</title>", "<title>[Diagram title]</title>", PAGE, count=1)),
    ("user-scalable=no", "A9", swap("initial-scale=1", "initial-scale=1, user-scalable=no")),
    ("maximum-scale=1", "A9", swap("initial-scale=1", "initial-scale=1, maximum-scale=1")),
    ("an image with no alt", "A9", swap("</h1>", '</h1><img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=">')),
    ("no prose alternative", "A4", alt("")),
    ("an empty prose alternative", "A4", alt('<div class="diagram-alt"></div>')),
    ("a summary and nothing else", "A4", alt('<details class="diagram-alt"><summary>Text description</summary></details>')),
    ("a commented-out prose alternative", "A4", alt(f"<!-- {ALT} -->")),
    ("a hidden prose alternative", "A4", alt(ALT.replace("<details", "<details hidden"))),
    ("a placeholder prose alternative", "A4",
     alt('<div class="diagram-alt"><p><strong>What it shows.</strong> [Same sentence as the desc.]</p></div>')),
    ("a CSS animation with no guard", "A6", css("@keyframes z { to { opacity: 1 } } h1 { animation: z 1s infinite }")),
    ("a guard inside a CSS comment", "A6",
     css("/* @media (prefers-reduced-motion: reduce) { h1 { animation: none } } */ h1 { animation: z 1s infinite }")),
    ("a guard that turns nothing off", "A6",
     css("@media (prefers-reduced-motion: reduce) { h1 { margin: 0 } } h1 { transition: opacity 1s }")),
    ("animateMotion", "A6", in_svg('<circle r="2"><animateMotion dur="1s" repeatCount="indefinite" path="M0 0H9"/></circle>')),
    ("set", "A6", in_svg('<circle r="2"><set attributeName="r" to="3" begin="1s"/></circle>')),
    ("a high-contrast block inside a comment", "A7",
     re.sub(r"(@media \(prefers-contrast: more\) \{.*?\n\s*\}\n\s*\})", r"/* \1 */", PAGE, count=1, flags=re.S)),
    ("a scroller the keyboard cannot reach", "A8", swap(' tabindex="0"', "")),
    ("a scroller with no name", "A8", re.sub(r'(<div class="diagram-container"[^>]*) aria-label="[^"]*"', r"\1", PAGE, count=1)),
]

CLEAN = [
    ("the fixture", PAGE),
    ("light text on a filled dark node", text_fill("var(--paper)")),
    ("a palette literal", text_fill("#4a4642")),
    ("currentColor, gradients and mixes of tokens",
     in_svg('<linearGradient id="g"><stop stop-color="var(--accent)"/></linearGradient><rect width="9" height="9" '
            'fill="url(#g)" stroke="currentColor" style="stroke: color-mix(in srgb, var(--ink) 40%, transparent)"/>')),
    ("a baked side face", in_svg('<path data-line-overlay="" d="M0 0H9" style="fill: color-mix(in srgb, var(--ink) 72%, black)"/>')),
    ("a colour word in a label", swap(">POST</text>", ">Gold tier</text>")),
    ("a hex value in a comment", swap("<h1", "<!-- was #cccccc --><h1")),
    ("an animation the guard turns off",
     css("h1 { animation: z 1s } @media (prefers-reduced-motion: reduce) { h1 { animation: none } }")),
    ("an animation only for readers who allow it",
     css("@media (prefers-reduced-motion: no-preference) { h1 { animation: z 1s } }")),
    ("brackets inside real prose", alt(ALT.replace("</ol>", "<li>Queue [durable] keeps 7 days.</li></ol>"))),
]

failures: list[str] = []


def case(name: str, ok: bool, detail: object = "") -> None:
    print(f"{'ok  ' if ok else 'FAIL'} {name}" + ("" if ok else f"  → {str(detail)[:400]}"))
    if not ok:
        failures.append(name)


def lint(*args: object) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, str(LINT), *map(str, args), "--brand", BRAND], capture_output=True, text=True)


def main() -> int:
    with tempfile.TemporaryDirectory() as tmp:
        page = Path(tmp) / "page.html"
        for name, rule, html in DEFECTS:
            page.write_text(html, encoding="utf-8")
            r = lint(page)
            rules = set(re.findall(r"FAIL \[(\w+)\]", r.stdout))
            case(f"{rule} catches {name}", html != PAGE and r.returncode == 1 and rule in rules, r.stdout + r.stderr)
        for name, html in CLEAN:
            page.write_text(html, encoding="utf-8")
            r = lint(page)
            case(f"passes {name}", r.returncode == 0, r.stdout + r.stderr)

        page.write_text(PAGE, encoding="utf-8")
        gone = Path(tmp) / "gone.html"
        for flags in ([], ["--warn-only"]):
            r = lint(page, gone, *flags)
            case(f"a missing file is an error {' '.join(flags)}".strip(),
                 r.returncode == 2 and str(gone) in r.stderr, r.stdout + r.stderr)

        template = ASSETS / "template.html"
        case("an unfilled template fails", lint(template).returncode == 1)
        r = lint(template, "--template")
        case("--template accepts its placeholders", r.returncode == 0, r.stdout + r.stderr)

    print(f"\n{'all cases pass' if not failures else f'{len(failures)} case(s) failed'}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
