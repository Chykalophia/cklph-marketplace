#!/usr/bin/env python3
"""Export a diagram HTML file to a standalone, inline-safe SVG.

Ships inside the skill so an installed agent can produce a portable SVG without
re-deriving the transform:

    python3 <skill-dir>/scripts/export_svg.py my-diagram.html
    python3 <skill-dir>/scripts/export_svg.py my-diagram.html out.svg

Fixes the export gaps that make a fragment unsafe to open or inline:

1. Class-styled diagrams keep their page ``<style>`` rules by embedding a
   scoped copy inside the SVG (otherwise every shape falls back to black).
2. Referenceable ``<defs>`` IDs (markers, patterns, gradients, …) are prefixed
   with the file slug so several exported figures can share one host document
   without ``url(#arrow)`` resolving to the wrong declaration.
3. Conditional rules (``@media``, ``@supports``) stay conditional: the
   high-contrast and print tokens apply only where the reader asks for them.
4. HTML-only attribute syntax (``<g data-motion-item>``, ``data-step=1``) is
   rewritten as XML so the standalone file parses.

A source that breaks the single-file safety rules (self_check.py) is refused, and
so is a result that does: an export must never carry markup that runs or loads
something. Its one request is the Google Fonts @import.

The algorithm matches ``references/export.md``. No third-party deps.
"""

from __future__ import annotations

import argparse
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import self_check  # noqa: E402

# Fallback only. The export normally takes its fonts from the source HTML's own
# Google Fonts <link>, which brand-tokens.py writes from the resolved brand file.
# Hardcoding upstream's families here would ship a client's diagram with the
# house typefaces the moment it left the HTML wrapper.
GOOGLE_FONTS_IMPORT = (
    "@import url('https://fonts.googleapis.com/css2?family=Instrument+Serif:ital@0;1"
    "&amp;family=Geist:wght@400;500;600"
    "&amp;family=Geist+Mono:wght@400;500;600"
    "&amp;family=Noto+Serif:ital@0;1"
    "&amp;family=Noto+Sans+KR:wght@400;500;600"
    "&amp;family=Noto+Serif+KR:wght@400"
    "&amp;family=Noto+Sans+TC:wght@400;500;600"
    "&amp;family=Noto+Serif+TC:wght@400"
    "&amp;display=swap');"
)

# Page chrome that must not follow a diagram fragment out of its host document.
# The bare `svg { width; min-width }` rule is page layout too (see
# is_chrome_selector); `svg .zone` and `svg text` are diagram rules.
CHROME_SELECTOR_RE = re.compile(
    r"^(?:"
    r"\*|html|body|main|header|footer|h1|h2|h3|p"
    r"|\.frame|\.eyebrow|\.summary|\.cards?|\.card|\.footer|\.header"
    r")(?:\s|:|,|$)",
    re.IGNORECASE,
)
# A selector that starts at the <svg> element: `svg .zone`, `svg text`, `svg>g`.
SVG_TYPE_PREFIX_RE = re.compile(r"^svg(?![\w-])", re.IGNORECASE)
# Inherited properties the page sets on `body` that SVG content relies on:
# `stroke="currentColor"` reads `color`, and text without its own font rule
# reads `font-family`.
BODY_INHERITED_RE = re.compile(r"(?:^|;)\s*(color|font-family)\s*:\s*([^;]+)", re.IGNORECASE)

# HTML-only attribute syntax that strict XML rejects: a valueless attribute
# (`<g data-motion-item>`) or an unquoted value (`data-step=1`).
XML_OPAQUE_OPEN_RE = re.compile(r"<!--|<!\[CDATA\[")
START_TAG_RE = re.compile(
    r"<([A-Za-z][\w:.-]*)"
    r"((?:\s+[^\s\"'<>/=]+(?:\s*=\s*(?:\"[^\"]*\"|'[^']*'|[^\s\"'=<>`]+))?)*)"
    r"(\s*/?)>"
)
TAG_ATTR_RE = re.compile(
    r"(\s+)([^\s\"'<>/=]+)(?:(\s*=\s*)(\"[^\"]*\"|'[^']*'|[^\s\"'=<>`]+))?"
)

DEFS_ID_TAGS = (
    "marker",
    "pattern",
    "linearGradient",
    "radialGradient",
    "filter",
    "clipPath",
    "mask",
    "symbol",
)

STYLE_BLOCK_RE = re.compile(r"<style\b[^>]*>(.*?)</style>", re.IGNORECASE | re.DOTALL)
RULE_RE = re.compile(r"([^{}]+)\{([^{}]*)\}", re.DOTALL)
# At-rules whose body is itself a list of rules.
NESTED_AT_RULE_RE = re.compile(r"@(?:media|supports|container|layer)\b", re.IGNORECASE)
WHOLE_AT_RULE_RE = re.compile(r"@(?:font-face|(?:-webkit-)?keyframes)\b", re.IGNORECASE)
REDUCED_MOTION_RE = re.compile(r"prefers-reduced-motion", re.IGNORECASE)
RGBA_ATTR_RE = re.compile(
    r'(fill|stroke)="rgba\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d*\.?\d+)\s*\)"'
)
TRANSPARENT_ATTR_RE = re.compile(r'(fill|stroke)="transparent"')


def slug_for(path: Path) -> str:
    """Stable ID prefix from the source basename (no extension)."""
    slug = re.sub(r"[^a-zA-Z0-9_-]+", "-", path.stem).strip("-")
    if not slug:
        raise ValueError(f"cannot derive an ID slug from {path.name!r}")
    if slug[0].isdigit():
        slug = f"d-{slug}"
    return slug


def extract_first_svg(html: str) -> str:
    for tag, start, end in self_check.elements(html):
        if tag == "svg":
            return html[start:end]
    raise ValueError("no <svg> block found in source")


def _xml_start_tag(match: re.Match[str]) -> str:
    def attr(m: re.Match[str]) -> str:
        space, name, equals, value = m.groups()
        if value is None:
            return f'{space}{name}=""'
        if value[0] in "\"'":
            return m.group(0)
        return f'{space}{name}{equals}"{value}"'

    name, attrs, end = match.groups()
    return f"<{name}{TAG_ATTR_RE.sub(attr, attrs)}{end}>"


def xmlify_attributes(svg: str) -> str:
    """Rewrite valueless and unquoted HTML attributes as XML (`attr=""`).

    Comments and CDATA sections are copied unchanged.
    """
    out: list[str] = []
    pos = 0
    while True:
        opener = XML_OPAQUE_OPEN_RE.search(svg, pos)
        text_end = opener.start() if opener else len(svg)
        out.append(START_TAG_RE.sub(_xml_start_tag, svg[pos:text_end]))
        if opener is None:
            break
        closer = "-->" if opener.group(0) == "<!--" else "]]>"
        close_at = svg.find(closer, opener.end())
        stop = len(svg) if close_at == -1 else close_at + len(closer)
        out.append(svg[opener.start() : stop])
        pos = stop
        if close_at == -1:
            break
    return "".join(out)


# A tag is matched whole, so "<!--" inside an attribute value is not taken for a comment.
_TAG_OR_COMMENT_RE = re.compile(r"""<!--(?P<comment>.*?)-->|<[A-Za-z/](?:[^<>"']|"[^"]*"|'[^']*')*>""", re.DOTALL)


def drop_xml_invalid_comments(svg: str) -> str:
    """Remove comments that HTML allows and XML does not: "--" inside, or a "-" at the end."""
    def keep(match: re.Match[str]) -> str:
        text = match.group("comment")
        return "" if text is not None and ("--" in text or text.endswith("-")) else match.group(0)

    return _TAG_OR_COMMENT_RE.sub(keep, svg)


def ensure_xmlns(svg: str) -> str:
    if re.search(r'\bxmlns\s*=\s*["\']http://www\.w3\.org/2000/svg["\']', svg):
        return svg
    return re.sub(r"<svg\b", '<svg xmlns="http://www.w3.org/2000/svg"', svg, count=1)


def ensure_viewbox(svg: str) -> None:
    if not re.search(r"\bviewBox\s*=", svg, re.IGNORECASE):
        raise ValueError("SVG is missing a viewBox; refuse to guess")


def set_root_id(svg: str, root_id: str) -> str:
    """Put `id="{root_id}"` on the opening <svg> tag (replace any existing id)."""

    def repl(match: re.Match[str]) -> str:
        tag = match.group(0)
        if re.search(r"\bid\s*=", tag, re.IGNORECASE):
            tag = re.sub(r'\bid\s*=\s*("[^"]*"|\'[^\']*\')', f'id="{root_id}"', tag, count=1)
        else:
            tag = tag[:-1] + f' id="{root_id}">'
        return tag

    return re.sub(r"<svg\b[^>]*>", repl, svg, count=1, flags=re.IGNORECASE)


def is_chrome_selector(selector: str) -> bool:
    parts = [part.strip() for part in selector.split(",") if part.strip()]
    if not parts:
        return True
    return all(
        part.lower() == "svg" or CHROME_SELECTOR_RE.match(part) is not None for part in parts
    )


def scope_selector(selector: str, root_id: str) -> str:
    scoped: list[str] = []
    for part in selector.split(","):
        part = part.strip()
        if not part:
            continue
        if part == ":root" or part.startswith(":root"):
            # `:root { … }` and rare `:root .x` → bind tokens to the SVG root.
            remainder = part[len(":root") :].strip()
            scoped.append(f"#{root_id}" + (f" {remainder}" if remainder else ""))
        elif part.startswith("#"):
            # Already an ID selector — leave alone (title/desc IDs stay global).
            scoped.append(part)
        elif SVG_TYPE_PREFIX_RE.match(part):
            # The exported root is the <svg> itself, so `svg .zone` becomes
            # `#root .zone` (`#root svg .zone` would match nothing). A bare
            # `svg` in a mixed list is page layout and is dropped.
            rest = part[len("svg") :]
            if rest:
                scoped.append(f"#{root_id}{rest}")
        else:
            scoped.append(f"#{root_id} {part}")
    return ", ".join(scoped)


def body_inherited_css(selector: str, body: str, root_id: str) -> str:
    """Bind `color` / `font-family` from a dropped `body` rule to the SVG root."""
    parts = [part.strip().lower() for part in selector.split(",")]
    if "body" not in parts:
        return ""
    declarations = [
        f"{name.lower()}: {value.strip()}" for name, value in BODY_INHERITED_RE.findall(body)
    ]
    if not declarations:
        return ""
    return f"#{root_id} {{ {'; '.join(declarations)}; }}"


def escape_css_for_xml(css: str) -> str:
    """Escape XML-sensitive characters in CSS embedded inside an SVG <style>."""
    # Order matters: amp first so we do not re-escape entities we just wrote.
    return css.replace("&", "&amp;").replace("<", "&lt;")


def css_rules(css: str) -> list[tuple[str, str]]:
    """(prelude, body) of each top-level rule; a nested block stays inside its body."""
    rules: list[tuple[str, str]] = []
    depth, start, body_start, quote, prelude = 0, 0, 0, "", ""
    pos = 0
    while pos < len(css):
        char = css[pos]
        if char == "\\":
            pos += 2
            continue
        if quote:
            quote = "" if char == quote else quote
        elif char in "\"'":
            quote = char
        elif char == ";" and depth == 0:
            start = pos + 1
        elif char == "{":
            if depth == 0:
                prelude, body_start = " ".join(css[start:pos].split()), pos + 1
            depth += 1
        elif char == "}" and depth:
            depth -= 1
            if depth == 0:
                rules.append((prelude, css[body_start:pos].strip()))
                start = pos + 1
        pos += 1
    if depth:
        raise ValueError("unbalanced braces in the page CSS")
    return rules


def scoped_rules(css: str, root_id: str, context: str = "") -> list[str]:
    kept: list[str] = []
    for selector, body in css_rules(css):
        if not selector or not body:
            continue
        if WHOLE_AT_RULE_RE.match(selector):
            # No selector to prefix: brand faces and keyframe steps travel as written.
            kept.append(f"{selector} {{ {body} }}")
            continue
        if NESTED_AT_RULE_RE.match(selector):
            inner = scoped_rules(body, root_id, selector)
            if inner:
                kept.append(f"{selector} {{ {' '.join(inner)} }}")
            continue
        if selector.startswith("@"):
            continue
        if REDUCED_MOTION_RE.search(context) and selector.startswith("*"):
            # The page's `* { animation: none }` guard also covers the drawing.
            kept.append(f"#{root_id}, #{root_id} * {{ {body} }}")
            continue
        inherited = body_inherited_css(selector, body, root_id)
        if inherited:
            kept.append(inherited)
        if not is_chrome_selector(selector):
            kept.append(f"{scope_selector(selector, root_id)} {{ {body} }}")
    return kept


def page_styles(html: str) -> list[str]:
    return [STYLE_BLOCK_RE.sub(r"\1", html[start:end])
            for tag, start, end in self_check.elements(html) if tag == "style"]


def diagram_css_from_html(html: str, root_id: str) -> str:
    """Filter page <style> rules down to diagram rules, scoped under root_id."""
    kept: list[str] = []
    for block in page_styles(html):
        # A comment before a rule would otherwise become part of its selector
        # (`/* Tokens */ :root` is not recognised as `:root`).
        block = self_check.strip_css_comments(block)
        # Escape rule text before it lands in SVG XML (e.g. content:"R&D").
        kept.extend(escape_css_for_xml(rule) for rule in scoped_rules(block, root_id))
    return "\n      ".join(kept)


def fonts_import_from_html(html: str) -> str:
    """The source page's own Google Fonts stylesheet as an @import, else the fallback."""
    for tag, _rel, value in self_check.parsed_document(html).references:
        if tag == "link" and self_check.is_approved_google_fonts_stylesheet(value):
            return f"@import url('{value.replace('&', '&amp;')}');"
    return GOOGLE_FONTS_IMPORT


def merge_style_into_defs(svg: str, style_css: str, fonts_import: str = GOOGLE_FONTS_IMPORT) -> str:
    """Ensure one <defs> and place a <style> with fonts + diagram CSS first."""
    style_inner = fonts_import
    if style_css.strip():
        style_inner = f"{fonts_import}\n      {style_css.strip()}"
    style_tag = f"<style>{style_inner}</style>"

    defs_match = re.search(r"<defs\b[^>]*>", svg, re.IGNORECASE)
    if defs_match:
        insert_at = defs_match.end()
        return svg[:insert_at] + "\n      " + style_tag + svg[insert_at:]

    # No defs yet — insert one right after the opening svg tag (after title/desc
    # would also be fine; putting defs first keeps markers available).
    open_match = re.match(r"<svg\b[^>]*>", svg, re.IGNORECASE)
    assert open_match is not None
    insert_at = open_match.end()
    return (
        svg[:insert_at]
        + f"\n  <defs>\n      {style_tag}\n  </defs>"
        + svg[insert_at:]
    )


def find_defs_ids(svg: str) -> list[str]:
    """IDs on referenceable elements living under <defs>."""
    defs_blocks = re.findall(r"<defs\b[^>]*>(.*?)</defs>", svg, re.IGNORECASE | re.DOTALL)
    if not defs_blocks:
        return []
    tag_alt = "|".join(DEFS_ID_TAGS)
    pattern = re.compile(
        rf"<(?:{tag_alt})\b[^>]*\bid\s*=\s*[\"']([^\"']+)[\"']",
        re.IGNORECASE,
    )
    found: list[str] = []
    seen: set[str] = set()
    for block in defs_blocks:
        for match in pattern.finditer(block):
            ident = match.group(1)
            if ident not in seen:
                seen.add(ident)
                found.append(ident)
    return found


def namespace_defs_ids(svg: str, prefix: str) -> str:
    """Prefix defs IDs and rewrite url(#…)/href="#…" references, longest first."""
    ids = find_defs_ids(svg)
    if not ids:
        return svg
    for old in sorted(ids, key=len, reverse=True):
        new = f"{prefix}-{old}"
        svg = re.sub(
            rf'(\bid\s*=\s*[\'"]){re.escape(old)}([\'"])',
            rf"\1{new}\2",
            svg,
        )
        svg = re.sub(
            rf"url\(\s*#\s*{re.escape(old)}\s*\)",
            f"url(#{new})",
            svg,
            flags=re.IGNORECASE,
        )
        svg = re.sub(
            rf"""((?:xlink:)?href\s*=\s*['"])#{re.escape(old)}(['"])""",
            rf"\1#{new}\2",
            svg,
            flags=re.IGNORECASE,
        )
    return svg


def normalize_rgba_presentation_attrs(svg: str) -> str:
    """Split rgba()/transparent presentation attrs for strict SVG 1.1 importers."""

    def repl(match: re.Match[str]) -> str:
        prop, r, g, b, a = match.groups()
        return '{0}="#{1:02x}{2:02x}{3:02x}" {0}-opacity="{4}"'.format(
            prop, int(r), int(g), int(b), a
        )

    svg = RGBA_ATTR_RE.sub(repl, svg)
    svg = TRANSPARENT_ATTR_RE.sub(r'\1="none"', svg)
    return svg


def has_diagram_stylesheet(svg: str) -> bool:
    """True when a <style> block contains CSS rules beyond the fonts @import."""
    for block in STYLE_BLOCK_RE.findall(svg):
        stripped = re.sub(r"@import\b[^;]*;", "", block, flags=re.IGNORECASE)
        stripped = re.sub(r"/\*.*?\*/", "", stripped, flags=re.DOTALL)
        if RULE_RE.search(stripped):
            return True
    return False


def assert_export_gate(svg: str) -> None:
    """Refuse a class-styled fragment that shipped without diagram CSS.

    A fonts-only <style> (Google Fonts @import with no rules) does not count —
    class-based fills would still render as black boxes.
    """
    if re.search(r"\bclass\s*=", svg) and not has_diagram_stylesheet(svg):
        raise ValueError(
            "exported SVG uses class= but has no diagram CSS rules; class-based "
            "fills would render as black boxes. Carry the page CSS into the SVG."
        )


def assert_safe_source(html: str) -> None:
    """Refuse a page whose markup could run or load something once exported."""
    errors = self_check.safety_errors(html)
    if errors:
        raise ValueError(f"source fails the safety check: {'; '.join(errors[:3])}")


def export_svg_document(html: str, source_path: Path) -> str:
    """Transform source HTML into a standalone SVG document string."""
    assert_safe_source(html)
    slug = slug_for(source_path)
    root_id = f"{slug}-root"
    svg = xmlify_attributes(drop_xml_invalid_comments(extract_first_svg(html)))
    ensure_viewbox(svg)
    svg = ensure_xmlns(svg)
    svg = set_root_id(svg, root_id)
    diagram_css = diagram_css_from_html(html, root_id)
    svg = merge_style_into_defs(svg, diagram_css, fonts_import_from_html(html))
    svg = namespace_defs_ids(svg, slug)
    svg = normalize_rgba_presentation_attrs(svg)
    assert_export_gate(svg)
    document = '<?xml version="1.0" encoding="UTF-8"?>\n' + svg + "\n"
    # Catch any remaining XML-breaking characters in carried content.
    try:
        ET.fromstring(document)
    except ET.ParseError as exc:
        raise ValueError(f"exported SVG is not well-formed XML: {exc}") from exc
    # The checked source is not the exported text: the drawing was cut out of it,
    # rewritten as XML and given new CSS. So the result is checked as it is.
    errors = self_check.exported_svg_errors(document)
    if errors:
        raise ValueError(f"the exported SVG fails the safety check: {'; '.join(errors[:3])}")
    return document


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Export a cklph-diagram HTML file to a standalone SVG."
    )
    parser.add_argument("source", type=Path, help="Source .html diagram file")
    parser.add_argument(
        "output",
        type=Path,
        nargs="?",
        help="Output .svg path (default: <source-stem>.svg next to the source)",
    )
    args = parser.parse_args(argv)

    source: Path = args.source
    if not source.is_file():
        print(f"error: source not found: {source}", file=sys.stderr)
        return 2
    if source.name == "index.html" and source.parent.name == "assets":
        print(
            "error: refuse to export the gallery (assets/index.html); "
            "pick a specific diagram file",
            file=sys.stderr,
        )
        return 2

    try:
        html = self_check.read_source(source)
        document = export_svg_document(html, source)
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    output = args.output if args.output is not None else source.with_suffix(".svg")
    output.write_text(document, encoding="utf-8")
    print(output)
    return 0


if __name__ == "__main__":
    sys.exit(main())
