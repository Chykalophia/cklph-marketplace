#!/usr/bin/env python3
"""Self-check a generated diagram HTML file, with no third-party deps.

Ships inside the skill so an installed agent can verify its own output:

    python3 <skill-dir>/scripts/self_check.py my-diagram.html

Checks the accessible-SVG contract, the single-file safety rules (no remote
assets beyond the approved Google Fonts stylesheet, no local files, no executable
attributes, no elements, SMIL targets or CSS functions outside a fixed list, no
encoding but UTF-8, no markup that a browser parses differently from this checker, no scripts other than the one canonical motion controller), and — when motion
markup is present — the structural motion contract. This is a distilled
subset of the repository gates (`lint-a11y.py`, `verify-motion.py`), which
remain the authority for contributions to the repository itself.
"""

from __future__ import annotations

import argparse
import html as htmllib
import json
import re
import sys
import xml.etree.ElementTree as ET
from collections import Counter
from collections.abc import Iterator
from html.parser import HTMLParser
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import page_guard  # noqa: E402

SKILL_DIR = Path(__file__).resolve().parent.parent
MOTION_TEMPLATE = SKILL_DIR / "assets" / "template-motion.html"
MODES = {"none", "reveal", "step", "loop"}
ACTIONS = {"play", "pause", "replay", "prev", "next"}
ASCII_DECIMAL_RE = re.compile(r"^[0-9]+$")
XML_DECLARATION = '<?xml version="1.0" encoding="UTF-8"?>\n'
SVG_NS, XHTML_NS = "http://www.w3.org/2000/svg", "http://www.w3.org/1999/xhtml"
XLINK_NS, XML_NS = "http://www.w3.org/1999/xlink", "http://www.w3.org/XML/1998/namespace"

CSS_ESCAPE_RE = re.compile(r"\\(?:([0-9a-fA-F]{1,6})[ \t\n]?|([^\n]))")
CSS_NAME_RE = re.compile(r"(?:[\w-]|[^\x00-\x7f]|\\(?:[0-9a-fA-F]{1,6}[ \t\n]?|[^\n]))+", re.ASCII)
CSS_STRING_RE = re.compile(r"\"(?:[^\"\\\n]|\\.)*\"|'(?:[^'\\\n]|\\.)*'", re.DOTALL)
CSS_URL_ARG_RE = re.compile(rf"\s*({CSS_STRING_RE.pattern}|[^\s\"'()\\]*)\s*\)", re.DOTALL)
CSS_AT_RULES = {
    "media", "supports", "container", "layer", "font-face", "keyframes", "-webkit-keyframes", "page",
    "property",
}
# A CSS function can fetch (image-set, src, cross-fade), so only these may appear.
CSS_FUNCTIONS = {
    # values
    "var", "env", "calc", "min", "max", "clamp", "round", "abs", "sign", "counter", "counters", "attr",
    "rgb", "rgba", "hsl", "hsla", "hwb", "lab", "lch", "oklab", "oklch", "color", "color-mix", "light-dark",
    "linear-gradient", "radial-gradient", "conic-gradient", "repeating-linear-gradient",
    "repeating-radial-gradient", "repeating-conic-gradient", "repeat", "minmax", "fit-content",
    "cubic-bezier", "steps", "linear", "format", "tech", "local",
    # transforms, filters and shapes
    "translate", "translatex", "translatey", "translatez", "translate3d", "scale", "scalex", "scaley",
    "scalez", "scale3d", "rotate", "rotatex", "rotatey", "rotatez", "rotate3d", "skew", "skewx", "skewy",
    "matrix", "matrix3d", "perspective", "blur", "brightness", "contrast", "drop-shadow", "grayscale",
    "hue-rotate", "invert", "opacity", "saturate", "sepia", "circle", "ellipse", "inset", "polygon", "path",
    "rect", "xywh",
    # selectors and conditions
    "not", "is", "where", "has", "nth-child", "nth-last-child", "nth-of-type", "nth-last-of-type", "lang",
    "dir", "and", "or", "selector", "style",
}
# An embedded font (scaffold.py writes the brand's licensed faces this way) is inert.
CSS_FONT_DATA_RE = re.compile(
    r"data:(?:font/(?:woff2|woff|ttf|otf)|application/font-woff2?);base64,[A-Za-z0-9+/=]+", re.IGNORECASE)
# Attributes whose value is prose, a name or a number. Every other one may be CSS.
PLAIN_ATTRS = {
    "class", "id", "alt", "title", "content", "name", "lang", "d", "points", "datetime", "summary",
    "attributename", "xmlns",
}
PLAIN_PREFIXES = ("aria-", "data-", "xmlns:")
GOOGLE_FONTS_RE = re.compile(r"https://fonts\.googleapis\.com/css2\?[A-Za-z0-9=&:;,@+%._|~-]+")
FONT_PRECONNECT_RE = re.compile(r"https://fonts\.(?:googleapis|gstatic)\.com/?")
REFERENCE_ATTRS = {
    "style",
    "fill",
    "stroke",
    "filter",
    "clip-path",
    "mask",
    "marker",
    "marker-start",
    "marker-mid",
    "marker-end",
    "cursor",
}
REFERENCE_ATTRS = {
    "src",
    "href",
    "xlink:href",
    "poster",
    "srcset",
    "action",
    "formaction",
    "ping",
    "background",
    "imagesrcset",
    "data",
    "manifest",
    "cite",
    "longdesc",
    "attributionsrc",
}
SRCSET_ATTRS = {"srcset", "imagesrcset"}
# A data: image is inert in <img> and <image>. Anywhere else it is a document.
DATA_IMAGE_TAGS = {"img", "image", "feimage", "source", "link"}

# What a diagram page may contain. An element that is not listed is refused, so
# a new way to run or embed content is refused before anyone has to name it.
ALLOWED_TAGS = {
    # page
    "html", "head", "meta", "title", "link", "style", "body", "main", "header", "footer",
    "section", "article", "aside", "nav", "div", "span", "p", "h1", "h2", "h3", "h4", "h5",
    "h6", "ul", "ol", "li", "dl", "dt", "dd", "strong", "em", "b", "i", "u", "s", "small",
    "sub", "sup", "code", "pre", "kbd", "samp", "var", "abbr", "cite", "q", "blockquote",
    "time", "mark", "br", "wbr", "hr", "a", "img", "picture", "source", "figure",
    "figcaption", "table", "caption", "colgroup", "col", "thead", "tbody", "tfoot", "tr",
    "th", "td", "details", "summary", "noscript", "button", "label", "output", "script",
    # drawing
    "svg", "g", "defs", "symbol", "use", "desc", "metadata", "rect", "circle", "ellipse",
    "line", "polyline", "polygon", "path", "text", "tspan", "textpath", "image", "marker",
    "pattern", "mask", "clippath", "foreignobject", "lineargradient", "radialgradient", "stop", "filter",
    "switch", "view", "animate", "animatetransform", "animatemotion", "set", "mpath",
    "feblend", "fecolormatrix", "fecomponenttransfer", "fecomposite", "feconvolvematrix",
    "fediffuselighting", "fedisplacementmap", "fedistantlight", "fedropshadow", "feflood",
    "fefunca", "fefuncb", "fefuncg", "fefuncr", "fegaussianblur", "feimage", "femerge",
    "femergenode", "femorphology", "feoffset", "fepointlight", "fespecularlighting",
    "fespotlight", "fetile", "feturbulence",
}
SMIL_TAGS = {"animate", "animatetransform", "animatemotion", "set"}
SMIL_TARGETS = {
    "opacity", "fill", "fill-opacity", "stroke", "stroke-opacity", "stroke-width", "stroke-dasharray",
    "stroke-dashoffset", "stop-color", "stop-opacity", "color", "visibility", "display", "font-size",
    "transform", "gradienttransform", "patterntransform", "d", "points", "pathlength", "startoffset",
    "offset", "viewbox", "x", "y", "x1", "x2", "y1", "y2", "cx", "cy", "r", "rx", "ry", "dx", "dy",
    "width", "height",
}
DATA_IMAGE_RE = re.compile(r"data:image/(?:png|jpe?g|gif|webp|avif|svg\+xml)[;,]", re.IGNORECASE)
RELATIVE_LINK_RE = re.compile(r"[\w.-]+(?:/[\w.-]+)*(?:\?[\w=&%.-]*)?(?:#[\w%.-]*)?", re.ASCII)

# Python and browsers disagree on where some tags, comments and raw text end.
# markup_errors() accepts only markup that both read the same way.
STRICT_START_RE = re.compile(
    r"<([A-Za-z][A-Za-z0-9:_-]*)"
    r"(?:\s+[A-Za-z_:@][\w:.-]*(?:\s*=\s*(?:\"[^\"]*\"|'[^']*'|[^\s\"'=<>`]+))?)*"
    r"\s*/?>",
    re.ASCII,
)
STRICT_END_RE = re.compile(r"</[A-Za-z][A-Za-z0-9:_-]*\s*>", re.ASCII)
DOCTYPE_RE = re.compile(r"<!doctype\s+html\s*>", re.IGNORECASE)
TAG_LIKE_RE = re.compile(r"<[A-Za-z/!?]")
RAW_TAGS = {"style", "title", "noscript", "script"}
CONTROL_RE = re.compile(r"[\x00-\x08\x0b-\x1f\x7f\ufeff]")
CHARSET_RE = re.compile(r"<meta\s+charset\s*=\s*([\"']?)utf-8\1\s*/?>", re.IGNORECASE)
CHARSET_WITHIN = 1024
NOSCRIPT_BODY_RE = re.compile(r"(?:[^<]|</?(?:p|br|strong|em)>)*", re.IGNORECASE)


def markup_errors(source: str) -> list[str]:
    """Markup a browser could read differently from Python's HTMLParser.

    A browser parses the children of a <style> inside <svg> as real elements;
    HTMLParser reports them as text. Rather than model every such difference,
    this refuses the constructs that cause them: tags inside a <style> that comes
    after the first <svg>, inside <title>, <noscript> or the embedded source, ambiguous comments, CDATA sections,
    processing instructions and malformed tags.
    """

    def at(pos: int) -> str:
        return f"line {source.count(chr(10), 0, pos) + 1}: {source[pos:pos + 40]!r}"

    errors: list[str] = []
    pos = 0
    # Set at the first <svg> and never cleared. Stray end tags make it unsafe to
    # say that a browser has left the drawing.
    seen_svg = False
    while True:
        pos = source.find("<", pos)
        if pos == -1:
            return errors
        if not TAG_LIKE_RE.match(source, pos):
            pos += 1
            continue
        if source.startswith("<!--", pos):
            end = source.find("-->", pos + 4)
            body = source[pos + 4 : end]
            if end == -1 or body.startswith((">", "->")) or "--!>" in body:
                errors.append(f"comment that browsers end elsewhere, {at(pos)}")
                return errors
            pos = end + 3
            continue
        match = (
            DOCTYPE_RE.match(source, pos)
            or STRICT_END_RE.match(source, pos)
            or STRICT_START_RE.match(source, pos)
        )
        if match is None:
            errors.append(f"malformed or unsupported markup, {at(pos)}")
            return errors
        pos = match.end()
        tag = (match.group(1) if match.re is STRICT_START_RE else "").casefold()
        seen_svg = seen_svg or tag == "svg"
        if tag not in RAW_TAGS:
            continue
        if match.group(0).endswith("/>"):
            # Python reads <style/> as empty. A browser reads what follows as its content.
            errors.append(f"<{tag}/> does not close itself, {at(match.start())}")
            return errors
        close = re.compile(rf"</{tag}(?=[\s/>])", re.IGNORECASE).search(source, pos)
        if close is None:
            errors.append(f"<{tag}> is never closed")
            return errors
        body = source[pos : close.start()]
        if tag == "noscript":
            bad = NOSCRIPT_BODY_RE.fullmatch(body) is None
        elif tag == "script" and "data-diagram-controls" in match.group(0):
            bad = "<!--" in body
        elif tag == "style" and not seen_svg:
            bad = False
        else:
            bad = TAG_LIKE_RE.search(body) is not None
        if bad:
            errors.append(f"markup inside <{tag}>, {at(pos)}")
            return errors
        pos = close.start()


def elements(source: str) -> Iterator[tuple[str, int, int]]:
    """(tag, start, end) of every <style> and every outermost <svg>, in closing order.

    For a source that markup_errors() accepts. Comments, attribute values and raw
    text are skipped, so markup that a browser never builds is never returned.
    """
    pos = depth = svg_start = 0
    while (pos := source.find("<", pos)) != -1:
        if source.startswith("<!--", pos):
            end = source.find("-->", pos + 4)
            if end == -1:
                return
            pos = end + 3
            continue
        start = pos
        if match := STRICT_END_RE.match(source, pos):
            pos = match.end()
            if depth and match.group(0)[2:-1].strip().casefold() == "svg":
                depth -= 1
                if depth == 0:
                    yield "svg", svg_start, pos
            continue
        match = STRICT_START_RE.match(source, pos)
        if match is None:
            pos += 1
            continue
        pos, tag = match.end(), match.group(1).casefold()
        closed = match.group(0).endswith("/>")
        if tag == "svg" and not closed:
            svg_start = svg_start if depth else start
            depth += 1
        elif tag in RAW_TAGS and not closed:
            close = re.compile(rf"</{tag}\s*>", re.IGNORECASE).search(source, pos)
            if close is None:
                return
            pos = close.end()
            if tag == "style":
                yield "style", start, pos


def encoding_errors(source: str) -> list[str]:
    """Reasons a browser could decode the file as something other than UTF-8."""
    if match := CONTROL_RE.search(source):
        return [f"control character or byte order mark U+{ord(match.group(0)):04X}"]
    visible = re.sub(r"<!--.*?-->", lambda m: " " * len(m.group(0)), source, flags=re.DOTALL)
    first = re.search(r"<meta\b", visible, re.IGNORECASE)
    declared = CHARSET_RE.match(source, first.start()) if first else None
    if declared is None:
        return ['the first <meta> must be <meta charset="utf-8">']
    if len(source[: declared.end()].encode("utf-8", "surrogatepass")) > CHARSET_WITHIN:
        return [f"the charset is declared after the first {CHARSET_WITHIN} bytes, where a browser may miss it"]
    return []


def read_source(path: Path) -> str:
    """The text of a page, or ValueError when it is not plain UTF-8 without a byte order mark."""
    raw = path.read_bytes()
    if raw.startswith((b"\xef\xbb\xbf", b"\xff\xfe", b"\xfe\xff")):
        raise ValueError(f"{path.name} starts with a byte order mark; save it as UTF-8 without one")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise ValueError(f"{path.name} is not UTF-8: {exc}") from exc
    return text.replace("\r\n", "\n").replace("\r", "\n")


class DiagramParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.roots: list[dict[str, str]] = []
        self.items: list[dict[str, str]] = []
        self.actions: set[str] = set()
        self.controls = 0
        self.statuses: list[dict[str, str]] = []
        self.statuses_in_controls = 0
        self.scripts: list[dict[str, object]] = []
        self.styles: list[str] = []
        self.css_attributes: list[str] = []
        self.charsets: list[str] = []
        self.svgs: list[dict[str, object]] = []
        self.unsafe: list[str] = []
        self.references: list[tuple[str, str, str]] = []
        self._svg_depth = 0
        self._current_svg: dict[str, object] | None = None
        self._capture: str | None = None
        self._current_script: dict[str, object] | None = None
        self._in_style = False
        self._element_stack: list[str] = []
        self._motion_root_depth: int | None = None
        self._controls_depth: int | None = None

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        tag = tag.casefold()
        normalized_attrs = [(key.casefold(), value or "") for key, value in attrs]
        data: dict[str, str] = {}
        for key, value in normalized_attrs:
            data.setdefault(key, value)
        if tag not in ALLOWED_TAGS:
            self.unsafe.append(f"<{tag}> is not allowed in a diagram file")
        if tag == "meta" and "http-equiv" in data:
            self.unsafe.append("<meta http-equiv> is not allowed in a diagram file")
        if tag in SMIL_TAGS:
            target = data.get("attributename", "").strip().casefold()
            if target not in SMIL_TARGETS and (target or tag != "animatemotion"):
                self.unsafe.append(f"<{tag}> may not animate {target or 'an unnamed attribute'}")
        for key, value in normalized_attrs:
            if key.startswith("on"):
                self.unsafe.append(f"executable attribute {key} on <{tag}>")
            if key in {"srcdoc", "xml:base"} or (key == "name" and tag in {"img", "image"}):
                self.unsafe.append(f"{key} attribute on <{tag}>")
            if key == "charset":
                self.charsets.append(value)
            # A prefix is only a name: in XML, any prefix can stand for xlink.
            if key.rpartition(":")[2] in REFERENCE_ATTRS:
                urls = srcset_urls(value) if key in SRCSET_ATTRS else [value]
                self.references += [(tag, data.get("rel", ""), url) for url in urls]
            elif key not in PLAIN_ATTRS and not key.startswith(PLAIN_PREFIXES):
                self.css_attributes.append(value)
        if "data-motion-root" in data:
            self.roots.append(data)
            if self._motion_root_depth is None:
                self._motion_root_depth = len(self._element_stack)
        if self._motion_root_depth is not None:
            if "data-motion-item" in data:
                self.items.append(data)
            if "data-motion-action" in data:
                self.actions.add(data["data-motion-action"])
            if "data-motion-controls" in data:
                self.controls += 1
                if self._controls_depth is None:
                    self._controls_depth = len(self._element_stack)
            if "data-motion-status" in data:
                self.statuses.append(data)
                if self._controls_depth is not None:
                    self.statuses_in_controls += 1
        if tag == "script":
            self._current_script = {
                "attrs": data,
                "attr_names": [name for name, _value in normalized_attrs],
                "body": [],
                "closed": False,
            }
            self.scripts.append(self._current_script)
        if tag == "style":
            self._in_style = True
            self.styles.append("")
        self._element_stack.append(tag)
        if tag == "svg" and self._svg_depth == 0:
            self._svg_depth = 1
            self._current_svg = {"attrs": data, "first": None, "title": {}, "desc": {}}
            self.svgs.append(self._current_svg)
            return
        if self._svg_depth:
            self._svg_depth += 1
            assert self._current_svg is not None
            if self._svg_depth == 2 and self._current_svg["first"] is None:
                self._current_svg["first"] = tag
            if self._svg_depth == 2 and tag in {"title", "desc"}:
                self._current_svg[tag] = {"attrs": data, "text": ""}
                self._capture = tag

    def handle_endtag(self, tag: str) -> None:
        tag = tag.casefold()
        if tag == "script" and self._current_script is not None:
            self._current_script["closed"] = True
            self._current_script = None
        if tag == "style":
            self._in_style = False
        if self._svg_depth:
            if tag in {"title", "desc"}:
                self._capture = None
            self._svg_depth -= 1
            if self._svg_depth == 0:
                self._current_svg = None
        for index in range(len(self._element_stack) - 1, -1, -1):
            if self._element_stack[index] == tag:
                del self._element_stack[index:]
                break
        if (
            self._motion_root_depth is not None
            and len(self._element_stack) <= self._motion_root_depth
        ):
            self._motion_root_depth = None
        if (
            self._controls_depth is not None
            and len(self._element_stack) <= self._controls_depth
        ):
            self._controls_depth = None

    def handle_data(self, data: str) -> None:
        if self._current_script is not None:
            body = self._current_script["body"]
            assert isinstance(body, list)
            body.append(data)
        if self._in_style:
            self.styles[-1] += data
        if self._capture and self._current_svg:
            node = self._current_svg[self._capture]
            assert isinstance(node, dict)
            node["text"] = str(node.get("text", "")) + data


def normalized_controller(body: str) -> str:
    return body.replace("\r\n", "\n").replace("\r", "\n").strip()


def parsed_document(source: str) -> DiagramParser:
    parser = DiagramParser()
    parser.feed(source)
    parser.close()
    return parser


def srcset_urls(value: str) -> list[str]:
    """Every candidate URL of a srcset, split the way the HTML standard splits it."""
    urls, pos = [], 0
    while match := re.compile(r"[\s,]*([^\s]+)").match(value, pos):
        url, pos = match.group(1), match.end()
        if url.endswith(","):
            url = url.rstrip(",")
        else:
            comma = value.find(",", pos)
            pos = len(value) if comma == -1 else comma
        urls.append(url)
    return urls


def is_approved_google_fonts_stylesheet(value: str) -> bool:
    return GOOGLE_FONTS_RE.fullmatch(value) is not None


def reference_error(tag: str, rel: str, value: str) -> str | None:
    """Why this URL may not be in a diagram file, or None.

    Allowed: a fragment, an inline image, the approved font host, and on <a> a
    plain relative link, which loads only when a reader follows it.
    """
    # A browser drops tabs and newlines inside a URL and trims controls around it.
    url = re.sub(r"[\t\n\r]", "", value).strip("".join(map(chr, range(0x21))))
    rels = rel.casefold().split()
    if not url or url.startswith("#"):
        return None
    if DATA_IMAGE_RE.match(url) and tag in DATA_IMAGE_TAGS and (tag != "link" or rels in (["icon"], ["shortcut", "icon"])):
        return None
    if tag == "a" and RELATIVE_LINK_RE.fullmatch(url):
        return None
    if tag == "link" and rels == ["preconnect"] and FONT_PRECONNECT_RE.fullmatch(url):
        return None
    if tag == "link" and "stylesheet" in rels:
        if rels == ["stylesheet"] and is_approved_google_fonts_stylesheet(url):
            return None
        return f"stylesheet is not the approved Google Fonts /css2 URL: {url[:80]}"
    return f"reference to another file or host on <{tag}>: {url[:80]}"


def css_name(raw: str) -> str:
    def char(match: re.Match[str]) -> str:
        if match.group(1) is None:
            return match.group(2)
        code = int(match.group(1), 16)
        return chr(code) if 0 < code <= 0x10FFFF else "\N{REPLACEMENT CHARACTER}"

    return CSS_ESCAPE_RE.sub(char, raw)


def css_tokens(css: str) -> Iterator[tuple[str, str, int, int]]:
    """(kind, value, start, end) for the parts of CSS that matter here.

    Kinds: comment, string, at, function, url, slashes, name and broken. Strings
    and comments are read as a browser reads them, so neither can hide the other.
    What a browser would have to repair is "broken".
    """
    css = css.replace("\f", "\n")
    pos = 0
    while pos < len(css):
        start, char = pos, css[pos]
        if css.startswith("/*", pos):
            end = css.find("*/", pos + 2)
            pos = len(css) if end == -1 else end + 2
            yield ("broken" if end == -1 else "comment"), css[start:pos], start, pos
        elif char in "\"'":
            match = CSS_STRING_RE.match(css, pos)
            pos = match.end() if match else len(css)
            yield ("string" if match else "broken"), css[start:pos], start, pos
        elif css.startswith("//", pos):
            pos += 2
            yield "slashes", "//", start, pos
        elif char == "@" and (match := CSS_NAME_RE.match(css, pos + 1)):
            pos = match.end()
            yield "at", css_name(match.group(0)).casefold(), start, pos
        elif match := CSS_NAME_RE.match(css, pos):
            pos, name = match.end(), css_name(match.group(0)).casefold()
            if not css.startswith("(", pos):
                yield "name", name, start, pos
                continue
            pos += 1
            if name != "url":
                yield "function", name, start, pos
                continue
            arg = CSS_URL_ARG_RE.match(css, pos)
            pos = arg.end() if arg else len(css)
            value = arg.group(1) if arg else ""
            value = css_name(value[1:-1]) if value[:1] in {"'", '"'} else value
            yield ("url" if arg else "broken"), value, start, pos
        elif char == "\\":
            pos += 1
            yield "broken", char, start, pos
        else:
            pos += 1


def strip_css_comments(css: str) -> str:
    out, pos = [], 0
    for kind, _value, start, end in css_tokens(css):
        if kind == "comment":
            out.append(css[pos:start])
            pos = end
    return "".join(out) + css[pos:]


def css_errors(css: str, exported: bool = False) -> list[str]:
    """Why this CSS could load something. ``exported`` allows the font @import that
    export_svg.py writes, because a standalone SVG has no <link>."""
    errors: list[str] = []
    previous = ""
    for kind, value, _start, _end in css_tokens(css):
        if kind == "comment":
            continue
        if kind == "broken":
            errors.append(f"CSS that a browser has to repair: {value[:40]!r}")
        elif kind == "slashes":
            errors.append("remote reference in CSS is not allowed")
        elif kind == "at" and value not in CSS_AT_RULES and not (exported and value == "import"):
            errors.append(f"CSS @{value} is not allowed")
        elif kind == "function" and value not in CSS_FUNCTIONS:
            errors.append(f"CSS {value}() is not allowed")
        elif kind == "url" and not (
            value.startswith("#")
            or CSS_FONT_DATA_RE.fullmatch(value)
            or (previous == "@import" and is_approved_google_fonts_stylesheet(htmllib.unescape(value)))
        ):
            errors.append("non-fragment CSS url() is not allowed")
        elif previous == "@import" and kind != "url":
            errors.append("CSS @import is not allowed")
        previous = "@import" if (kind, value) == ("at", "import") else kind
    return errors


def check_css_references(parser: DiagramParser, errors: list[str], exported: bool = False) -> None:
    # Each block on its own: a comment or string left open in one ends with it.
    for css in parser.styles + parser.css_attributes:
        # A browser decodes entities in a <style> inside <svg>, and Python does not.
        for reading in dict.fromkeys((css, htmllib.unescape(css))):
            errors.extend(e for e in css_errors(reading, exported) if e not in errors)


def canonical_controller() -> str:
    if not MOTION_TEMPLATE.is_file():
        raise RuntimeError(
            f"cannot find the canonical controller at {MOTION_TEMPLATE}; "
            "run self_check.py from its shipped location inside the skill"
        )
    parser = parsed_document(MOTION_TEMPLATE.read_text(encoding="utf-8"))
    if len(parser.scripts) != 1 or not parser.scripts[0]["closed"]:
        raise RuntimeError("template-motion.html must contain one closed controller")
    body = parser.scripts[0]["body"]
    assert isinstance(body, list)
    return normalized_controller("".join(body))


def controller_hashes(source: str) -> tuple[str, ...]:
    """Policy sources for page_guard.py: the canonical motion controller, if the page has it."""
    bodies = ("".join(map(str, s["body"])) for s in parsed_document(source).scripts if not is_source_block(s))
    return tuple(page_guard.script_hash(b) for b in bodies if normalized_controller(b) == canonical_controller())


def check_svgs(parser: DiagramParser, errors: list[str]) -> None:
    checkable = [
        svg
        for svg in parser.svgs
        if isinstance(svg["attrs"], dict)
        and str(svg["attrs"].get("aria-hidden", "")).casefold() != "true"
    ]
    if not checkable:
        errors.append("diagram file needs at least one accessible (non-aria-hidden) SVG")
    for number, svg in enumerate(checkable, 1):
        attrs = svg["attrs"]
        assert isinstance(attrs, dict)
        if attrs.get("role") != "img":
            errors.append(f"svg {number} needs role=img")
        labelled = attrs.get("aria-labelledby", "").split()
        title = svg["title"]
        desc = svg["desc"]
        assert isinstance(title, dict) and isinstance(desc, dict)
        title_attrs = title.get("attrs", {})
        desc_attrs = desc.get("attrs", {})
        assert isinstance(title_attrs, dict) and isinstance(desc_attrs, dict)
        if svg["first"] != "title":
            errors.append(f"svg {number} title must be its first child")
        if not str(title.get("text", "")).strip() or not str(desc.get("text", "")).strip():
            errors.append(f"svg {number} needs non-empty title and desc")
        title_id = title_attrs.get("id", "")
        desc_id = desc_attrs.get("id", "")
        if title_id in {"", "title"} or desc_id in {"", "desc"}:
            errors.append(f"svg {number} title/desc IDs must be diagram-prefixed, never bare")
        if labelled != [title_id, desc_id]:
            errors.append(f"svg {number} aria-labelledby must name title then desc")


SOURCE_SCRIPT_ID = "cklph-diagram-source"


def is_source_block(script: dict[str, object]) -> bool:
    """The embedded diagram source: inert JSON, exactly these two attributes."""
    attrs = script["attrs"]
    assert isinstance(attrs, dict)
    return (
        script["attr_names"] == ["type", "id"]
        and attrs.get("type") == "application/json"
        and attrs.get("id") == SOURCE_SCRIPT_ID
    )


def check_scripts(parser: DiagramParser, errors: list[str]) -> None:
    # The embedded source (references/diagram-source.md) is data the browser
    # never executes. Allow exactly one, require it to parse, and hold every
    # other <script> to the motion-controller rule below.
    sources = [s for s in parser.scripts if is_source_block(s)]
    if len(sources) > 1:
        errors.append(f"at most one embedded diagram source is allowed; found {len(sources)}")
    for script in sources:
        body = script["body"]
        assert isinstance(body, list)
        try:
            json.loads("".join(body))
        except ValueError as exc:
            errors.append(f"embedded diagram source is not valid JSON: {exc}")
    executable = [s for s in parser.scripts if not is_source_block(s)]
    if not executable:
        return
    if len(executable) > 1:
        errors.append(f"at most one script is allowed; found {len(executable)}")
    for number, script in enumerate(executable, 1):
        attrs = script["attrs"]
        attr_names = script["attr_names"]
        body = script["body"]
        assert isinstance(attrs, dict) and isinstance(attr_names, list) and isinstance(body, list)
        if not script["closed"]:
            errors.append(f"script {number} must have a closing script tag")
        if attr_names != ["data-diagram-controls"] or attrs.get("data-diagram-controls") != "":
            errors.append(f"script {number} must carry only the canonical data-diagram-controls attribute")
            continue
        try:
            if normalized_controller("".join(body)) != canonical_controller():
                errors.append(f"script {number} must exactly match the controller in template-motion.html")
        except RuntimeError as exc:
            errors.append(str(exc))


def check_motion(parser: DiagramParser, source: str, errors: list[str]) -> None:
    scripts = [x for x in parser.scripts if not is_source_block(x)]
    has_motion_markup = bool(parser.roots or parser.items or scripts)
    if not has_motion_markup:
        return
    if len(parser.roots) != 1:
        errors.append(f"expected exactly one data-motion-root; found {len(parser.roots)}")
        return
    root = parser.roots[0]
    mode = root.get("data-motion-mode", "")
    if mode not in MODES:
        errors.append(f"data-motion-mode must be one of {sorted(MODES)}; got {mode!r}")
    raw_count = root.get("data-step-count", "")
    if not ASCII_DECIMAL_RE.fullmatch(raw_count):
        count = -1
        errors.append("data-step-count must be an ASCII decimal integer")
    else:
        count = int(raw_count)
    minimum_count = 0 if mode == "none" else 1
    if count < minimum_count or count > 8:
        errors.append(f"semantic step count must be {minimum_count}..8; got {count}")

    if len(parser.items) > 12:
        errors.append(f"motion item budget is 12; found {len(parser.items)}")
    semantic_steps: list[int] = []
    for index, item in enumerate(parser.items, 1):
        raw_step = item.get("data-step", "")
        if not ASCII_DECIMAL_RE.fullmatch(raw_step):
            errors.append(f"motion item {index} has a non-ASCII-decimal data-step")
            continue
        step = int(raw_step)
        decorative = "data-motion-decorative" in item
        if not decorative:
            semantic_steps.append(step)
            if not item.get("aria-label", "").strip():
                errors.append(f"semantic motion item {index} needs a non-color aria-label")
        elif item.get("aria-hidden") != "true" or item.get("focusable") != "false":
            errors.append(f"decorative motion item {index} needs aria-hidden=true and focusable=false")
        inline = item.get("style", "").replace(" ", "").lower()
        if any(token in inline for token in ("display:none", "visibility:hidden", "opacity:0")):
            errors.append(f"motion item {index} is hidden in source; the fallback must be visible")

    expected = set(range(1, count + 1)) if count > 0 else set()
    if set(semantic_steps) != expected:
        errors.append(f"semantic steps must be contiguous 1..{count}; found {sorted(set(semantic_steps))}")
    crowded = {step: n for step, n in Counter(semantic_steps).items() if n > 2}
    if crowded:
        errors.append(f"no more than two semantic items may share a step; found {crowded}")

    if mode in {"none", "loop"} and scripts:
        errors.append(f"{mode} mode must be script-free")
    if mode in {"none", "loop"} and (parser.controls or parser.actions or parser.statuses):
        errors.append(f"{mode} mode must not expose playback controls or live status")
    controlled = mode == "step" or (mode == "reveal" and bool(scripts))
    if controlled:
        if parser.controls != 1:
            errors.append(f"controlled mode needs one in-root control group; found {parser.controls}")
        missing = ACTIONS - parser.actions
        if missing:
            errors.append(f"controlled mode is missing actions: {', '.join(sorted(missing))}")
        if not parser.statuses:
            errors.append("controlled mode needs data-motion-status")
        else:
            status = parser.statuses[0]
            if (
                status.get("role") != "status"
                or status.get("aria-live") != "polite"
                or status.get("aria-atomic") != "true"
            ):
                errors.append("motion status needs role=status, aria-live=polite, aria-atomic=true")
            if parser.statuses_in_controls:
                errors.append("motion status must sit outside data-motion-controls")
        if not scripts:
            errors.append("controlled mode needs the scoped control script")

    style_source = "".join(parser.styles)
    if scripts:
        if re.search(r"prefers-reduced-motion\s*:\s*reduce", style_source, re.IGNORECASE) is None:
            errors.append("missing reduced-motion CSS fallback (prefers-reduced-motion)")
        if re.search(r"@media\s+print\b", style_source, re.IGNORECASE) is None:
            errors.append("missing print CSS fallback (@media print)")
        if "<noscript" not in source.casefold():
            errors.append("motion file needs a <noscript> explanation of the complete static frame")


def safety_errors(source: str, parser: DiagramParser | None = None, exported: bool = False) -> list[str]:
    """The single-file safety rules alone: nothing executes, nothing loads.

    The tools run this on what they open in Chrome and again on what they write.
    ``exported`` is for the text of a standalone SVG, on its own or inline.
    """
    parser = parser or parsed_document(source)
    errors = [] if exported else encoding_errors(source)
    errors.extend(markup_errors(source))
    errors.extend(parser.unsafe)
    errors.extend(f"charset {name!r} is not utf-8" for name in parser.charsets if name.strip().casefold() != "utf-8")
    check_css_references(parser, errors, exported)
    for tag, rel, value in parser.references:
        finding = reference_error(tag, rel, value)
        if finding:
            errors.append(finding)
    check_scripts(parser, errors)
    return errors


def exported_svg_errors(document: str) -> list[str]:
    """safety_errors() for a standalone SVG file, read both as text and as XML.

    XML gives some markup a meaning it does not have in HTML: a namespace prefix
    can turn any attribute into a link and any element into a script.
    """
    text = document.removeprefix(XML_DECLARATION)
    errors = ["control character or byte order mark"] if CONTROL_RE.search(text) else []
    if DOCTYPE_RE.search(text):
        errors.append("a DOCTYPE is not allowed in an exported SVG")
    errors.extend(safety_errors(text, exported=True))
    if errors:
        return errors
    parser = DiagramParser()

    def visit(element: ET.Element) -> None:
        namespace, _, tag = element.tag.rpartition("}")
        if namespace.lstrip("{") not in {SVG_NS, XHTML_NS} or tag == "script":
            errors.append(f"<{tag}> is not allowed in an exported SVG")
        attrs = []
        for key, value in element.attrib.items():
            owner, _, name = key.rpartition("}")
            prefix = {"": "", XLINK_NS: "xlink:", XML_NS: "xml:"}.get(owner.lstrip("{"))
            if prefix is None:
                errors.append(f"attribute {name} from an unknown namespace")
            attrs.append(((prefix or "") + name, value))
        parser.handle_starttag(tag, attrs)
        parser.handle_data(element.text or "")
        for child in element:
            visit(child)
        parser.handle_endtag(tag)

    visit(ET.fromstring(document))
    errors.extend(parser.unsafe)
    check_css_references(parser, errors, exported=True)
    errors.extend(filter(None, (reference_error(*reference) for reference in parser.references)))
    return errors


def verify(path: Path) -> list[str]:
    source = read_source(path)
    parser = parsed_document(source)
    errors = safety_errors(source, parser)
    check_svgs(parser, errors)
    check_motion(parser, source, errors)
    return errors


def main() -> int:
    argument_parser = argparse.ArgumentParser(description=__doc__)
    argument_parser.add_argument("files", nargs="+", type=Path)
    args = argument_parser.parse_args()
    failed = False
    for path in args.files:
        try:
            errors = verify(path)
        except (OSError, ValueError) as exc:
            errors = [str(exc)]
        if errors:
            failed = True
            print(f"FAIL {path}")
            for error in errors:
                print(f"  - {error}")
        else:
            print(f"OK {path}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
