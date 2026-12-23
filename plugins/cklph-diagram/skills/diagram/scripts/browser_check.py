#!/usr/bin/env python3
"""Measure a diagram in a real headless Chrome. Standard library only.

The static linters reason about attributes; this measures what a reader gets.
At a desktop width (1440) and a phone width (375) it checks:

  rendered-size   every SVG <text> at or above the 12px floor *as rendered*
                  (computed font-size x the SVG's on-screen scale), so a diagram
                  that shrinks to fit a phone fails instead of passing on paper
  text-spill      a node's text stays inside its node box
  text-overlap    no two <text> boxes overlap
  label-on-node   a label outside any node never sits on a node box (§6 rule 6)
  text-clipped    no <text> falls outside the SVG viewport
  page-overflow   the page never scrolls sideways (a wide diagram scrolls in its
                  own container instead)
  contrast        all visible text, in the SVG and on the page, at WCAG AA
                  against the colours painted under it (4.5:1, or 3:1 when large)

The contrast check composites solid fills, opacity and gradient stops. It takes a
<pattern> as transparent, and does not see filters, masks or blend modes. Text on
an image fails, because nothing here can measure it. Text marked aria-hidden="true"
inside the SVG, or in a disabled control, is exempt: AA does not cover decoration.
An animated page is read at every step, as a reader meets it. A step that waits at
opacity 0 is read when it shows; one that waits half faded is reported.

A page that fails the safety rules (self_check.py) is not opened. page_guard.py
opens the rest, so that a mistake in those rules still loads and runs nothing.

Chrome is found via $CHROME, the macOS app path, or google-chrome / chromium on
PATH. When it cannot be found, the result is "skipped" -- never "passed".

    python3 scripts/browser_check.py diagram.html [--json]
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import page_guard  # noqa: E402
import self_check  # noqa: E402

WIDTHS = (1440, 375)
HEIGHT = 900
FLOOR_PX = 12.0
OVERLAP_PX2 = 2.0   # text boxes may touch; sharing more than 2px² of area is a collision
SPILL_PX = 0.5

PROBE = r"""
(async () => {
  // An <img name="body"> would answer for document.body.
  for (const e of Document.prototype.querySelectorAll.call(document, '[name]')) e.removeAttribute('name');
  await document.fonts.ready;
  await new Promise(r => setTimeout(r, 50));
  // Virtual time never moves a transition on, so a fade would be read at its start.
  const settle = () => { for (const a of document.getAnimations()) { try { a.finish(); } catch { a.cancel(); } } };
  const roots = [...document.querySelectorAll('[data-motion-root].motion-ready')].filter(r => !r.dataset.motionState);
  const press = (root, key) => { root.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true })); settle(); };
  // Sizes and positions belong to the complete drawing.
  for (const root of roots) press(root, 'End');
  settle();
  const box = el => { const r = el.getBoundingClientRect(); return [r.left, r.top, r.right, r.bottom]; };
  const svg = document.querySelector('svg');
  const out = { innerWidth, scrollWidth: document.documentElement.scrollWidth, texts: [], nodes: {}, svg: null, faint: [], read: 0 };
  if (svg) {
    out.svg = box(svg);
    const vb = svg.viewBox.baseVal;
    const scale = svg.getBoundingClientRect().width / ((vb && vb.width) || svg.getBoundingClientRect().width);
    for (const g of svg.querySelectorAll('[data-node]')) {
      const r = g.querySelector('rect, polygon');
      if (r) out.nodes[g.getAttribute('data-node')] = box(r);
    }
    for (const t of svg.querySelectorAll('text')) {
      if (!t.textContent.trim() || !t.getClientRects().length) continue;
      const g = t.closest('[data-node]');
      out.texts.push({
        s: t.textContent.trim().replace(/\s+/g, ' ').slice(0, 40),
        box: box(t),
        px: parseFloat(getComputedStyle(t).fontSize) * scale,
        node: g ? g.getAttribute('data-node') : null,
      });
    }
  }

  // Contrast, as a reader meets it: motion allowed, and every step a reader can stop on.
  for (const d of document.querySelectorAll('details')) d.open = true;
  const style = document.createElement('style');
  style.textContent = '*{pointer-events:all!important;transition:none!important;scroll-behavior:auto!important}';
  document.head.append(style);

  // color-mix() computes to color(srgb r g b / a), with channels from 0 to 1.
  const parse = c => { const k = c.match(/^color\(srgb ([^)]+)\)$/);
    if (k) { const v = k[1].split(/[\s/]+/).map(Number); return v.some(isNaN) ? null : [v[0] * 255, v[1] * 255, v[2] * 255, v[3] ?? 1]; }
    const m = c.match(/^rgba?\(([^)]+)\)$/); if (!m) return null;
    const v = m[1].split(',').map(Number); return v.length === 3 ? [...v, 1] : v; };
  const lum = c => { const f = v => { v /= 255; return v <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4; };
    return .2126 * f(c[0]) + .7152 * f(c[1]) + .0722 * f(c[2]); };
  const over = (top, under) => [0, 1, 2].map(i => top[i] * top[3] + under[i] * (1 - top[3])).concat(1);
  const opacity = e => { let o = 1; for (; e; e = e.parentElement) o *= +getComputedStyle(e).opacity; return o; };
  const faded = (c, by) => [c[0], c[1], c[2], c[3] * by];

  // The colours one element can paint at a point: [] for none, null when unknown.
  const paint = (e, x, y) => {
    const cs = getComputedStyle(e);
    if (cs.visibility !== 'visible') return [];
    if (!(e instanceof SVGElement) || e.tagName === 'svg') {
      const image = cs.backgroundImage, c = parse(cs.backgroundColor), by = opacity(e);
      if (e.tagName === 'IMG' || !c) return null;
      if (image === 'none') return c[3] ? [faded(c, by)] : [];
      // A CSS gradient can show any of its stops here, so each one counts.
      const stops = /url\(|image-set|element\(/.test(image) ? null : (image.match(/(?:rgba?|color)\([^()]*\)/g) || []).map(parse);
      if (!stops || !stops.length || !stops.every(Boolean) || (c[3] && c[3] < 1)) return null;
      return stops.map(v => faded(c[3] ? over(v, c) : v, by));
    }
    if (e.tagName === 'image') return null;
    if (!e.isPointInFill) return [];
    const at = new DOMPoint(x, y).matrixTransform(e.getScreenCTM().inverse());
    const stroked = cs.stroke !== 'none' && e.isPointInStroke(at);
    if (!stroked && (cs.fill === 'none' || !e.isPointInFill(at))) return [];
    const by = +(stroked ? cs.strokeOpacity : cs.fillOpacity) * opacity(e);
    const value = stroked ? cs.stroke : cs.fill;
    const ref = value.match(/^url\(["']?#([^"')]+)/);
    if (ref) {
      let g = document.getElementById(ref[1]);
      if (!g || g.tagName === 'pattern') return [];
      const href = g.getAttribute('href') || g.getAttribute('xlink:href');
      if (!g.querySelector('stop') && href) g = document.querySelector(href);
      const stops = g ? [...g.querySelectorAll('stop')] : [];
      const colours = stops.map(p => { const c = getComputedStyle(p), v = parse(c.stopColor);
        return v && faded(v, +c.stopOpacity * by); });
      return stops.length && colours.every(Boolean) ? colours : null;
    }
    const c = parse(value);
    return c ? (c[3] * by ? [faded(c, by)] : []) : null;
  };

  const measured = new Set(), worstOf = new Map();
  const readNode = n => {
    const el = n.parentElement;
    if (!n.data.trim() || el.closest('script, style, title, desc, defs, noscript, :disabled')) return;
    const inSvg = el instanceof SVGElement;
    if (inSvg && el.closest('svg [aria-hidden="true"]')) return;
    const range = document.createRange();
    range.selectNodeContents(n);
    const seen = el.getBoundingClientRect();
    if (!range.getClientRects().length || seen.width <= 1 || seen.height <= 1) return;
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility !== 'visible') return;
    // A step that is still to come is invisible until its turn. Any other opacity is read as it is.
    const waiting = el.closest('.motion-ready [data-motion-item]:not(.is-visible)');
    if (waiting && +getComputedStyle(waiting).opacity === 0) return;
    measured.add(n);
    el.scrollIntoView({ block: 'center', inline: 'center' });
    const q = range.getClientRects()[0];
    const m = inSvg ? el.getScreenCTM() : null;
    const px = parseFloat(cs.fontSize) * (m ? Math.hypot(m.a, m.b) : 1);
    const need = px >= 24 || (px >= 18.66 && +cs.fontWeight >= 700) ? 3 : 4.5;
    const own = parse(inSvg ? cs.fill : cs.color);
    const fg = own && faded(own, (inSvg ? +cs.fillOpacity : 1) * opacity(el));
    const text = el.closest('text') || el;
    // A wide opaque outline painted under the letters is the background they are read on.
    const edge = inSvg && /^stroke/.test(cs.paintOrder) && parse(cs.stroke);
    const halo = edge && edge[3] * cs.strokeOpacity * opacity(el) === 1 && parseFloat(cs.strokeWidth) >= .3 * parseFloat(cs.fontSize);
    let worst = null;
    // A text wider than the frame has points outside it, which nothing can be hit-tested at.
    for (const at of [.02, .5, .98]) {
      const x = q.left + q.width * at, y = q.top + q.height / 2;
      if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) continue;
      let under = [[255, 255, 255, 1]], known = true;
      for (const e of document.elementsFromPoint(x, y).reverse()) {
        if ((inSvg && text.contains(e)) || e.closest('text, defs')) continue;
        if (!e.contains(el) && text.compareDocumentPosition(e) & Node.DOCUMENT_POSITION_FOLLOWING) continue;
        const cols = paint(e, x, y);
        if (cols === null) { known = false; continue; }
        if (cols.length === 1 && cols[0][3] === 1) known = true;
        if (cols.length) under = [...new Map(cols.flatMap(c => under.map(u => over(c, u))).map(u => [u.map(Math.round).join(), u])).values()];
        if (under.length > 64) { under = under.slice(0, 64); known = false; }
      }
      if (halo) { under = [edge]; known = true; }
      for (const u of under) {
        const c = fg && over(fg, u), a = c && lum(c), b = lum(u);
        const ratio = fg && known ? (Math.max(a, b) + .05) / (Math.min(a, b) + .05) : 0;
        if (!worst || ratio < worst.ratio) worst = { ratio, known: !!fg && known, fg: c && c.slice(0, 3).map(Math.round), bg: u.slice(0, 3).map(Math.round) };
      }
    }
    if (!worst) worst = { ratio: 0, known: false, fg: null, bg: null };
    const before = worstOf.get(n);
    if (worst.ratio < need && !(before && before.ratio <= worst.ratio)) {
      worstOf.set(n, { s: n.data.trim().replace(/\s+/g, ' ').slice(0, 40), need, svg: inSvg, ...worst });
    }
  };
  const read = () => {
    // Listed afresh each time: the controller replaces its status text.
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), nodes = [];
    while (walker.nextNode()) nodes.push(walker.currentNode);
    nodes.forEach(readNode);
  };
  read();
  for (const root of roots) {
    press(root, 'Home');
    read();
    for (let k = 1; k < +root.dataset.stepCount; k++) { press(root, 'ArrowRight'); read(); }
    press(root, 'End');
  }
  out.faint = [...worstOf.values()];
  out.read = measured.size;
  report(out);
})().catch(e => report({ error: String(e) }));
"""

def find_chrome() -> str | None:
    for c in (os.environ.get("CHROME"),
              "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
              "/Applications/Chromium.app/Contents/MacOS/Chromium"):
        if c and Path(c).exists():
            return c
    for name in ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome"):
        found = shutil.which(name)
        if found:
            return found
    return None


ATTEMPTS, TIMEOUT_S = 2, 45


def measure(chrome: str, html: str, width: int, page_scripts: bool = False) -> dict:
    """One probe run at ``width``, in a frame of that width because Chrome opens no
    window narrower than 500px. Only the canonical motion controller runs, unless
    ``page_scripts`` says the page is one of this repository's own. An animated page
    is measured complete, and its contrast again at step 0 and at every step after
    that. Headless Chrome occasionally hangs on launch, so a timeout is retried
    once; a second failure raises RuntimeError, which check() reports as a failed
    gate -- never as a crash and never as a pass. So does a page that Chrome laid
    out at another width: its numbers describe a different screen."""
    last = ""
    for _attempt in range(ATTEMPTS):
        try:
            result, stderr = page_guard.evaluate(
                chrome, html, PROBE, width=width, height=HEIGHT, window=(max(WIDTHS), HEIGHT), timeout=TIMEOUT_S,
                allow=self_check.controller_hashes(html), page_scripts=page_scripts)
        except subprocess.TimeoutExpired:
            last = f"Chrome did not finish within {TIMEOUT_S}s"
            continue
        if result is not None:
            if "error" in result:
                raise RuntimeError(f"the probe failed: {result['error']}")
            if result["innerWidth"] != width:
                raise RuntimeError(f"asked for a {width}px page, Chrome laid it out at {result['innerWidth']}px")
            return result
        last = f"probe produced no result: {stderr.strip()[:200]}"
    raise RuntimeError(f"at {width}px after {ATTEMPTS} attempts: {last}")


def _overlap(a, b) -> float:
    w = min(a[2], b[2]) - max(a[0], b[0])
    h = min(a[3], b[3]) - max(a[1], b[1])
    return w * h if w > 0 and h > 0 else 0.0


def findings_for(m: dict, width: int, markers: frozenset = frozenset()) -> list[dict]:
    out: list[dict] = []

    def add(code, subject, message, fix=""):
        out.append({"gate": "browser", "code": code, "subject": f"{subject} @{width}px",
                    "message": message, "fix": fix, "severity": "error"})

    if m["scrollWidth"] > m["innerWidth"] + 1:
        add("page-overflow", "page", f"scrolls sideways ({m['scrollWidth']}px content in {m['innerWidth']}px)",
            "wrap the <svg> in a .diagram-container with overflow-x: auto (see the templates)")
    if m["svg"] is None:
        add("no-svg", "page", "no <svg> rendered")
        return out
    sv = m["svg"]
    texts = m["texts"]
    small = [t for t in texts if t["px"] < FLOOR_PX - 0.05]
    if small:
        worst = min(small, key=lambda t: t["px"])
        add("rendered-size", f"{len(small)} text(s)",
            f"render below {FLOOR_PX:g}px; smallest {worst['s']!r} at {worst['px']:.1f}px (A5)",
            "give the svg min-width equal to its viewBox width inside a scrolling container, "
            "rather than letting it shrink to the screen")
    if m["faint"]:
        worst = min(m["faint"], key=lambda t: t["ratio"] / t["need"])
        said = (f"{worst['ratio']:.2f}:1, needs {worst['need']:g}:1 (rgb{tuple(worst['fg'])} on rgb{tuple(worst['bg'])})"
                if worst["known"] else "cannot be measured (an image, or a paint this check cannot read)")
        add("contrast", f"{len(m['faint'])} text(s)", f"worst {worst['s']!r}: {said} (A2)",
            "use a text token of the brand on paper, paper-2 or its own tint, at full opacity")
    for t in texts:
        if t["node"] in markers:
            pass  # a marker's labels sit beside it by design (kind: "marker" in the source)
        elif t["node"] and t["node"] in m["nodes"]:
            n, b = m["nodes"][t["node"]], t["box"]
            spill = max(n[0] - b[0], b[2] - n[2], n[1] - b[1], b[3] - n[3])
            if spill > SPILL_PX:
                add("text-spill", f"node {t['node']}", f"text {t['s']!r} runs {spill:.1f}px outside its box",
                    "shorten the text, or widen the node in the source (stay on the 4px grid)")
        elif not t["node"]:
            for nid, n in m["nodes"].items():
                if _overlap(t["box"], n) > OVERLAP_PX2:
                    add("label-on-node", f"label {t['s']!r}", f"sits on node {nid} (§6 rule 6)",
                        "move the label to a free segment of its connector")
                    break
        b = t["box"]
        if b[0] < sv[0] - SPILL_PX or b[2] > sv[2] + SPILL_PX or b[1] < sv[1] - SPILL_PX or b[3] > sv[3] + SPILL_PX:
            add("text-clipped", f"text {t['s']!r}", "falls outside the SVG viewport", "grow the canvas or move it in")
    for i, a in enumerate(texts):
        for b in texts[i + 1:]:
            area = _overlap(a["box"], b["box"])
            if area > OVERLAP_PX2:
                add("text-overlap", f"{a['s']!r} / {b['s']!r}", f"overlap by {area:.0f}px²",
                    "move one of them; keep 4px or more between text boxes")
    return out


def check(path: Path) -> dict:
    chrome = find_chrome()
    if not chrome:
        return {"status": "skipped", "reason": "no Chrome/Chromium found (set $CHROME)", "findings": []}
    try:
        html = self_check.read_source(path)
    except ValueError as exc:
        unsafe = [str(exc)]
    else:
        unsafe = self_check.safety_errors(html)
    if unsafe:
        return {"status": "failed", "widths": [], "findings": [
            {"gate": "browser", "code": "unsafe", "subject": path.name, "severity": "error",
             "message": f"not opened, it fails the safety check: {'; '.join(unsafe[:3])}",
             "fix": "see self_check.py"}]}
    markers: frozenset = frozenset()
    try:
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        import diagram_source
        src = diagram_source.embedded(html)
        if isinstance(src, dict):
            markers = frozenset(n.get("id") for n in src.get("nodes", [])
                                if isinstance(n, dict) and n.get("kind") == "marker")
    except (ImportError, ValueError):
        pass
    findings: list[dict] = []
    for w in WIDTHS:
        try:
            findings += findings_for(measure(chrome, html, w), w, markers)
        except RuntimeError as exc:
            findings.append({"gate": "browser", "code": "probe-failed", "subject": f"page @{w}px",
                             "message": str(exc), "fix": "rerun; if it persists, check Chrome starts headless",
                             "severity": "error"})
    return {"status": "failed" if findings else "passed", "widths": list(WIDTHS), "findings": findings}


def main(argv: list[str]) -> int:
    as_json = "--json" in argv
    paths = [Path(a) for a in argv if a != "--json"]
    if not paths:
        print(__doc__)
        return 2
    worst = 0
    for p in paths:
        res = check(p)
        if as_json:
            print(json.dumps({"file": str(p), **res}))
        else:
            print(f"{res['status'].upper():8} {p}" + (f"  ({res.get('reason')})" if res.get("reason") else ""))
            for f in res["findings"][:12]:
                print(f"  FAIL [browser:{f['code']}] {f['subject']}: {f['message']}")
        worst = max(worst, {"passed": 0, "skipped": 3, "failed": 1}[res["status"]])
    return worst


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
