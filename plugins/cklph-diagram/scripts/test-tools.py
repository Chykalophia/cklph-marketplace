#!/usr/bin/env python3
"""Outcome tests for the authoring tools: scaffold, layout, export, and the
source features they rely on (decision nodes, steps).

Each case asserts what the tool produced or refused, not that a code path ran.

    python3 scripts/test-tools.py            # needs Chrome and ffmpeg
    python3 scripts/test-tools.py --static   # skip the Chrome/ffmpeg cases
"""

from __future__ import annotations

import contextlib
import copy
import importlib.util
import io
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "skills/diagram/scripts"
sys.path.insert(0, str(SCRIPTS))
import diagram_source as ds  # noqa: E402
import layout  # noqa: E402
import scaffold  # noqa: E402

_spec = importlib.util.spec_from_file_location("build_examples", ROOT / "scripts/build-examples.py")
bx = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(bx)

STATIC = "--static" in sys.argv
failures: list[str] = []


def case(name: str, ok: bool, detail: str = "") -> None:
    print(f"{'ok  ' if ok else 'FAIL'} {name}" + ("" if ok else f"  → {detail}"))
    if not ok:
        failures.append(name)


def run(*args: str, cwd: Path | None = None, env: dict | None = None) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, *args], capture_output=True, text=True, cwd=cwd,
                          env={"PYTHONDONTWRITEBYTECODE": "1", "PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin",
                               **(env or {})})


def fixture(mode_list=("light",)) -> dict:
    src = bx.SOURCES["architecture"]("_default", mode_list[0])
    src["brand"]["modes"] = list(mode_list)
    return src


def drawn(src: dict) -> str:
    return bx.draw(src)


# --------------------------------------------------------------------------- #
def test_scaffold(tmp: Path) -> None:
    src = fixture(("light", "dark"))
    p = tmp / f"{src['id']}.json"
    p.write_text(json.dumps(src), encoding="utf-8")
    r = run(str(SCRIPTS / "scaffold.py"), str(p))
    light, dark = tmp / f"{src['id']}.html", tmp / f"{src['id']}-dark.html"
    case("scaffold writes one page per mode", r.returncode == 0 and light.exists() and dark.exists(), r.stdout + r.stderr)
    page = light.read_text()
    case("scaffold leaves an empty drawing area between markers",
         scaffold.DRAW_START in page and scaffold.DRAW_PLACEHOLDER.strip() in page)
    case("scaffold embeds the source", ds.embedded(page) == src)
    case("scaffold sets brand and mode", 'data-cklph-mode="dark"' in dark.read_text()
         and 'data-cklph-brand="_default"' in page)

    # draw into the light page, re-run: the drawing survives and reaches the dark page
    body = drawn(src)
    a, rest = page.split(scaffold.DRAW_START, 1)
    _, z = rest.split(scaffold.DRAW_END, 1)
    light.write_text(a + scaffold.DRAW_START + body + scaffold.DRAW_END + z, encoding="utf-8")
    src["meta"]["title"] = "Lead intake pipeline v2"
    p.write_text(json.dumps(src), encoding="utf-8")
    r = run(str(SCRIPTS / "scaffold.py"), str(p))
    lt, dk = light.read_text(), dark.read_text()
    case("re-scaffold keeps the drawing", body in lt, r.stdout)
    case("re-scaffold copies the drawing into every mode", body in dk)
    case("re-scaffold picks up source edits", "Lead intake pipeline v2" in lt and ds.embedded(lt) == src)
    rep = ds.match(src, lt)
    case("a scaffolded, drawn page matches its source", not rep.errors, [f.line() for f in rep.errors][:2])

    foreign = tmp / "foreign.json"
    foreign.write_text(json.dumps({**src, "id": "foreign"}), encoding="utf-8")
    (tmp / "foreign.html").write_text("<html><body>hand-made, no markers</body></html>", encoding="utf-8")
    r = run(str(SCRIPTS / "scaffold.py"), str(foreign))
    case("scaffold refuses to overwrite a page without markers",
         r.returncode != 0 and "hand-made" in (tmp / "foreign.html").read_text(), r.stdout)

    bad = copy.deepcopy(src)
    bad["nodes"][0]["x"] = 3
    bad["edges"][0]["points"] = [[0, 0], [5, 9]]
    bp = tmp / "bad.json"
    bp.write_text(json.dumps({**bad, "id": "bad"}), encoding="utf-8")
    r = run(str(SCRIPTS / "scaffold.py"), str(bp))
    case("scaffold refuses an invalid source", r.returncode != 0 and not (tmp / "bad.html").exists(), r.stdout)

    r = run(str(SCRIPTS / "scaffold.py"), str(p), "--motion")
    case("--motion refuses a source with no steps", r.returncode != 0 and "step" in (r.stdout + r.stderr))


def test_motion(tmp: Path) -> None:
    src = fixture()
    for k, n in enumerate(src["nodes"], start=1):
        n["step"] = min(k, 5)
    p = tmp / "motion.json"
    src["id"] = "motion"
    p.write_text(json.dumps(src), encoding="utf-8")
    r = run(str(SCRIPTS / "scaffold.py"), str(p), "--motion")
    page = (tmp / "motion.html").read_text() if (tmp / "motion.html").exists() else ""
    case("--motion builds on the canonical motion controller",
         r.returncode == 0 and "data-motion-root" in page and 'data-step-count="5"' in page, r.stdout + r.stderr)
    empty = run(str(SCRIPTS / "self_check.py"), str(tmp / "motion.html"))
    case("an undrawn motion page fails the self-check (no steps drawn yet)", empty.returncode != 0)
    body = drawn(src)
    for n in src["nodes"]:
        body = body.replace(f'<g data-node="{n["id"]}">',
                            f'<g data-node="{n["id"]}" data-motion-item data-step="{n["step"]}"'
                            f' aria-label="Step {n["step"]}: {n["label"]}">', 1)
    a, rest = page.split(scaffold.DRAW_START, 1)
    _, z = rest.split(scaffold.DRAW_END, 1)
    (tmp / "motion.html").write_text(a + scaffold.DRAW_START + body + scaffold.DRAW_END + z, encoding="utf-8")
    sc = run(str(SCRIPTS / "self_check.py"), str(tmp / "motion.html"))
    case("a drawn --motion page passes the self-check", sc.returncode == 0, sc.stdout[-400:])


def test_layout() -> None:
    src = fixture()
    at = {"intake": [0, 0], "queue": [1, 0], "worker": [2, 0], "crm": [3, 0], "notify": [2, 1]}
    src["layout"] = {"origin": [32, 112], "cell": [136, 88], "gap": [56, 96]}
    for n in src["nodes"]:
        for k in "xywh":
            n.pop(k)
        n["at"] = at[n["id"]]
    for e in src["edges"]:
        e.pop("points")
        e.pop("label_at", None)
    want = {n["id"]: (n["x"], n["y"]) for n in fixture()["nodes"]}
    layout.place(src)
    got = {n["id"]: (n["x"], n["y"]) for n in src["nodes"]}
    case("place puts nodes where the hand layout had them", got == want, f"{got} vs {want}")
    notes = layout.route(src)
    rep = ds.validate(src)
    case("route gives every edge clear points", all(e.get("points") for e in src["edges"]) and not rep.errors,
         [f.line() for f in rep.errors][:3] + notes)
    straight = next(e for e in src["edges"] if e["id"] == "intake-queue")
    case("route keeps aligned neighbours straight", len(straight["points"]) == 2, straight["points"])
    case("route places labels clear of nodes", not [f for f in rep.findings if f.code.startswith("label")],
         [f.line() for f in rep.findings])

    # a node walled in on every side by others: no simple route exists
    boxed = fixture()
    boxed["nodes"] = [{"id": i, "label": i, "x": x, "y": y, "w": 60, "h": 60}
                      for i, x, y in [("a", 32, 32), ("b", 352, 352), ("w1", 132, 32), ("w2", 32, 132),
                                      ("w3", 252, 352), ("w4", 352, 252), ("w5", 132, 132), ("w6", 252, 252)]]
    boxed["edges"] = [{"id": "a-b", "from": "a", "to": "b"}]
    boxed["canvas"] = {"width": 480, "height": 480, "render_width": 480}
    notes = layout.route(boxed)
    case("route reports an edge it cannot route, and leaves it alone",
         not boxed["edges"][0].get("points") and any("by hand" in n for n in notes), notes)


    looped = fixture()
    looped["edges"][0].pop("points")
    looped["edges"].append({"id": "retry", "from": "worker", "to": "worker"})
    notes = layout.route(looped)
    case("route leaves a self-loop for the author and routes the rest",
         looped["edges"][0].get("points") and any("retry" in n and "by hand" in n for n in notes), notes)


def test_paths() -> None:
    want = [(0, 0), (40, 0), (40, 40)]
    for d in ("M0 0 H40 V40", "m0,0 l40,0 l0,40", "M 0 0 L 32 0 Q 40 0 40 8 L 40 40", "M0 0h32a8 8 0 0 1 8 8v32",
              "M0 0 L32 0 C36 0 40 4 40 8 T40 40"):
        got = ds.path_points(d)
        away = max(ds._farthest(got, want), ds._farthest(want, got))[0]
        case(f"path_points follows {d}", got[0] == (0, 0) and got[-1] == (40, 40) and away < ds.ROUTE_TOLERANCE, got)
    case("path_points finds nothing in an empty path", ds.path_points("") is None and ds.path_points("M 1 1") is None)


def test_decision_and_steps() -> None:
    src = fixture()
    src["nodes"].append({"id": "ok", "kind": "decision", "label": "Valid?", "sublabel": "schema",
                         "x": 608, "y": 296, "w": 136, "h": 88})
    codes = {f.code for f in ds.validate(src).errors}
    case("a decision node refuses a sublabel", "decision-text" in codes, codes)
    src["nodes"][-1].pop("sublabel")
    src["nodes"][-1]["label"] = "Has every required field?"
    codes = {f.code for f in ds.validate(src).errors}
    case("a decision label must fit the diamond", "text-fit" in codes, codes)

    src = fixture()
    page = bx.render(src, "light")  # the proof generator draws boxes; the diamond is drawn here
    src["nodes"].append({"id": "ok", "kind": "decision", "label": "Valid?", "x": 608, "y": 296, "w": 136, "h": 88})
    html = page.replace(
        "</svg>", '<g data-node="ok"><polygon points="676,296 744,340 676,384 608,340"/>'
        '<text x="676" y="344">Valid?</text></g>\n</svg>', 1)
    rep = ds.match(src, html)
    case("a drawn diamond matches its decision node", not rep.errors, [f.line() for f in rep.errors])

    src = fixture()
    src["nodes"][0]["step"] = 1
    html = bx.render(src, "light")
    codes = {f.code for f in ds.match(src, html).errors}
    case("a step in the source but not on the drawing fails match", "step" in codes, codes)
    html = html.replace('<g data-node="intake">', '<g data-node="intake" data-motion-item data-step="1">', 1)
    codes = {f.code for f in ds.match(src, html).errors}
    case("a drawn step matching the source passes", "step" not in codes, codes)


RUNS = "<script>document.title='ran'</script>"
# Markup that a browser runs or loads from a page the checker once read as inert.
UNSAFE = {
    "a script inside an SVG style": f"<style>{RUNS}</style>",
    "an img onerror inside an SVG style": "<style><img src=x onerror=alert(1)></style>",
    "a script inside an SVG title": f"<title>{RUNS}</title>",
    "a style after a stray end tag": f"<foreignObject><div></svg></div></foreignObject><style>{RUNS}</style>",
    "a script after an ambiguous comment": f"<!--> {RUNS} -->",
    "a script after a --!> comment end": f"<!-- --!> {RUNS} -->",
    "a script in a CDATA section": f"<![CDATA[ > {RUNS} ]]>",
    "a set that rewrites a link": '<a href="#x"><set attributeName="href" to="javascript:alert(1)"/></a>',
    "an iframe": '<iframe src="other.html"></iframe>',
    "an SVG document behind a link": '<a href="data:image/svg+xml,%3Csvg/%3E">x</a>',
    "a repeated href": '<a href="javascript:alert(1)" href="#ok">x</a>',
}


def test_safety(tmp: Path) -> None:
    clean = bx.render(fixture(), "light")
    path = tmp / "unsafe.html"

    def refused(name: str, page: str) -> None:
        assert page != clean, name
        path.write_text(page, encoding="utf-8")
        check_run = run(str(SCRIPTS / "self_check.py"), str(path))
        case(f"self_check refuses {name}", check_run.returncode == 1, check_run.stdout[-300:])
        svg = path.with_suffix(".svg")
        svg.unlink(missing_ok=True)
        for tool in (("export_svg.py", str(path)), ("export.py", str(path), "--svg")):
            r = run(str(SCRIPTS / tool[0]), *tool[1:])
            case(f"{tool[0]} refuses {name}", r.returncode != 0 and not svg.exists() and "safety" in r.stderr,
                 r.stdout + r.stderr)

    path.write_text(clean, encoding="utf-8")
    r = run(str(SCRIPTS / "self_check.py"), str(path))
    case("self_check passes the clean page", r.returncode == 0, r.stdout)
    for name, payload in UNSAFE.items():
        refused(name, clean.replace("</defs>", "</defs>" + payload, 1))
    refused("a meta refresh", clean.replace("</title>", '</title><meta http-equiv="refresh" content="0;url=x">', 1))


def test_svg_css() -> None:
    import export_svg
    css = ("<style>/* a */ :root { --muted: #444444; } .q::after { content: '}'; }"
           "@media (prefers-contrast: more) { :root { --muted: #000000; } }"
           "@media print { :root { --muted: #111111; } body { margin: 0; } }"
           "@media (prefers-reduced-motion: reduce) { *, *::before { animation: none !important; } }"
           "@keyframes dash { from { opacity: 0; } to { opacity: 1; } }</style>")
    rules = dict(export_svg.css_rules(export_svg.diagram_css_from_html(css, "r")))
    case("the exported base token is the brand's, not the high-contrast one",
         rules.get("#r") == "--muted: #444444;", rules)
    case("the high-contrast tokens stay inside their media query",
         "#r { --muted: #000000; }" in rules.get("@media (prefers-contrast: more)", ""), rules)
    case("print rules stay inside their media query, without page layout",
         rules.get("@media print") == "#r { --muted: #111111; }", rules)
    case("the reduced-motion guard reaches the exported drawing",
         "#r *" in rules.get("@media (prefers-reduced-motion: reduce)", ""), rules)
    case("keyframes are exported whole", "from { opacity: 0; }" in rules.get("@keyframes dash", ""), rules)


def test_dotted_names(tmp: Path) -> None:
    case("scaffold keeps a dotted slug", scaffold.file_for(Path("arch.v2.json"), "light", "light").name == "arch.v2.html"
         and scaffold.file_for(Path("arch.v2.json"), "dark", "light").name == "arch.v2-dark.html")
    page = bx.render(fixture(), "light")
    for name in ("dotted.html", "dotted.sketch.html"):
        (tmp / name).write_text(page, encoding="utf-8")
    (tmp / "dotted.svg").write_text("the clean export", encoding="utf-8")
    r = run(str(SCRIPTS / "export.py"), str(tmp / "dotted.sketch.html"), "--svg")
    case("exporting foo.sketch.html leaves foo.svg alone",
         r.returncode == 0 and (tmp / "dotted.svg").read_text() == "the clean export"
         and (tmp / "dotted.sketch.svg").is_file(), r.stdout + r.stderr)


def test_failed_chrome(tmp: Path) -> None:
    page = tmp / "stale.html"
    page.write_text(bx.render(fixture(), "light"), encoding="utf-8")
    old = tmp / "stale.png"
    old.write_bytes(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + (784 * 2).to_bytes(4, "big") + (480 * 2).to_bytes(4, "big"))
    before = old.read_bytes()
    chrome = tmp / "chrome-that-crashes"
    chrome.write_text("#!/bin/sh\nexit 1\n", encoding="utf-8")
    chrome.chmod(0o755)
    r = run(str(SCRIPTS / "export.py"), str(page), "--png", env={"CHROME": str(chrome)})
    case("a crashed Chrome is a failed export, not an old PNG reported as new",
         r.returncode != 0 and "wrote" not in r.stdout and old.read_bytes() == before, r.stdout + r.stderr)


def test_export(tmp: Path) -> None:
    src = fixture()
    (tmp / f"{src['id']}.json").write_text(json.dumps(src), encoding="utf-8")
    html_path = tmp / f"{src['id']}.html"
    html_path.write_text(bx.render(src, "light"), encoding="utf-8")
    r = run(str(SCRIPTS / "export.py"), str(html_path))
    svg, png = html_path.with_suffix(".svg"), html_path.with_suffix(".png")
    case("export writes SVG and PNG by default", r.returncode == 0 and svg.exists() and png.exists(), r.stdout + r.stderr)
    import export
    if png.exists():
        case("the PNG is the canvas at 2x", export.png_size(png) == (784 * 2, 480 * 2), export.png_size(png))
    r = run(str(SCRIPTS / "export.py"), str(html_path), "--gif")
    case("--gif refuses a diagram with no steps", r.returncode != 0 and "nothing to animate" in (r.stdout + r.stderr))

    if not shutil.which("ffmpeg"):
        case("ffmpeg available for GIF/MP4", False, "install ffmpeg")
        return
    stepped = bx.render(src, "light")
    for k, nid in enumerate(["intake", "queue", "worker", "crm", "notify"], start=1):
        stepped = stepped.replace(f'<g data-node="{nid}">', f'<g data-node="{nid}" data-motion-item data-step="{min(k, 4)}">', 1)
    sp = tmp / "stepped.html"
    sp.write_text(stepped, encoding="utf-8")
    r = run(str(SCRIPTS / "export.py"), str(sp), "--gif", "--mp4")
    gif, mp4 = sp.with_suffix(".gif"), sp.with_suffix(".mp4")
    case("--gif --mp4 write both", r.returncode == 0 and gif.exists() and mp4.exists(), r.stdout + r.stderr)
    if mp4.exists():
        dur = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(mp4)],
                             capture_output=True, text=True).stdout.strip()
        want = 3 * (export.HOLD_S + export.FADE_S) + export.FINAL_HOLD_S - 3 * export.FADE_S
        case("the MP4 runs one hold per step plus the final hold", abs(float(dur or 0) - want) < 0.3, f"{dur}s vs {want}s")
    if gif.exists():
        frames = len(re.findall(rb"\x21\xf9\x04", gif.read_bytes()))
        case("the GIF animates (many frames)", frames > 10, frames)


def test_fonts(tmp: Path) -> None:
    fonts = tmp / "fonts"
    (fonts / "cklph").mkdir(parents=True)
    for name in ("TheSilverEditorial-Regular.woff2", "TheSilverEditorial-Italic.woff2"):
        (fonts / "cklph" / name).write_bytes(b"wOF2" + bytes(range(256)) * 4)  # stand-in bytes
    src = bx.SOURCES["architecture"]("cklph", "light")
    src["id"] = "fonted"
    p = tmp / "fonted.json"
    p.write_text(json.dumps(src), encoding="utf-8")
    env = {"CKLPH_FONTS_DIR": str(fonts)}
    r = run(str(SCRIPTS / "scaffold.py"), str(p), env=env)
    page = (tmp / "fonted.html").read_text() if (tmp / "fonted.html").exists() else ""
    case("scaffold embeds the brand's local fonts", r.returncode == 0 and page.count("@font-face") == 2
         and "data:font/woff2;base64," in page, r.stdout + r.stderr)
    sc = run(str(SCRIPTS / "self_check.py"), str(tmp / "fonted.html"))
    case("an embedded font passes the self-check", sc.returncode == 0, sc.stdout[-300:])
    r = run(str(SCRIPTS / "export.py"), str(tmp / "fonted.html"), "--svg", env=env)
    svg = (tmp / "fonted.svg").read_text() if (tmp / "fonted.svg").exists() else ""
    # a real at-rule, not one mangled into "#…-root @font-face {…}" (which browsers ignore)
    unscoped = re.findall(r"(?<![\w-] )@font-face \{", svg)
    case("the SVG export carries the embedded fonts as real @font-face rules", len(unscoped) == 2,
         f"{len(unscoped)} unscoped of {svg.count('@font-face')}")

    empty = tmp / "nofonts"
    empty.mkdir()
    (tmp / "fonted.html").unlink()
    r = run(str(SCRIPTS / "scaffold.py"), str(p), env={"CKLPH_FONTS_DIR": str(empty)})
    page = (tmp / "fonted.html").read_text() if (tmp / "fonted.html").exists() else ""
    case("a missing font still builds, falling back, and says so",
         r.returncode == 0 and "@font-face" not in page and "not installed" in r.stderr, r.stdout + r.stderr)

    bad = page.replace("</style>", ".x { background: url(data:text/css;base64,QUFBQQ==) }</style>", 1)
    (tmp / "bad-data.html").write_text(bad, encoding="utf-8")
    sc = run(str(SCRIPTS / "self_check.py"), str(tmp / "bad-data.html"))
    case("non-font data in CSS is still rejected", sc.returncode != 0, sc.stdout[-200:])


def test_export_comments() -> None:
    """HTML allows "--" inside a comment and XML does not, and template.html has one."""
    import export_svg

    refused = []
    for page in sorted((SCRIPTS.parent / "assets").glob("template*.html")):
        try:
            export_svg.export_svg_document(page.read_text(encoding="utf-8"), page)
        except ValueError as exc:
            refused.append(f"{page.name}: {exc}")
    case("every shipped template exports to SVG", not refused, refused[:2])
    drop = export_svg.drop_xml_invalid_comments
    case("only comments that XML refuses are dropped", drop("<g><!-- a -- b --><!-- keep --></g>") == "<g><!-- keep --></g>")
    case("a comment marker inside an attribute stays", drop('<g a="<!-- x -- y -->"/>') == '<g a="<!-- x -- y -->"/>')


def test_contrast_gate_covers_every_page() -> None:
    spec = importlib.util.spec_from_file_location("verify_contrast", ROOT / "scripts/verify-contrast.py")
    vc = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(vc)
    pages = {p for d in ("gallery", "skills/diagram/assets") for p in (ROOT / d).rglob("*.html")}
    missed = sorted(str(p.relative_to(ROOT)) for p in pages - set(vc.shipped()))
    case("the contrast gate measures every page in the gallery and the assets", bool(pages) and not missed,
         f"{len(missed)} left out: {missed[:3]}")

    # Text that is large at 1440px and small on a phone needs the higher ratio there.
    seen = []

    def measure(chrome, html, width, page_scripts=False):
        seen.append(width)
        if width == 375:
            return {"read": 1, "faint": [{"s": "5/5", "ratio": 3.66, "known": True, "need": 4.5}]}
        return {"read": 1, "faint": []}

    checker = vc.browser_check
    real = checker.measure, checker.find_chrome
    checker.measure, checker.find_chrome = measure, lambda: "chrome"
    said = io.StringIO()
    try:
        with contextlib.redirect_stdout(said):
            code = vc.main([str(vc.ASSETS / "template.html")])
    finally:
        checker.measure, checker.find_chrome = real
    case("the contrast gate fails on text that is too faint only on a phone",
         code == 1 and sorted(seen) == [375, 1440] and "@375px" in said.getvalue(), f"{code} {seen} {said.getvalue()}")


def test_soft_colour() -> None:
    """One page, one soft colour: strokes and arrowheads must not keep a paler one than the text."""
    stale = [p.name for p in sorted((SCRIPTS.parent / "assets").glob("example-*.html"))
             if re.search(r"(?<!--side-stroke:)#(?:7a8399|8e98ac)\b", p.read_text(encoding="utf-8"))]
    case("the shipped examples draw soft lines in the soft colour of their text", not stale, stale[:3])


def test_scroller_keys() -> None:
    """A focused scroller keeps its arrow keys while there is something to scroll to."""
    import browser_check
    import page_guard
    import self_check

    probe = """
    const root = document.querySelector('[data-motion-root]'), box = root.querySelector('.diagram-container, .diagram-wrap');
    const press = (on, key) => {
      const e = new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true });
      on.dispatchEvent(e);
      return [e.defaultPrevented, +root.dataset.stepCurrent];
    };
    press(root, 'Home');
    report({ box: press(box, 'ArrowRight'), root: press(root, 'ArrowRight') });
    """
    chrome = browser_check.find_chrome()
    for page in ("template-motion.html", "example-queue-animated.html"):
        html = (SCRIPTS.parent / "assets" / page).read_text(encoding="utf-8")
        for width, want in ((375, {"box": [False, 0], "root": [True, 1]}), (1440, {"box": [True, 1], "root": [True, 2]})):
            got, err = page_guard.evaluate(chrome, html, probe, width=width, height=900, window=(1440, 900), timeout=60,
                                           allow=self_check.controller_hashes(html))
            case(f"arrow keys on the scroller of {page} at {width}px", got == want, f"{got} {err[-200:]}")


def main() -> int:
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        test_scaffold(tmp)
        test_motion(tmp)
        test_layout()
        test_paths()
        test_decision_and_steps()
        test_fonts(tmp)
        test_safety(tmp)
        test_svg_css()
        test_export_comments()
        test_contrast_gate_covers_every_page()
        test_soft_colour()
        test_dotted_names(tmp)
        test_failed_chrome(tmp)
        if not STATIC:
            test_export(tmp)
            test_scroller_keys()
    print(f"\n{'all cases pass' if not failures else f'{len(failures)} case(s) failed'}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
