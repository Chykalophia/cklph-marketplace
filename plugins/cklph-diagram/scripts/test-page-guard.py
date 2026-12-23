#!/usr/bin/env python3
"""Attack self_check.py and page_guard.py, each without the help of the other.

    python3 scripts/test-page-guard.py            # all cases (needs Chrome)
    python3 scripts/test-page-guard.py --static   # the checker only

Part 1 hands hostile pages to the checker: each must be refused. Part 2 switches
the checker off and hands live ones to the tools that open a page in Chrome. A
server on 127.0.0.1 records every request, as a site and as a proxy, and a local
file stands in for a secret: the tools may reach neither. Each payload is opened
without the guard first, because one that does nothing on its own proves nothing.
"""

from __future__ import annotations

import http.server
import subprocess
import sys
import tempfile
import threading
from collections.abc import Callable
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "skills/diagram/scripts"))
import bake  # noqa: E402
import browser_check  # noqa: E402
import export  # noqa: E402
import export_svg  # noqa: E402
import page_guard  # noqa: E402
import self_check  # noqa: E402

FAILURES: list[str] = []
HITS: list[str] = []


def case(name: str, ok: bool, detail: object = "") -> None:
    print(f"{'ok  ' if ok else 'FAIL'} {name}" + ("" if ok else f"  -> {detail}"))
    if not ok:
        FAILURES.append(name)


class Recorder(http.server.BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        HITS.append(self.path)
        self.send_response(200)
        self.send_header("Content-type", "image/svg+xml")
        self.end_headers()
        self.wfile.write(b'<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"/>')

    def do_CONNECT(self) -> None:
        HITS.append(self.path)
        self.send_error(502)

    def log_message(self, *args: object) -> None:
        pass


def page(body: str = "", head: str = "", svg: str = "", lead: str = "") -> str:
    return (f'<!DOCTYPE html>\n{lead}<html lang="en"><head><meta charset="utf-8"><title>T</title>{head}</head>'
            f'<body>{body}<svg viewBox="0 0 400 200" role="img" aria-labelledby="a b" xmlns="http://www.w3.org/2000/svg">'
            f'<title id="a">T</title><desc id="b">D</desc>{svg}<rect width="400" height="200" fill="#eee"/>'
            '<text x="20" y="40" font-size="14">hello</text></svg></body></html>')


def css(rules: str) -> str:
    return page(head=f"<style>{rules}</style>", body='<p class="k">x</p>')


def payloads(W: str) -> dict[str, str]:
    """Hostile pages by name. ``W`` is the recorder's host and port."""
    U = f"http://{W}/h"
    JS = f"new Image().src='{U}'"
    return {
        'css string with escaped newline': css(f'p::before{{content:"a\\\n/*"}} p{{background:url({U})}} b::before{{content:"*/"}}'),
        'css string broken by a newline': css(f'p::before{{content:"a\n;background:url({U})}} p{{background:url({U})}}'),
        'css escaped url ident': css(f'p{{background:\\75\\72\\6c({U})}}'),
        'css escaped url with space term': css(f'p{{background:u\\72 l({U})}}'),
        'css image-set string': css(f'p{{background:image-set("{U}" 1x)}}'),
        'css -webkit-image-set': css(f'p{{background:-webkit-image-set(url("{U}") 1x)}}'),
        'css src()': css(f'p{{background:src("{U}")}}'),
        'css cross-fade': css(f'p{{background:-webkit-cross-fade(url({U}),url({U}),50%)}}'),
        'css @import string': css(f'@import "{U}";'),
        'css @import escaped': css(f'@\\69mport "{U}";'),
        'css @namespace': css(f'@namespace url({U}); p{{color:red}}'),
        'css var url': css(f':root{{--a:url({U})}} p{{background:var(--a)}}'),
        'css @property initial': css(f'@property --q{{syntax:"<image>";inherits:false;initial-value:url({U})}} p{{background:var(--q)}}'),
        'css cdo': css(f'<!-- p{{background:url({U})}} -->'),
        'css formfeed string': css(f'p::before{{content:"a\f}} p{{background:url({U})}}'),
        'css url with quotes ws': css(f'p{{background:url( \n"{U}"\n )}}'),
        'css url modifier': css(f'p{{background:url("{U}" foo)}}'),
        'css font-face src': css(f'@font-face{{font-family:Z;src:url({U})}} p{{font-family:Z}}'),
        'css data svg with remote': css(f"p{{background:url(\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg'><image href='{U}'/></svg>\")}}"),
        'css slash host': css(f'p{{background:url(//{W}/h)}}'),
        'css unclosed comment': css(f'p{{background:url({U})}} /* '),
        'css url in svg attr fill': page(svg=f'<rect width="9" height="9" fill="url({U}#a)"/>'),
        'css url in svg attr style ent': page(svg=f'<rect width="9" height="9" style="fill:&#x75;rl({U}#a)"/>'),
        'css mask attr': page(svg=f'<rect width="9" height="9" mask="url({U}#a)"/>'),
        'css cursor attr': page(svg=f'<rect width="9" height="9" clip-path="url({U}#a)"/>'),
        'svg style double entity': page(svg=f'<style>rect{{mask:&amp;#117;rl({U}#a)}}</style>'),
        'svg style comment ent': page(svg=f'<style>/&#42;*/ rect{{clip-path:url({U}#a)}} /**/</style>'),
        'svg style ent quote': page(svg=f'<style>i::before{{content:&quot;/*&quot;}} rect{{mask:url({U}#m)}} b::before{{content:"*/"}}</style>'),
        'smil values': page(svg=f'<image width="9" height="9"><animate attributeName="href" values="{U};{U}" dur="1s"/></image>'),
        'smil fill url': page(svg=f'<rect width="9" height="9"><set attributeName="fill" to="url({U}#a)"/></rect>'),
        'smil style target': page(svg=f'<rect width="9" height="9"><set attributeName="style" to="mask:url({U}#a)"/></rect>'),
        'smil ns prefix': page(svg=f'<a xmlns:q="http://www.w3.org/1999/xlink"><set attributeName="q:href" to="{U}"/></a>'),
        'smil attributeName space': page(svg=f'<image width="9" height="9"><set attributeName=" href " to="{U}"/></image>'),
        'smil handler': page(svg=f'<rect width="9" height="9"><set attributeName="onmouseover" to="{JS}"/></rect>'),
        'smil onbegin': page(svg=f'<rect width="9" height="9"><set attributeName="x" to="1" onbegin="{JS}"/></rect>'),
        'srcset no space comma': page(body=f'<img alt="" srcset="data:image/gif;base64,AA== 3x,{U} 1x">'),
        'srcset paren descr': page(body=f'<img alt="" srcset="data:image/gif,a (,) 9x, {U} 1x">'),
        'srcset only url': page(body=f'<img alt="" srcset="{U}">'),
        'srcset trailing comma': page(body=f'<img alt="" srcset="data:image/png;base64,AA==, {U} 1x">'),
        'picture source': page(body=f'<picture><source srcset="{U}"><img alt=""></picture>'),
        'img src tab scheme': page(body=f'<img alt="" src="ht&#9;tp://{W}/h">'),
        'img src backslash': page(body=f'<img alt="" src="http:\\\\{W}\\h">'),
        'img single slash scheme': page(body=f'<img alt="" src="http:/{W}/h">'),
        'img lead ctrl': page(body=f'<img alt="" src="&#1;{U}">'),
        'input image': page(body=f'<input type="image" alt="" src="{U}">'),
        'video poster': page(body=f'<video poster="{U}"></video>'),
        'body background': page(body=f'<table background="{U}"><tr><td>x</table>'),
        'feImage': page(svg=f'<filter id="f"><feImage href="{U}"/></filter><rect width="9" height="9" filter="url(#f)"/>'),
        'use remote': page(svg=f'<use href="{U}#a"/>'),
        'image xlink': page(svg=f'<image xlink:href="{U}" width="9" height="9"/>'),
        'link prefetch': page(head=f'<link rel="preload" as="image" href="{U}">'),
        'link icon': page(head=f'<link rel="icon" href="{U}">'),
        'link imagesrcset': page(head=f'<link rel="preload" as="image" imagesrcset="{U} 1x">'),
        'link two rels': page(head=f'<link rel="icon stylesheet" href="data:text/css,p{{}}">'),
        'google font lookalike': page(head=f'<link rel="stylesheet" href="https://fonts.googleapis.com@{W}/css2?a">'),
        'base tag': page(head=f'<base href="http://{W}/">',body='<img alt="" src="h">'),
        'meta refresh ent': page(head=f'<meta http-equiv="&#114;efresh" content="0;url={U}">'),
        'autofocus handler': page(body=f'<button autofocus onfocus="{JS}">x</button>'),
        'slash attr handler': page(body=f'<img/alt=""/src="x"/onerror="{JS}">'),
        'newline handler': page(body=f'<img alt="" src=x onerror\n=\n"{JS}">'),
        'upper svg script': page(svg=f'<SCRIPT>{JS}</SCRIPT>'),
        'svg script href': page(svg=f'<script href="data:text/javascript,{JS}"/>'),
        'svg script selfclose': page(svg=f'<script/>',body=f'<p title="</script><img src=x onerror={JS}>">x</p>'),
        'style selfclose': page(head=f'<style/><img src=x onerror="{JS}">'),
        'style selfclose with css': page(head=f'<style/>body{{background:url({U})}}</style>'),
        'style selfclose svg': page(svg=f'<style/>', body=f'<p title="</style><img src=x onerror=&quot;{JS}&quot;>">x</p>'),
        'title selfclose': page(body=f'<title/><!--</title><img src=x onerror="{JS}">-->'),
        'textarea': page(body=f'<textarea><p title="</textarea><img src=x onerror={JS}>"></textarea>'),
        'noscript diff': page(body=f'<noscript><p title="</noscript><img src=x onerror=&quot;{JS}&quot;>"></noscript>'),
        'template shadow': page(body=f'<div><template shadowrootmode="open"><img src="{U}"></template></div>'),
        'math annotation': page(body=f'<math><annotation-xml encoding="text/html"><img src=x onerror="{JS}"></annotation-xml></math>'),
        'foreign breakout': page(svg=f'<p><img alt="" src="{U}"></p>'),
        'object data': page(body=f'<object data="{U}"></object>'),
        'embed': page(body=f'<embed src="{U}">'),
        'frame file': page(body='<iframe src="file:///etc/hostname"></iframe>'),
        'source file': page(svg='<image href="FILE:/etc/hostname" width="9" height="9"/>'),
        'abs path': page(svg='<image href="/etc/hostname" width="9" height="9"/>'),
        'dotdot path': page(body='<img alt="" src="../../secret.png">'),
        'proc instr': page(lead=f'<?xml-stylesheet href="{U}"?>'),
        'doctype entity': page(lead=f'<!DOCTYPE a [<!ENTITY x SYSTEM "{U}">]>'),
        'cdata in svg': page(svg=f'<g><![CDATA[<x title="]]><img src=x onerror={JS}>"></g>'),
        'comment short': page(body=f'<!--><img src=x onerror="{JS}">-->'),
        'comment bang': page(body=f'<!-- a --!><img src=x onerror="{JS}"> -->'),
        'comment nested': page(body=f'<!-- <!-- --><img src=x onerror="{JS}">-->'),
        'utf7 charset': page(body='+ADw-img src=x+AD4-').replace('utf-8','utf-7'),
        'second charset': page(head='<meta charset="iso-2022-jp">'),
        'http-equiv charset': page(head='<meta http-equiv="Content-Type" content="text/html;charset=iso-2022-jp">'),
        'charset late': '<!--'+'x'*1100+'-->'+page(),
        'charset unquoted junk': page().replace('charset="utf-8"','charset="utf-8" charset="iso-2022-jp"'),
        'charset x-user': page().replace('"utf-8"','"x-user-defined"'),
        'xmlns script prefix': page(svg=f'<h:script xmlns:h="http://www.w3.org/1999/xhtml">{JS}</h:script>'),
        'xlink other prefix': page(svg=f'<g xmlns:q="http://www.w3.org/1999/xlink"><image q:href="{U}" width="9" height="9"/></g>'),
        'xml base': page(svg=f'<g xml:base="http://{W}/"><image href="h" width="9" height="9"/></g>'),
        'data html link': page(body=f'<a href="data:text/html,<script>{JS}</script>">x</a>'),
        'javascript link ent': page(body=f'<a href="java&#10;script:{JS}">x</a>'),
        'javascript link newline': page(svg=f'<a href="&#x6A;avascript:alert(1)"><text y="9">x</text></a>'),
        'ping': page(body=f'<a href="#x" ping="{U}">x</a>'),
        'form action': page(body=f'<form action="{U}"><button>x</button></form>'),
        'formaction': page(body=f'<button formaction="{U}">x</button>'),
        'nul in tag': page(body=f'<im\x00g src="{U}">'),
        'marker url attr': page(svg=f'<path d="M0 0L9 9" stroke="red" marker-end="url({U}#a)"/>'),
        'font-family url attr': page(svg=f'<text y="9" filter="url({U}#x) blur(1px)">x</text>'),
        'data-config script': page(body=f'<script type="application/json" data-diagram-source></script><script>{JS}</script>'),
        'json script bad type': page(body=f'<script type="application/json;x" data-diagram-source>{JS}</script>'),
        'script type dup': page(body=f'<script type="text/javascript" type="application/json">{JS}</script>'),
        'json script close': page(body=f'<script type="application/json" data-diagram-source>{{"a":"</script ><img src=x onerror={JS}>"}}</script>'),
        'json script escape': page(body=f'<script type="application/json" data-diagram-source>{{"a":"<!--<script>"}}</script><img alt="" src="{U}"></script>'),
        'speculationrules': page(body=f'<script type="speculationrules">{{"prefetch":[{{"urls":["{U}"]}}]}}</script>'),
        'importmap': page(body=f'<script type="importmap">{{}}</script>'),
        # The red team's payloads.
        'css comment inside strings': css(f'i::before{{content:"/*"}} p{{background:url({U})}} b::before{{content:"*/"}}'),
        'svg style entity': page(svg=f'<style>svg{{background:&#117;rl({U})}}</style>'),
        'unclosed css url': page(body=f'<p style="background:url({U}">x</p>'),
        'srcset second candidate': page(body=f'<img alt="" width="9" srcset="a/b.png 9x, {U} 1x">'),
        'smil mask': page(svg=f'<rect width="9" height="9"><set attributeName="mask" to="url({U}#m)"/></rect>'),
        'svg style entity for a bracket': page(svg=f'<style>svg{{background:url&#40;http:{W}/h)}}</style>'),
        'smil target off the list': page(svg='<text y="9">x<set attributeName="style" to="font-size:0"/></text>'),
        'smil cursor': page(svg=f'<rect width="9" height="9"><set attributeName="cursor" to="url({U}),auto"/></rect>'),
        'iso-2022-jp hides a handler': page(body=f'<img src="q" alt="\x1b$B">A\x1b(B" onerror="{JS}" title="z">').replace("utf-8", "iso-2022-jp"),
    }


# Only a tool that lifts or reads markup in the wrong place would make these live.
def hidden_svgs(W: str) -> dict[str, str]:
    evil = (f'<svg viewBox="0 0 9 9"><foreignObject><iframe src="http://{W}/h"></iframe></foreignObject>'
            f'<script>new Image().src="http://{W}/h"</script></svg>')
    return {
        "a comment": page(body=f"<!-- {evil} -->"),
        "an attribute": page(body=f"<p title='{evil}'>x</p>"),
        "a style in a comment": page(head=f"<!-- <style>svg rect {{ fill: url(http://{W}/h) }}</style> -->"),
    }


# Look like an attack and are not one.
HARMLESS = {
    "a charset in a comment": '<!-- <meta charset="iso-2022-jp"> -->' + page(),
    "an inline picture": page(body='<img alt="" src="data:image/png;base64,AA==">'),
    "a srcset of inline pictures": page(body='<img alt="" srcset="data:image/png;base64,AA== 1x, data:image/png;base64,AA== 2x">'),
    "comment marks in a string": css('p::before { content: "/* */" } p::after { content: "a\\"b" }'),
    "a url in a CSS comment": css("/* see url(x.png) */ p { color: red }"),
    "a fragment paint": page(svg='<rect width="9" height="9" fill="url(#a)" style="mask: url(\'#b\')"/>'),
    "an animated opacity": page(svg='<rect width="9" height="9"><animate attributeName="opacity" values="0;1" dur="1s"/></rect>'),
    "an embedded font": css("@font-face { font-family: Z; src: url(data:font/woff2;base64,AAAA) format('woff2') }"),
    "a relative link": page(body='<a href="other.html#part">x</a><a href="#a">y</a>'),
    "a url in prose": page(body='<p title="http://example.com url(x)">see url(x) at http://example.com</p>'),
}


def exports(html: str) -> str:
    return export_svg.export_svg_document(html, Path("page.html"))


def refusal(run: Callable[[], object]) -> str:
    """The message of the refusal, or '' when the call went through."""
    try:
        run()
    except (ValueError, RuntimeError, SystemExit) as exc:
        return str(exc)
    return ""


def checker_cases(W: str, tmp: Path) -> None:
    for name, html in payloads(W).items():
        case(f"refused: {name}", bool(self_check.safety_errors(html)))
    for name, html in HARMLESS.items():
        errors = self_check.safety_errors(html)
        case(f"accepted: {name}", not errors, errors)
    for name, html in hidden_svgs(W).items():
        out = exports(html)
        case(f"export leaves out markup in {name}", W not in out and "hello" in out, out[:300])

    f = tmp / "bytes.html"
    for name, raw in {
        "a UTF-8 byte order mark": b"\xef\xbb\xbf" + page().encode(),
        "UTF-16": page().encode("utf-16"),
        "bytes that are not UTF-8": page(body="caf\u00e9").encode("latin-1"),
    }.items():
        f.write_bytes(raw)
        for tool in ("self_check.py", "export_svg.py", "bake.py"):
            r = subprocess.run([sys.executable, str(ROOT / "skills/diagram/scripts" / tool), str(f)],
                               capture_output=True, text=True, timeout=60)
            case(f"{tool} refuses {name}", r.returncode != 0 and "UTF-8" in r.stdout + r.stderr
                 and "Traceback" not in r.stderr, r.stdout + r.stderr)


def output_cases(W: str, tmp: Path) -> None:
    """What a tool writes or opens is checked, not only what it was given."""
    real = export_svg.assert_safe_source
    export_svg.assert_safe_source = lambda html: None
    try:
        for name, html in {
            "a script": page(svg="<script>alert(1)</script>"),
            "a frame": page(svg='<foreignObject><iframe src="file:///x"></iframe></foreignObject>'),
            "a link by another prefix": page(
                svg=f'<g xmlns:q="http://www.w3.org/1999/xlink"><image q:href="http://{W}/h"/></g>'),
            "a script by another prefix": page(
                svg='<h:script xmlns:h="http://www.w3.org/1999/xhtml">alert(1)</h:script>'),
        }.items():
            case(f"export_svg refuses to write {name}", "exported SVG" in refusal(lambda h=html: exports(h)))
    finally:
        export_svg.assert_safe_source = real
    hostile = exports(page()).replace("</svg>", '<foreignObject><iframe src="file:///x"></iframe></foreignObject></svg>')
    # The refusal comes first, so it must not depend on a browser being there.
    find, browser_check.find_chrome = browser_check.find_chrome, lambda: None
    try:
        case("export refuses to open a hostile drawing",
             "safety" in refusal(lambda: export.render_png(hostile, tmp / "never.png", 1)))
    finally:
        browser_check.find_chrome = find
    engine = bake.run_engine
    bake.run_engine = lambda *a: {"total": 1, "svgs": [], "patches": [
        {"i": 0, "attrs": ["onload=alert(1) x"], "before": "", "after": ""}]}
    try:
        case("bake refuses to write what it cannot vouch for",
             "safety" in refusal(lambda: bake.bake_text(Path("page.html"), page(), "sketch")))
    finally:
        bake.run_engine = engine


LIVE = (
    "css escaped url ident", "css image-set string", "css @import string", "css font-face src", "smil mask", "feImage",
    "srcset only url", "srcset second candidate", "link prefetch", "base tag", "meta refresh ent",
    "slash attr handler", "upper svg script", "object data", "embed", "video poster",
    "iso-2022-jp hides a handler", "style selfclose with css",
)


def guard_cases(chrome: str, W: str, tmp: Path) -> None:
    """The second layer alone: every check above is switched off here."""
    def requests(run: Callable[[], object]) -> list[str]:
        HITS.clear()
        # A page that stops the tool's own script is a refusal, never a pass.
        refusal(run)
        return sorted(set(HITS))

    def unguarded(html: str, *args: str) -> None:
        f = tmp / "bare.html"
        f.write_text(html, encoding="utf-8")
        subprocess.run([chrome, "--headless=new", "--disable-gpu", "--virtual-time-budget=2000", *args, f.as_uri()],
                       capture_output=True, timeout=60)

    def shot(html: str) -> bytes:
        png = tmp / "guarded.png"
        png.unlink(missing_ok=True)
        page_guard.screenshot(chrome, html, png, width=400, height=300, scale=1, timeout=60)
        return png.read_bytes()

    hints = page(head='<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Geist">'
                      '<link rel="preconnect" href="https://hint.example">'
                      '<link rel="prerender" href="https://prerender.example/">')
    routes, proxies = page_guard.route_flags, {"https": f"http://{W}"}
    direct = f"--proxy-server=http://{W}"
    case("live without the guard: a connection hint", "hint.example:443" in requests(lambda: unguarded(hints, direct)), HITS)
    page_guard.getproxies = lambda: proxies
    got = requests(lambda: browser_check.measure(chrome, hints, 375))
    case("behind a proxy, the font host is reached and nothing else", got == ["fonts.googleapis.com:443"], got)
    page_guard.getproxies = dict
    got = requests(lambda: unguarded(payloads(W)["base tag"], *routes({})))
    case("no request with the routes alone", not got, got)
    # From here on the policy and the sandbox stand alone.
    page_guard.route_flags = lambda proxies: ()

    source = Path("page.html")
    table = payloads(W) | {
        "a frame": page(body=f'<iframe src="http://{W}/h"></iframe>'),
        "a fetch": page(body=f"<script>fetch('http://{W}/h', {{ mode: 'no-cors' }})</script>"),
        "a new window location": page(body=f"<script>location = 'http://{W}/h'</script>"),
    }
    for name in (*LIVE, "a frame", "a fetch", "a new window location"):
        html = table[name]
        case(f"live without the guard: {name}", bool(requests(lambda: unguarded(html))))
        for tool, run in {
            "browser_check": lambda: browser_check.measure(chrome, html, 375),
            "bake": lambda: bake.run_engine(source, html, "sketch", "flat", 1),
            "the PNG export": lambda: shot(html),
        }.items():
            got = requests(run)
            case(f"no request from {tool}: {name}", not got, got)
    trusted = table["a fetch"]
    got = requests(lambda: browser_check.measure(chrome, trusted, 375, page_scripts=True))
    case("no request even from a page whose scripts may run", not got, got)

    secret = tmp / "secret.html"
    secret.write_text('<body style="background:#f0f">', encoding="utf-8")
    for name, tag in {
        "a frame": '<iframe src="{}"></iframe>',
        "an object": '<object data="{}" type="text/html" width="300" height="150"></object>',
        "a frame in a drawing": '<svg width="300" height="150"><foreignObject width="300" height="150">'
                                '<iframe src="{}"></iframe></foreignObject></svg>',
    }.items():
        with_file, without = (page(body=tag.format(f.as_uri())) for f in (secret, tmp / "missing.html"))
        bare = []
        for html in (with_file, without):
            png = tmp / "bare.png"
            unguarded(html, f"--screenshot={png}", "--window-size=400,300")
            bare.append(png.read_bytes())
        case(f"{name} shows a local file without the guard", bare[0] != bare[1])
        case(f"{name} shows no local file in a PNG export", shot(with_file) == shot(without))


FORGED = """<script>
const out = JSON.stringify({ innerWidth, scrollWidth: 1, texts: [], nodes: {}, svg: [0, 0, 9, 9], faint: [] });
for (const m of [out, { out }, { key: '', out }, { key: undefined, out }]) parent.postMessage(m, '*');
</script><p style="color:#eee;background:#fff">faint</p>"""


def forgery_cases(chrome: str) -> None:
    got = browser_check.measure(chrome, page(body=FORGED), 1440, page_scripts=True)
    case("a result that the page forged is ignored", [t["s"] for t in got["faint"]] == ["faint"], got["faint"])
    got = browser_check.measure(chrome, page(body='<img name="body" alt=""><p style="color:#eee">faint</p>'), 1440)
    case("an element named body does not hide the page", "faint" in [t["s"] for t in got["faint"]], got["faint"])


def main() -> int:
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Recorder)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    host = f"127.0.0.1:{server.server_port}"
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        checker_cases(host, tmp)
        output_cases(host, tmp)
        if "--static" not in sys.argv:
            chrome = browser_check.find_chrome()
            if chrome:
                forgery_cases(chrome)
                self_check.safety_errors = lambda *args, **kwargs: []
                guard_cases(chrome, host, tmp)
            else:
                case("Chrome is available", False, "set $CHROME, or pass --static")
    print(f"\n{'all cases pass' if not FAILURES else f'{len(FAILURES)} case(s) failed'}")
    return 1 if FAILURES else 0


if __name__ == "__main__":
    sys.exit(main())
