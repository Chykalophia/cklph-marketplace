#!/usr/bin/env python3
"""Prove check.py has teeth: plant one defect per case, assert where it is caught.

Each case starts from a passing proof diagram built source-first by
build-examples.py, plants exactly one defect -- in the source and redrawn, or in
the HTML alone -- and asserts that check.py fails at the expected gate with the
expected code. A baseline case asserts the unmutated fixture passes, so a
checker that fails everything cannot look like a good one.

    python3 scripts/test-check.py            # all cases (needs Chrome)
    python3 scripts/test-check.py --static   # skip the browser cases
"""

from __future__ import annotations

import copy
import importlib.util
import json
import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "skills/diagram/scripts"))
import check  # noqa: E402
import diagram_source  # noqa: E402

_spec = importlib.util.spec_from_file_location("build_examples", ROOT / "scripts/build-examples.py")
bx = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(bx)
bt = bx.brand_tokens
BRAND = "_default"  # committed, so CI has it
brand = bt.load(BRAND)
CSS = bt.to_css(brand, "light")


def build(src: dict) -> tuple[str, str]:
    """(sidecar json, html) drawn from ``src`` exactly as the harness does."""
    try:
        page = bx.render(src, "light")
    except SystemExit:
        # scaffold refuses a stub brand outright (correctly); to test that
        # check.py catches one anyway, draw with a valid brand and plant the
        # stub in the embedded source, as a hand-edited file would carry it.
        safe = copy.deepcopy(src)
        safe["brand"]["slug"] = BRAND
        page = bx.render(safe, "light").replace(diagram_source.embed_block(safe), diagram_source.embed_block(src))
    return json.dumps(src, indent=2), page


def fixture() -> dict:
    return bx.SOURCES["architecture"](BRAND, "light")


def node(src, nid):
    return next(n for n in src["nodes"] if n["id"] == nid)


def edge(src, eid):
    return next(e for e in src["edges"] if e["id"] == eid)


# --- source mutations: change the record, redraw consistently -------------- #

def through_node(src):
    # intake → crm straight along the row passes through queue and worker
    src["edges"].append({"id": "intake-crm", "from": "intake", "to": "crm",
                         "points": [[100, 112 + 60], [608, 112 + 60]]})


def diagonal(src):
    edge(src, "worker-notify")["points"] = [[452, 200], [460, 288]]


def stacked(src):
    src["edges"].append({"id": "worker-notify-2", "from": "worker", "to": "notify",
                         "points": [[484, 200], [484, 288]]})


def stub_brand(src):
    src["brand"]["slug"] = "_example-stub"


def unknown_field(src):
    src["colour"] = "#ff0000"


def overlap_nodes(src):
    node(src, "notify")["y"] = 160


def spill(src):
    node(src, "queue")["sublabel"] = "durable, seven day retention window"


def label_on_node(src):
    edge(src, "intake-queue")["label_at"] = [100, 156]


def no_alt(src):
    src["alt"]["items"] = []


def short_segment(src):
    # a corner 8px after the start: no room for the 8px corner radius
    edge(src, "crm-notify")["points"] = [[676, 200], [676, 208], [700, 208], [700, 340], [560, 340]]


def attach_collision(src):
    # a second line leaving worker's bottom 4px from the existing one
    src["edges"].append({"id": "worker-notify-b", "from": "worker", "to": "notify",
                         "points": [[488, 200], [488, 288]]})


def label_on_line(src):
    edge(src, "intake-queue")["label_at"] = [196, 156]


# --- HTML-only mutations: the drawing drifts from the record --------------- #

def relabel_svg(html):
    return html.replace(">Worker</text>", ">Processor</text>", 1)


def move_svg(html):
    return html.replace('<rect x="416" y="112"', '<rect x="420" y="112"', 2)


def drop_node_svg(html):
    return re.sub(r'  <g data-node="crm">.*?</g>\n', "", html, count=1, flags=re.S)


def extra_node_svg(html):
    return html.replace("</svg>", '  <g data-node="ghost"><rect x="600" y="300" width="80" height="40"/></g>\n</svg>', 1)


def unembed(html):
    return re.sub(r'<script type="application/json" id="cklph-diagram-source">.*?</script>\n', "", html, flags=re.S)


def stale_embed(html):
    return html.replace('"label": "Worker"', '"label": "Worker (old)"', 1)


def wrong_mode(html):
    return html.replace('data-cklph-mode="light"', 'data-cklph-mode="dark"', 1)


def bigger_sublabel_svg(html):
    # the drawing quietly uses 28px where the source budgeted 12px
    return re.sub(r'(<text [^>]*font-size=")12("[^>]*>durable, 7d</text>)', r"\g<1>28\2", html, count=1)


def label_moved_svg(html):
    # the drawn label lands on the Intake box although label_at is clear
    return re.sub(r'<text x="\d+"( y="\d+"[^>]*>POST</text>)', r'<text x="100"\1', html, count=1)


def reroute_svg(html):
    # same ends, but a straight diagonal instead of the source's bend
    return re.sub(r'(<path data-edge="crm-notify"[^>]* d=")M (\S+ \S+)[^"]* L (\S+ \S+)"', r'\1M \2 L \3"', html, count=1)


def edge_as_line_svg(html):
    return re.sub(r'<path data-edge="intake-queue"[^>]*?/>', '<line data-edge="intake-queue" x1="0" y1="0" x2="9" y2="9"/>',
                  html, count=1)


def paint_label(html, fill):
    # POST sits on bare paper, so the fill decides whether anyone can read it
    return re.sub(r'(<text [^>]*fill=")[^"]*("[^>]*>POST</text>)', rf"\g<1>{fill}\2", html, count=1)


def paper_on_paper(html):
    return paint_label(html, "var(--paper)")


def faded_label(html):
    return paint_label(html, 'var(--muted)" opacity="0.3')


def light_on_dark_node(html):
    # the node is filled with ink, and every text in it is paper
    def flip(m):
        g = re.sub(r'(<text [^>]*fill=")[^"]*"', r'\1var(--paper)"', m.group(0))
        return re.sub(r'(<rect [^>]*fill=")[^"]*"', r'\1var(--ink)"', g)
    return re.sub(r'<g data-node="worker">.*?</g>', flip, html, count=1, flags=re.S)


def paper_text_on_light_node(html):
    return re.sub(r'<g data-node="worker">.*?</g>', lambda m: re.sub(
        r'(<text [^>]*fill=")[^"]*"', r'\1var(--paper)"', m.group(0)), html, count=1, flags=re.S)


def shrink_on_phone(html):
    # the svg loses its min-width and scales down to a 375px screen
    return re.sub(r' style="min-width: \d+px"', "", html, count=1)


def page_overflow(html):
    return re.sub(r'<div class="diagram-container"', '<div class="unwrapped"', html, count=1).replace(
        "svg { width: 100%; height: auto; display: block; }",
        "svg { width: 784px; min-width: 784px; height: auto; display: block; }", 1)


CASES = [
    # name, source mutation, html mutation, expected gate, expected code, needs browser
    ("baseline passes", None, None, None, None, True),
    ("edge through a node", through_node, None, "source", "edge-through-node", False),
    ("diagonal segment", diagonal, None, "source", "diagonal", False),
    ("stacked edges", stacked, None, "source", "stacked-edges", False),
    ("stub brand", stub_brand, None, "source", "brand", False),
    ("unknown field", unknown_field, None, "source", "unknown-field", False),
    ("overlapping nodes", overlap_nodes, None, "source", "node-overlap", False),
    ("empty prose alternative", no_alt, None, "source", "alt", False),
    ("node relabelled in SVG only", None, relabel_svg, "match", "label", False),
    ("node moved in SVG only", None, move_svg, "match", "moved", False),
    ("node missing from SVG", None, drop_node_svg, "match", "missing-node", False),
    ("node drawn but not in source", None, extra_node_svg, "match", "extra-node", False),
    ("edge drawn on another route", None, reroute_svg, "match", "rerouted", False),
    ("edge drawn as something unreadable", None, edge_as_line_svg, "match", "no-path", False),
    ("source not embedded", None, unembed, "embed", "not-embedded", False),
    ("embedded copy stale", None, stale_embed, "embed", "stale", False),
    ("mode not in source", None, wrong_mode, "match", "mode", False),
    ("text painted in the paper colour", None, paper_on_paper, "browser", "contrast", True),
    ("text faded with opacity", None, faded_label, "browser", "contrast", True),
    ("light text on a light node", None, paper_text_on_light_node, "browser", "contrast", True),
    ("light text on a filled dark node passes", None, light_on_dark_node, None, None, True),
    ("text shrinks on a phone", None, shrink_on_phone, "browser", "rendered-size", True),
    ("page scrolls sideways", None, page_overflow, "browser", "page-overflow", True),
    ("text too long for its box", spill, None, "source", "text-fit", False),
    ("arrow label placed on a node", label_on_node, None, "source", "label-on-node", False),
    ("arrow label on its own line", label_on_line, None, "source", "label-on-line", False),
    ("segment too short for a corner", short_segment, None, "source", "short-segment", False),
    ("two lines share an attach point", attach_collision, None, "source", "attach-collision", False),
    ("drawn text larger than budgeted", None, bigger_sublabel_svg, "browser", "text-spill", True),
    ("drawn label lands on a node", None, label_moved_svg, "browser", "label-on-node", True),
]


WARN_CASES = [
    # name, edges to add to an empty two-node source, expected warning code
    ("lines leave a side out of order", "attach-order"),
    ("route detours far past the direct path", "detour"),
    ("route with too many bends", "bends"),
]


def warn_fixture(name: str) -> dict:
    src = copy.deepcopy(fixture())
    if name == "lines leave a side out of order":
        # two lines leave worker's bottom; the left one goes right, the right one goes left
        src["nodes"].append({"id": "left", "label": "Left", "sublabel": "a", "tag": "L",
                             "x": 32, "y": 384, "w": 136, "h": 88})
        src["edges"] += [
            {"id": "w-crm", "from": "worker", "to": "crm", "points": [[460, 200], [460, 360], [652, 360], [652, 208]]},
            {"id": "w-left", "from": "worker", "to": "left", "points": [[508, 200], [508, 344], [100, 344], [100, 376]]},
        ]
        src["canvas"]["height"] = 480
        src["legend"] = []
    elif name == "route detours far past the direct path":
        edge(src, "intake-queue")["points"] = [[168, 156], [192, 156], [192, 460], [212, 460], [212, 156], [216, 156]]
    elif name == "route with too many bends":
        edge(src, "crm-notify")["points"] = [[676, 200], [676, 240], [700, 240], [700, 280], [720, 280], [720, 340], [560, 340]]
    return src


def width_cases() -> list[str]:
    """The phone numbers come from a phone-wide page, or from nothing."""
    chrome, page = check.browser_check.find_chrome(), build(fixture())[1]
    failed = []
    for width in check.browser_check.WIDTHS:
        got = check.browser_check.measure(chrome, page, width)["innerWidth"]
        if got != width:
            failed.append(f"measured at {width}px")
        print(f"{'ok  ' if got == width else 'FAIL'} the page is measured at {width}px")
    guard = check.browser_check.page_guard
    frame = guard.FRAME
    guard.FRAME = frame.replace("{width}px", "500px")
    try:
        check.browser_check.measure(chrome, page, 375)
        failed.append("wrong width refused")
    except RuntimeError as exc:
        if "500px" not in str(exc):
            failed.append("wrong width refused")
    finally:
        guard.FRAME = frame
    print(f"{'FAIL' if 'wrong width refused' in failed else 'ok  '} a page laid out at another width is refused")
    return failed


# What the contrast probe reads as the background, one paint at a time. The text
# is the expected verdict: "bad" must be reported and "good" must not.
PAINTS = """<!doctype html><html lang="en"><body style="background:#fff;font-size:16px">
<p style="color:#767676">good grey on white</p>
<p style="color:#8a8a8a">bad grey on white</p>
<p style="background:linear-gradient(#222,#fff);color:#fff">bad white on a gradient that ends white</p>
<p style="background:linear-gradient(#222,#444);color:#fff">good white on a dark gradient</p>
<p style="background:color-mix(in srgb,#000 80%,#fff);color:#fff">good white on a dark mix</p>
<p style="background:color-mix(in srgb,#000 10%,#fff);color:#fff">bad white on a light mix</p>
<p style="background:url(data:image/gif;base64,R0lGODlhAQABAAAAACw=) #222;color:#fff">bad white on an image</p>
<svg width="600" height="160" font-size="16"><rect width="600" height="160" fill="#222"/>
<text x="10" y="30" fill="#111" stroke="#fff" stroke-width="6" paint-order="stroke">good dark on a wide outline</text>
<text x="10" y="60" fill="#111" stroke="#fff" stroke-width="1" paint-order="stroke">bad dark on a thin outline</text>
<text x="10" y="90" fill="#111" stroke="#fff" stroke-opacity=".2" stroke-width="6" paint-order="stroke">bad dark on a faint outline</text>
</svg></body></html>"""


def paint_cases() -> list[str]:
    faint = check.browser_check.measure(check.browser_check.find_chrome(), PAINTS, 1440)["faint"]
    reported = {t["s"] for t in faint}
    failed = []
    for text in re.findall(r">((?:good|bad) [^<]+)<", PAINTS):
        ok = (text[:40] in reported) == text.startswith("bad")
        print(f"{'ok  ' if ok else 'FAIL'} contrast probe: {text}")
        if not ok:
            failed.append(text)
    return failed


MOTION_PAGE = ROOT / "skills/diagram/assets/example-queue-animated.html"


def motion_cases() -> list[str]:
    """Contrast is read as a reader meets an animated page: running, from step 0."""
    page = MOTION_PAGE.read_text(encoding="utf-8")
    hidden = ".motion-ready [data-motion-item] {\n      opacity: 0;"
    late = '<text x="40" y="40" font-size="16" fill="#eeeeee">pale in step 3</text>'
    third = re.search(r'<g data-motion-item data-step="3"[^>]*>', page)
    assert hidden in page and third
    failed = []
    for name, html, want in (
        ("steps that wait at opacity 0 pass", page, False),
        ("steps that wait at opacity .12 are reported", page.replace(hidden, hidden.replace("0;", ".12;")), True),
        ("pale text that a later step brings in is reported", page.replace(third.group(0), third.group(0) + late), True),
    ):
        faint = check.browser_check.measure(check.browser_check.find_chrome(), html, 1440)["faint"]
        ok = bool(faint) == want
        print(f"{'ok  ' if ok else 'FAIL'} {name}")
        if not ok:
            failed.append(name)
    return failed


def main() -> int:
    static = "--static" in sys.argv
    failures = []
    for name, code in WARN_CASES:
        rep = diagram_source.validate(warn_fixture(name))
        warns = {f.code for f in rep.findings if f.severity == "warn"}
        ok = code in warns
        print(f"{'ok  ' if ok else 'FAIL'} warning: {name}" + ("" if ok else f"  → want warn {code}, got {sorted(warns)}"))
        if not ok:
            failures.append(name)
    with tempfile.TemporaryDirectory() as tmp:
        for name, smut, hmut, gate, code, needs_browser in CASES:
            if needs_browser and static:
                continue
            src = copy.deepcopy(fixture())
            if smut:
                smut(src)
            sidecar, page = build(src)
            if hmut:
                page = hmut(page)
            stem = Path(tmp) / re.sub(r"\W+", "-", name)
            stem.with_suffix(".json").write_text(sidecar, encoding="utf-8")
            stem.with_suffix(".html").write_text(page, encoding="utf-8")
            r = check.run(stem.with_suffix(".html"), browser=not static)
            errors = [(f["gate"], f["code"]) for f in r["findings"] if f["severity"] == "error"]
            if gate is None:
                ok = r["ok"]
                got = "pass" if ok else errors[:3]
            else:
                ok = (not r["ok"]) and (gate, code) in errors and r["gates"][gate] == "failed"
                got = errors[:3] or r["gates"]
            print(f"{'ok  ' if ok else 'FAIL'} {name}" + ("" if ok else f"  → want {gate}:{code}, got {got}"))
            if not ok:
                failures.append(name)
    if not static:
        failures += width_cases() + paint_cases() + motion_cases()
    print(f"\n{'all cases pass' if not failures else f'{len(failures)} case(s) failed'}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
