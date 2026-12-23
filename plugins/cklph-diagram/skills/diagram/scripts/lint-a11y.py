#!/usr/bin/env python3
"""Fail the build on accessibility violations in generated diagrams.

Implements the mechanical part of ``skills/diagram/references/accessibility.md``:

    A1  no encoding by colour alone (mechanical half)
    A2  every colour comes from the brand's audited palette
    A3  SVG semantics (role, aria-labelledby, title-first, prefixed ids)
    A4  prose text alternative present and filled in
    A5  minimum *rendered* font size
    A6  prefers-reduced-motion guard on any animation
    A7  prefers-contrast: more variant present
    A8  a scrolling diagram is reachable by keyboard and named
    A9  page basics (lang, page title, zoom allowed, alt on images)

Plus the one cognitive-load rule that is countable:

    C3  hard node ceiling

A2 proves where a colour came from, not which text sits on which fill. The
browser gate (browser_check.py) measures that. HTML and CSS comments are never
read as evidence. A clean run is not a statement of WCAG conformance.

Usage:
    python scripts/lint-a11y.py out/*.html --brand cklph
    python scripts/lint-a11y.py out/foo.html --brand cklph --mode dark
    python scripts/lint-a11y.py out/*.html --brand cklph --warn-only
    python scripts/lint-a11y.py assets/template.html --brand _default --template

--template accepts unfilled [placeholders]. It is for the shipped templates only.
Exit 1 when a file fails, 2 when a file is missing.
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass, field
from html.parser import HTMLParser
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from colorlib import parse_color  # noqa: E402

# Brands are resolved by brand-tokens.py (load_brand below), never by a path
# of our own: it searches the local brands directory ($CKLPH_DIAGRAM_BRANDS or
# ~/.config/cklph-diagram/brands) before the bundled registry, and a second
# copy of that lookup here is how a client brand goes missing in one tool only.

NODE_CEILING = 9
FONT_FLOOR_PX = 12.0
DEFAULT_RENDER_WIDTH = 720.0

SVG_OPEN_RE = re.compile(r"<svg\b([^>]*)>", re.IGNORECASE | re.DOTALL)
ATTR_RE = re.compile(r"""([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')""")
COLOR_LITERAL_RE = re.compile(
    r"(?<![\w-])(#[0-9a-fA-F]{3,8}|rgba?\([^)]*\))(?![0-9a-fA-F])"
)
FONT_SIZE_ATTR_RE = re.compile(r"""font-size\s*[:=]\s*["']?\s*([\d.]+)(px|rem|em)?""", re.I)
WRITING_MODE_RE = re.compile(r"writing-mode\s*[:=]\s*[\"']?\s*(vertical|tb)", re.I)
CONTRAST_MORE_RE = re.compile(r"@media[^{]*prefers-contrast\s*:\s*more[^{]*\{[^{}]*\{[^{}]*:", re.I)
NODE_RE = re.compile(r"""data-node\s*=\s*["']""", re.I)
CAT_VAR_RE = re.compile(r"var\(\s*--(cat-[1-5])\s*\)", re.I)
SHAPE_CUE_RE = re.compile(r"""\b(rx|stroke-width|stroke-dasharray)\s*=\s*["']([^"']+)""", re.I)

COLOR_PROPS = {
    "fill", "stroke", "color", "stop-color", "flood-color", "lighting-color", "bgcolor",
}
# Shorthands mix colours with lengths and keywords, so only their colour-like words are judged.
SHORTHAND_RE = re.compile(r"^(--.*|background.*|border.*|outline.*|column-rule.*|text-decoration.*|.*shadow|.*-color|filter)$")
KEYWORD_COLORS = {"none", "transparent", "currentcolor", "inherit"}
COLOR_FUNCTIONS = ("rgb", "rgba", "hsl", "hsla", "hwb", "lab", "lch", "oklab", "oklch", "color",
                   "color-mix", "light-dark", "device-cmyk", "contrast-color")
FUNCTION_RE = re.compile(r"(?<![\w-])([a-z][\w-]*)\(", re.I)
NAMED_COLORS = frozenset("""
aliceblue antiquewhite aqua aquamarine azure beige bisque black blanchedalmond blue blueviolet brown
burlywood cadetblue chartreuse chocolate coral cornflowerblue cornsilk crimson cyan darkblue darkcyan
darkgoldenrod darkgray darkgreen darkgrey darkkhaki darkmagenta darkolivegreen darkorange darkorchid
darkred darksalmon darkseagreen darkslateblue darkslategray darkslategrey darkturquoise darkviolet
deeppink deepskyblue dimgray dimgrey dodgerblue firebrick floralwhite forestgreen fuchsia gainsboro
ghostwhite gold goldenrod gray green greenyellow grey honeydew hotpink indianred indigo ivory khaki
lavender lavenderblush lawngreen lemonchiffon lightblue lightcoral lightcyan lightgoldenrodyellow
lightgray lightgreen lightgrey lightpink lightsalmon lightseagreen lightskyblue lightslategray
lightslategrey lightsteelblue lightyellow lime limegreen linen magenta maroon mediumaquamarine
mediumblue mediumorchid mediumpurple mediumseagreen mediumslateblue mediumspringgreen mediumturquoise
mediumvioletred midnightblue mintcream mistyrose moccasin navajowhite navy oldlace olive olivedrab
orange orangered orchid palegoldenrod palegreen paleturquoise palevioletred papayawhip peachpuff peru
pink plum powderblue purple rebeccapurple red rosybrown royalblue saddlebrown salmon sandybrown
seagreen seashell sienna silver skyblue slateblue slategray slategrey snow springgreen steelblue tan
teal thistle tomato turquoise violet wheat white whitesmoke yellow yellowgreen accentcolor
accentcolortext activetext buttonborder buttonface buttontext canvas canvastext field fieldtext
graytext highlight highlighttext linktext mark marktext selecteditem selecteditemtext visitedtext
""".split())
# A prefers-contrast or forced-colors block replaces the palette on purpose.
OVERRIDE_LITERALS = ("#ffffff", "#000000", "rgba(0,0,0,0.55)", "rgba(255,255,255,0.55)")
# Translucent by definition, so text painted with them cannot reach AA on any fill.
NEVER_TEXT = {"rule", "accent-tint"}

CSS_COMMENT_RE = re.compile(r"/\*.*?(?:\*/|\Z)", re.S)
HTML_COMMENT_RE = re.compile(r"<!--.*?(?:-->|\Z)", re.S)
CSS_URL_RE = re.compile(r"""url\(\s*(?:"[^"]*"|'[^']*'|[^)]*)\s*\)""", re.I)
DECLARATION_RE = re.compile(r"(?<![\w-])(-{0,2}[a-z][\w-]*)\s*:\s*([^;{}]*)(?=[;}]|\Z)", re.I)
MOTION_RE = re.compile(r"(?<![\w-])(animation|transition)(?:-name|-property)?\s*:\s*(?!\s*(?:none|unset|initial)\b)[^;}]+", re.I)
SMIL_TAGS = {"animate", "animatetransform", "animatemotion", "animatecolor", "set"}
VOID_TAGS = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}
BLOCK_TAGS = {"p", "li", "td", "th", "dd", "dt", "div", "details", "section"}


class Page(HTMLParser):
    """The facts of one page that the rules below read. Comments never reach it."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.lang: str | None = None
        self.title: str | None = None
        self.viewport = ""
        self.unnamed_images = 0
        self.scrollers: list[dict[str, str]] = []
        self.css: list[str] = []
        self.inline_css: list[str] = []
        self.scripts: list[str] = []
        self.colors: list[tuple[str, str]] = []
        self.text_fills: list[str] = []
        self.smil: list[str] = []
        self.alt_blocks: list[str] = []
        self.alt_found = False
        self._stack: list[str] = []
        self._alt_depth = 0

    def handle_starttag(self, tag, attrs):
        a = {k: (v or "") for k, v in reversed(attrs)}
        if tag == "html" and self.lang is None:
            self.lang = a.get("lang", "").strip()
        elif tag == "meta" and a.get("name", "").lower() == "viewport":
            self.viewport += "," + a.get("content", "")
        elif tag == "img" and "alt" not in a:
            self.unnamed_images += 1
        elif tag in SMIL_TAGS:
            self.smil.append(tag)
            if a.get("attributename", "").lower() in COLOR_PROPS:
                values = [a.get("from", ""), a.get("to", ""), a.get("by", ""), *a.get("values", "").split(";")]
                self.colors += [("fill", v) for v in values if v.strip()]
        self.colors += [(k, v) for k, v in a.items() if k in COLOR_PROPS]
        if a.get("style"):
            style = a["style"]
            if tag == "path" and "data-line-overlay" in a:
                # bake.py draws a side face as a brand token darkened with black.
                style = re.sub(r"(color-mix\(in srgb, (?:var\(--[\w-]+\)|#[0-9a-fA-F]{3,8}) \d+%), black\)", r"\1, transparent)", style)
            self.inline_css.append(style)
        if "diagram-container" in a.get("class", "").split():
            self.scrollers.append(a)
        if tag in ("text", "tspan", "textpath") and a.get("aria-hidden") != "true":
            own = [v for k, v in declarations(a.get("style", "")) if k == "fill"]
            if own or "fill" in a:
                self.text_fills.append((own or [a["fill"]])[-1])
        hidden = "hidden" in a or a.get("aria-hidden") == "true" or re.search(r"display\s*:\s*none", a.get("style", ""))
        if not self._alt_depth and "diagram-alt" in a.get("class", "").split() and not hidden:
            self.alt_found = True
            self._alt_depth = len(self._stack) + 1
        if self._alt_depth and tag in BLOCK_TAGS:
            self.alt_blocks.append("")
        if tag == "title" and "svg" not in self._stack and self.title is None:
            self.title = ""
        if tag not in VOID_TAGS:
            self._stack.append(tag)

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        if tag not in VOID_TAGS:
            self.handle_endtag(tag)

    def handle_endtag(self, tag):
        if tag in self._stack:
            while self._stack.pop() != tag:
                pass
        if len(self._stack) < self._alt_depth:
            self._alt_depth = 0

    def handle_data(self, data):
        where = self._stack[-1] if self._stack else ""
        if where == "style":
            self.css.append(data)
        elif where == "script":
            self.scripts.append(data)
        elif where == "title" and "svg" not in self._stack:
            self.title = (self.title or "") + data
        elif self._alt_depth and self.alt_blocks and "summary" not in self._stack:
            self.alt_blocks[-1] += data


def declarations(css: str) -> list[tuple[str, str]]:
    return [(k.lower(), v.strip()) for k, v in DECLARATION_RE.findall(css)]


def split_media(css: str, feature: str) -> tuple[str, dict[str, str]]:
    """``css`` without its @media blocks on ``feature``, and those blocks by query."""
    inside: dict[str, str] = {}
    pattern = re.compile(rf"@media([^{{}}]*{feature}[^{{}}]*)\{{", re.I)
    while m := pattern.search(css):
        depth, i = 1, m.end()
        while i < len(css) and depth:
            depth += {"{": 1, "}": -1}.get(css[i], 0)
            i += 1
        query = re.sub(r"\s+", " ", m.group(1)).strip().lower()
        inside[query] = inside.get(query, "") + css[m.end() : i - 1]
        css = css[: m.start()] + css[i:]
    return css, inside


def is_placeholder(text: str) -> bool:
    """True when nothing is written beyond a label and [bracketed] prompts."""
    if not re.search(r"\[[^\]]+\]", text):
        return False
    left = re.sub(r"\[[^\]]*\]", "", re.sub(r"^\s*[\w ]+\.\s", "", text))
    return not re.search(r"\w", left)


@dataclass
class Report:
    path: Path
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)

    def error(self, rule: str, msg: str) -> None:
        self.errors.append(f"[{rule}] {msg}")

    def warn(self, rule: str, msg: str) -> None:
        self.warnings.append(f"[{rule}] {msg}")


def load_brand(slug: str, mode: str) -> dict[str, str]:
    """Import the brand loader without fighting its hyphenated filename."""
    import importlib.util

    spec = importlib.util.spec_from_file_location(
        "brand_tokens", Path(__file__).resolve().parent / "brand-tokens.py"
    )
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    try:
        brand = module.load(module.resolve_slug(slug))
    except module.BrandError as exc:
        raise SystemExit(f"error: {exc}") from None
    problems = module.validate(brand, mode)
    if problems:
        raise SystemExit(
            f"error: brand '{slug}' is not renderable, so nothing linted against it "
            f"can be trusted:\n  - " + "\n  - ".join(problems)
        )
    return brand[mode]


def svg_blocks(text: str) -> list[tuple[dict[str, str], str, int]]:
    """Return ``(attrs, body, start_offset)`` for each top-level <svg>."""
    blocks = []
    for m in SVG_OPEN_RE.finditer(text):
        attrs = {
            a.group(1).lower(): (a.group(2) if a.group(2) is not None else a.group(3))
            for a in ATTR_RE.finditer(m.group(1))
        }
        end = text.lower().find("</svg>", m.end())
        body = text[m.end() : end if end != -1 else len(text)]
        blocks.append((attrs, body, m.start()))
    return blocks


def check_semantics(rep: Report, attrs: dict[str, str], body: str, index: int, template: bool) -> None:
    """A3 — the accessible SVG contract."""
    if attrs.get("aria-hidden") == "true":
        return  # decorative; correctly opted out

    if attrs.get("role") != "img":
        rep.error("A3", f'svg #{index}: missing role="img"')

    labelledby = attrs.get("aria-labelledby", "").split()
    if not labelledby:
        rep.error("A3", f"svg #{index}: missing aria-labelledby")

    title_m = re.search(r"<title\b[^>]*>(.*?)</title>", body, re.S | re.I)
    desc_m = re.search(r"<desc\b[^>]*>(.*?)</desc>", body, re.S | re.I)

    if not title_m:
        rep.error("A3", f"svg #{index}: no <title>")
    if not desc_m:
        rep.error("A3", f"svg #{index}: no <desc>")

    if title_m:
        # <title> must be the first child, before <defs>.
        before = body[: title_m.start()]
        if re.search(r"<(?!!--)\w+", before):
            first = re.search(r"<(\w+)", before)
            rep.error(
                "A3",
                f"svg #{index}: <title> must be the first child; found "
                f"<{first.group(1) if first else '?'}> before it",
            )
        if len(title_m.group(1).strip()) > 60:
            rep.warn("A3", f"svg #{index}: <title> over 60 chars")
        if not title_m.group(1).strip():
            rep.error("A3", f"svg #{index}: <title> is empty")

    for tag, m in (("title", title_m), ("desc", desc_m)):
        if m and is_placeholder(m.group(1)) and not template:
            rep.error("A3", f"svg #{index}: <{tag}> is a placeholder: {m.group(1).strip()}")

    if desc_m and not desc_m.group(1).strip():
        rep.error("A3", f"svg #{index}: <desc> is empty")

    for tag, m in (("title", title_m), ("desc", desc_m)):
        if not m:
            continue
        id_m = re.search(rf"<{tag}\b[^>]*\bid\s*=\s*[\"']([^\"']+)", body, re.I)
        if not id_m:
            rep.error("A3", f"svg #{index}: <{tag}> has no id")
            continue
        value = id_m.group(1)
        if value in {"title", "desc"}:
            rep.error(
                "A3",
                f"svg #{index}: bare id=\"{value}\" — two inline diagrams would "
                f"collide and the second announces the first's name",
            )
        elif labelledby and value not in labelledby:
            rep.error(
                "A3", f'svg #{index}: id="{value}" not referenced by aria-labelledby'
            )


def check_font_sizes(rep: Report, attrs: dict[str, str], body: str, index: int) -> None:
    """A5 — 12px floor on *rendered* size, not viewBox size."""
    viewbox = attrs.get("viewbox", "")
    parts = viewbox.replace(",", " ").split()
    if len(parts) != 4:
        rep.error("A5", f"svg #{index}: no parsable viewBox, cannot verify font sizes")
        return
    vb_width = float(parts[2])
    render_width = float(attrs.get("data-render-width", DEFAULT_RENDER_WIDTH))
    scale = render_width / vb_width if vb_width else 1.0

    seen: set[float] = set()
    for m in FONT_SIZE_ATTR_RE.finditer(body):
        size = float(m.group(1))
        unit = (m.group(2) or "px").lower()
        if unit in {"rem", "em"}:
            size *= 16.0
        rendered = size * scale
        if rendered + 1e-6 < FONT_FLOOR_PX and size not in seen:
            seen.add(size)
            rep.error(
                "A5",
                f"svg #{index}: font-size {size:g} renders at "
                f"{rendered:.1f}px (viewBox {vb_width:g} shown at "
                f"{render_width:g}px); floor is {FONT_FLOOR_PX:g}px",
            )


def check_color_only(rep: Report, body: str, index: int) -> None:
    """A1 — categorical colour must be paired with a non-colour cue."""
    cats = set(CAT_VAR_RE.findall(body))
    if len(cats) < 2:
        return
    cues = {(m.group(1).lower(), m.group(2).strip()) for m in SHAPE_CUE_RE.finditer(body)}
    varied = {k for k, _ in cues if len({v for kk, v in cues if kk == k}) > 1}
    if not varied:
        rep.error(
            "A1",
            f"svg #{index}: {len(cats)} categorical colours "
            f"({', '.join(sorted(cats))}) with no varying shape cue — "
            f"vary rx, stroke-width, or stroke-dasharray so the categories "
            f"survive greyscale and colour-vision differences",
        )


def color_key(value: str) -> tuple:
    c = parse_color(value)
    return c[:3] + (round(c[3], 3),)


def bad_colors(prop: str, value: str, allowed: set, defined: set[str]) -> list[str]:
    """The parts of a declaration that are neither a brand token nor inert."""
    value = re.sub(r"!\s*important\s*$", "", value.strip(), flags=re.I).strip()
    bad = [f"var({name})" for name in re.findall(r"var\(\s*(--[\w-]+)", value) if name not in defined]
    text = CSS_URL_RE.sub(" ", value)
    text = re.sub(r"\"[^\"]*\"|'[^']*'", " ", text)

    def literal(m: re.Match) -> str:
        try:
            ok = color_key(m.group(0)) in allowed
        except ValueError:
            ok = False
        if not ok:
            bad.append(m.group(0))
        return " "

    text = re.sub(r"#[0-9a-z]+|(?<![\w-])rgba?\([^()]*\)", literal, text, flags=re.I)
    names = [f.lower() for f in FUNCTION_RE.findall(text)]
    bad += [f"{f}()" for f in names if f in COLOR_FUNCTIONS and f != "color-mix"]
    text = re.sub(r"var\(\s*--[\w-]+", "var(", text)
    if prop.startswith("--font"):
        return bad
    words = [w.lower() for w in re.findall(r"(?<![\w.%-])[a-z][\w-]*(?![\w(-])", text, re.I)]
    bad += [w for w in words if w in NAMED_COLORS]
    if prop in COLOR_PROPS and not bad:
        inert = KEYWORD_COLORS | {"var", "color-mix", "in", "srgb", "oklab", "oklch", "context-fill", "context-stroke"}
        bad += [w for w in words if w not in inert]
        if not value:
            bad.append("an empty value")
    return bad


def check_tokens(rep: Report, page: Page, css: str, tokens: dict[str, str], mode: str) -> None:
    """A2: every colour is a token of the brand, or paints nothing.

    Contrast is audited per brand (brand-tokens.py) and measured per page
    (browser_check.py). Here the page only has to prove that it did not bring a
    colour of its own. A colour this cannot read is an error, not a pass.
    """
    allowed = set()
    for value in tokens.values():
        try:
            allowed.add(color_key(value))
        except ValueError:
            continue
    override = allowed | {color_key(v) for v in OVERRIDE_LITERALS}

    plain, forced = split_media(css, "forced-colors")
    plain, contrast = split_media(plain, "prefers-contrast")
    defined = {k for k, _ in DECLARATION_RE.findall(css + ";".join(page.inline_css)) if k.startswith("--")}

    found = [(k, v, allowed) for k, v in page.colors]
    for sheet in (plain, *page.inline_css):
        found += [(k, v, allowed) for k, v in declarations(sheet)]
    for block in contrast.values():
        found += [(k, v, override) for k, v in declarations(block)]
    for block in forced.values():
        found += [(k, v, override) for k, v in declarations(block) if v.lower() not in NAMED_COLORS]

    offenders: dict[str, int] = {}
    for prop, value, ok in found:
        if prop in COLOR_PROPS or SHORTHAND_RE.match(prop):
            for part in bad_colors(prop, value, ok, defined):
                offenders[part] = offenders.get(part, 0) + 1
    for script in page.scripts:
        for m in COLOR_LITERAL_RE.finditer(script):
            offenders.update({x: offenders.get(x, 0) + 1 for x in bad_colors("fill", m.group(1), allowed, defined)})

    for part, count in sorted(offenders.items(), key=lambda kv: -kv[1]):
        rep.error(
            "A2",
            f"colour {part} (x{count}) is not a token in this brand's "
            f"{mode} palette — untokenised colour is unaudited contrast",
        )
    for value in sorted(set(page.text_fills)):
        name = re.fullmatch(r"var\(\s*--([\w-]+)\s*\)", value.strip())
        if value.strip().lower() in ("none", "transparent") or (name and name.group(1) in NEVER_TEXT):
            rep.error("A2", f"text filled with {value.strip()} cannot be read on any background")


def check_motion(rep: Report, page: Page, css: str) -> None:
    """A6: motion is off, not only mentioned, when the reader asks for less."""
    plain, queries = split_media(css, "prefers-reduced-motion")
    reduce = " ".join(v for q, v in queries.items() if "no-preference" not in q)
    used = {m.group(1).lower() for m in MOTION_RE.finditer(plain + ";" + ";".join(page.inline_css))}
    for kind in sorted(used):
        if not re.search(rf"(?<![\w-]){kind}[\w-]*\s*:", reduce):
            rep.error("A6", f"CSS {kind} with no prefers-reduced-motion guard that turns it off")
    if page.smil and not re.search(r"display\s*:\s*none", reduce):
        rep.error(
            "A6",
            f"<{page.smil[0]}> runs whatever the reader's motion setting — CSS cannot pause it, so hide "
            "it with display: none in a prefers-reduced-motion: reduce block",
        )


def check_document(rep: Report, text: str, page: Page, css: str, template: bool) -> None:
    """A4, A7, A8, A9, C3 and the writing-mode ban — document-level checks."""
    written = [b for b in page.alt_blocks if b.strip()]
    if not page.alt_found:
        rep.error(
            "A4",
            'no prose alternative — expected a visible element with class="diagram-alt" '
            "(see references/prose-alternative.md)",
        )
    elif not written:
        rep.error("A4", "the prose alternative is empty")
    elif not template and any(is_placeholder(b) for b in written):
        rep.error("A4", "the prose alternative still holds the template's [placeholder] text")

    if not CONTRAST_MORE_RE.search(css):
        rep.error("A7", "no prefers-contrast: more variant block")

    for a in page.scrollers:
        if a.get("tabindex") != "0" or a.get("role") != "region" or not a.get("aria-label", "").strip():
            rep.error(
                "A8",
                'the .diagram-container scroller needs tabindex="0", role="region" and an aria-label, '
                "or a keyboard cannot scroll it",
            )
            break

    if not page.lang:
        rep.error("A9", "<html> has no lang, so a screen reader guesses the language")
    title = (page.title or "").strip()
    if not title:
        rep.error("A9", "the page has no <title>")
    elif is_placeholder(title) and not template:
        rep.error("A9", f"the page <title> is a placeholder: {title}")
    zoom = page.viewport.lower().replace(" ", "")
    limit = re.search(r"maximum-scale=([\d.]+)", zoom)
    if re.search(r"user-scalable=(no|0)", zoom) or (limit and float(limit.group(1).strip(".") or 0) < 2):
        rep.error("A9", "the viewport stops the reader zooming to 200%")
    if page.unnamed_images:
        rep.error("A9", f'{page.unnamed_images} <img> without alt (use alt="" when it is decoration)')

    nodes = len(NODE_RE.findall(text))
    if nodes > NODE_CEILING:
        rep.error(
            "C3",
            f"{nodes} nodes exceeds the ceiling of {NODE_CEILING} — split into "
            f"an overview plus a detail diagram rather than shrinking the type",
        )
    elif nodes == 0:
        rep.warn("C3", "no data-node attributes found; node ceiling not verified")

    if WRITING_MODE_RE.search(text):
        rep.error("C7", "vertical writing-mode text is unreadable in diagrams")


def lint(path: Path, tokens: dict[str, str], mode: str, template: bool = False) -> Report:
    rep = Report(path)
    text = HTML_COMMENT_RE.sub("", path.read_text(encoding="utf-8"))
    page = Page()
    page.feed(text)
    page.close()
    css = CSS_COMMENT_RE.sub("", "\n".join(page.css))
    css = CSS_URL_RE.sub(lambda m: m.group(0) if "#" in m.group(0)[:6] else "url()", css)
    # Scripts hold the embedded source and the motion controller, not markup.
    text = re.sub(r"(<script\b[^>]*>).*?(</script>)", r"\1\2", text, flags=re.S | re.I)
    text = re.sub(r"(<style\b[^>]*>).*?(</style>)", r"\1\2", text, flags=re.S | re.I)

    blocks = svg_blocks(text)
    if not blocks:
        rep.error("A3", "no <svg> found")
    for i, (attrs, body, _) in enumerate(blocks, start=1):
        if attrs.get("aria-hidden") == "true":
            continue
        check_semantics(rep, attrs, body, i, template)
        check_font_sizes(rep, attrs, body, i)
        check_color_only(rep, body, i)

    check_document(rep, text + css, page, css, template)
    check_motion(rep, page, css)
    check_tokens(rep, page, css, tokens, mode)
    return rep


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("paths", nargs="+", type=Path)
    ap.add_argument("--brand", required=True)
    ap.add_argument("--mode", default="light", choices=["light", "dark"])
    ap.add_argument(
        "--warn-only", action="store_true", help="report but always exit 0"
    )
    ap.add_argument(
        "--template", action="store_true", help="accept unfilled [placeholders]; for the shipped templates only"
    )
    args = ap.parse_args()

    tokens = load_brand(args.brand, args.mode)

    files = [p for p in args.paths if p.is_file()]
    missing = [p for p in args.paths if not p.is_file()]
    for path in missing:
        print(f"error: {path} is not a file, so it was not linted", file=sys.stderr)

    failed = 0
    for path in files:
        rep = lint(path, tokens, args.mode, args.template)
        if rep.errors or rep.warnings:
            print(f"\n{path}")
            for e in rep.errors:
                print(f"  FAIL {e}")
            for w in rep.warnings:
                print(f"  warn {w}")
        else:
            print(f"ok   {path}")
        if rep.errors:
            failed += 1

    print(
        f"\n{len(files)} file(s), {failed} failing "
        f"(brand={args.brand}, mode={args.mode})"
    )
    if missing:
        return 2
    if failed and not args.warn_only:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
