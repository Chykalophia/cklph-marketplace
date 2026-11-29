#!/usr/bin/env python3
"""Verify the data contracts of the planning types.

check.py proves a drawing matches its source node by node. It does not know
what a sitemap, a wireframe or a scope means, so each of these drawings can
render cleanly and still say something false. This reads the embedded source
and the drawing and fails on the claims each type makes:

  sitemap         one root; every page has one existing parent and no cycle;
                  every page drawn once, a child page inside its parent's card;
                  template and nav match; the nav dash matches; a collection
                  has a count of 2 or more and is drawn stacked
  wireframe       blocks inside the frame's content box, full width, stacked
                  in declared order without overlap; at most one accent, on a
                  hero or cta; notes numbered 1..n, one badge and one note each
  accountability  3-5 outcomes per role, no outcome in two roles; each owner a
                  listed person; an unowned role is dashed and says so; every
                  person's row lists exactly the roles they own; the overload
                  flag where, and only where, they hold too many
  scope-tiers     2-4 tiers in ascending price; no item in two tiers; each tier
                  after the first inherits the one before it; one recommended
                  at most, drawn as such; printed prices match
  scope-boundary  every item drawn once, inside its own zone; out items struck
                  with their reason; later items with their phase; zone counts
                  and borders match

    python3 scripts/verify-planning.py out/sitemap-cklph-light.html ...
    python3 scripts/verify-planning.py --all          # every planning type in out/
    python3 scripts/verify-planning.py --all --out DIR

Exit: 0 clean, 1 findings, 2 usage.
"""

from __future__ import annotations

import sys
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "skills/diagram/scripts"))
import diagram_source  # noqa: E402

TYPES = ("sitemap", "wireframe", "accountability", "scope-tiers", "scope-boundary")
NAV_DASH = {"primary": None, "utility": "4,3", "hidden": "2,3"}


class El:
    def __init__(self, tag: str, attrs: dict, parent: "El | None"):
        self.tag, self.attrs, self.parent = tag, attrs, parent
        self.children: list[El] = []
        self.text = ""

    def walk(self):
        yield self
        for c in self.children:
            yield from c.walk()

    def find(self, attr: str, value: str | None = None) -> list["El"]:
        return [e for e in self.walk() if attr in e.attrs and (value is None or e.attrs[attr] == value)]

    def texts(self) -> list[str]:
        return [" ".join(e.text.split()) for e in self.walk() if e.tag == "text"]

    def first(self, tag: str) -> "El | None":
        return next((e for e in self.walk() if e.tag == tag and e is not self), None)

    def within(self, other: "El") -> bool:
        p = self.parent
        while p is not None:
            if p is other:
                return True
            p = p.parent
        return False


class Tree(HTMLParser):
    VOID = {"rect", "line", "circle", "path", "polygon", "polyline", "ellipse", "meta", "link", "stop", "use", "br", "img", "input"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.root = El("#root", {}, None)
        self.cur = self.root

    def handle_starttag(self, tag, attrs):
        el = El(tag, {k: (v if v is not None else "") for k, v in attrs}, self.cur)
        self.cur.children.append(el)
        if tag not in self.VOID:
            self.cur = el

    def handle_startendtag(self, tag, attrs):
        self.cur.children.append(El(tag, {k: (v if v is not None else "") for k, v in attrs}, self.cur))

    def handle_endtag(self, tag):
        p = self.cur
        while p is not None and p.tag != tag:
            p = p.parent
        if p is not None and p.parent is not None:
            self.cur = p.parent

    def handle_data(self, data):
        self.cur.text += data


def svg_of(html: str) -> El:
    t = Tree()
    t.feed(html)
    svg = next((e for e in t.root.walk() if e.tag == "svg"), None)
    return svg or t.root


def box(el: El | None) -> tuple[float, float, float, float] | None:
    if el is None:
        return None
    a = el.attrs
    try:
        return float(a["x"]), float(a["y"]), float(a["width"]), float(a["height"])
    except (KeyError, ValueError):
        return None


def node_rect(node: El) -> El | None:
    """The drawn box: the last of a node's leading rects (a paper underlay may come first)."""
    rects = [c for c in node.children if c.tag == "rect"]
    return rects[1] if len(rects) > 1 and "stroke" not in rects[0].attrs else (rects[0] if rects else None)


def inside(inner: tuple | None, outer: tuple | None, tol: float = 0.5) -> bool:
    if inner is None or outer is None:
        return False
    x, y, w, h = inner
    ox, oy, ow, oh = outer
    return x >= ox - tol and y >= oy - tol and x + w <= ox + ow + tol and y + h <= oy + oh + tol


def text_box(t: El) -> tuple | None:
    try:
        x, y = float(t.attrs["x"]), float(t.attrs["y"])
        size = float(t.attrs.get("font-size", 12))
    except (KeyError, ValueError):
        return None
    face = "mono" if "mono" in t.attrs.get("font-family", "") else \
        ("sans-600" if t.attrs.get("font-weight") == "600" else "sans")
    w = diagram_source.text_width(" ".join(t.text.split()), size, face)
    anchor = t.attrs.get("text-anchor", "start")
    left = x - w if anchor == "end" else (x - w / 2 if anchor == "middle" else x)
    return left, y - size, w, size


def extent(el: El) -> tuple | None:
    """The union of everything an element draws: rects, lines and estimated text boxes."""
    boxes = []
    for e in el.walk():
        if e.tag == "rect":
            boxes.append(box(e))
        elif e.tag == "line":
            try:
                xs = [float(e.attrs["x1"]), float(e.attrs["x2"])]
                ys = [float(e.attrs["y1"]), float(e.attrs["y2"])]
                boxes.append((min(xs), min(ys), max(xs) - min(xs), max(ys) - min(ys)))
            except (KeyError, ValueError):
                pass
        elif e.tag == "text":
            boxes.append(text_box(e))
    boxes = [b for b in boxes if b is not None]
    if not boxes:
        return None
    x0, y0 = min(b[0] for b in boxes), min(b[1] for b in boxes)
    x1, y1 = max(b[0] + b[2] for b in boxes), max(b[1] + b[3] for b in boxes)
    return x0, y0, x1 - x0, y1 - y0


def dash(el: El | None) -> str | None:
    return el.attrs.get("stroke-dasharray") if el is not None else None


# --------------------------------------------------------------------------- #

def check_sitemap(src: dict, svg: El, fail) -> None:
    pages = src.get("data", {}).get("pages", [])
    ids = {p["id"]: p for p in pages}
    roots = [p for p in pages if p.get("parent") is None]
    if len(roots) != 1:
        fail("root", f"{len(roots)} pages have no parent; a sitemap has exactly one root")
    for p in pages:
        seen, cur = set(), p
        while cur.get("parent") is not None:
            if cur["parent"] not in ids:
                fail("parent", f"page {p['id']} names parent {cur['parent']!r}, which is not a page")
                break
            if cur["id"] in seen:
                fail("cycle", f"page {p['id']} is its own ancestor")
                break
            seen.add(cur["id"])
            cur = ids[cur["parent"]]
    nodes = {e.attrs["data-node"]: e for e in svg.find("data-node")}
    rows = svg.find("data-page")
    edges = {(e["from"], e["to"]) for e in src.get("edges", [])}
    for p in pages:
        drawn = ([nodes[p["id"]]] if p["id"] in nodes else []) + [r for r in rows if r.attrs["data-page"] == p["id"]]
        if len(drawn) != 1:
            fail("drawn", f"page {p['id']} is drawn {len(drawn)} times; draw it once")
            continue
        el = drawn[0]
        if el.attrs.get("data-template") != p["template"] or el.attrs.get("data-nav") != p["nav"]:
            fail("attrs", f"page {p['id']}: drawn template/nav {el.attrs.get('data-template')}/{el.attrs.get('data-nav')}"
                          f" but the source says {p['template']}/{p['nav']}")
        if not any(t.startswith(p["template"]) for t in el.texts()):
            fail("template", f"page {p['id']}: template {p['template']} is not printed")
        if dash(node_rect(el)) != NAV_DASH.get(p["nav"]):
            fail("nav-cue", f"page {p['id']} is {p['nav']} but its border dash is {dash(node_rect(el))!r}")
        parent = p.get("parent")
        if el.attrs.get("data-page") is not None:
            if el.attrs.get("data-parent") != parent or parent not in nodes or not el.within(nodes[parent]) \
                    or not inside(extent(el), box(node_rect(nodes[parent]))):
                fail("containment", f"page {p['id']} is listed outside its parent {parent}'s card")
        elif parent is not None and (parent, p["id"]) not in edges:
            fail("edge", f"page {p['id']} has no edge from its parent {parent}")
        count = p.get("count")
        if count is not None:
            stacks = [e for e in svg.find("data-stack", p["id"])]
            if count < 2:
                fail("collection", f"page {p['id']} is a collection of {count}; a collection holds 2 or more")
            elif len(stacks) < 2 or not any(t.endswith(f"x{count}") for t in el.texts()):
                fail("collection", f"page {p['id']} is a collection of {count} but is not drawn stacked with its count")
        elif svg.find("data-stack", p["id"]):
            fail("collection", f"page {p['id']} is drawn stacked but the source gives it no count")


def check_wireframe(src: dict, svg: El, fail) -> None:
    d = src.get("data", {})
    frame, blocks = d.get("frame", {}), d.get("blocks", [])
    nodes = {e.attrs["data-node"]: e for e in svg.find("data-node")}
    cx, cw = frame.get("content_x"), frame.get("content_w")
    top, bottom = frame.get("y", 0), frame.get("y", 0) + frame.get("h", 0)
    prev_end = None
    for b in blocks:
        el = nodes.get(b["id"])
        r = box(node_rect(el)) if el else None
        if r is None:
            fail("drawn", f"block {b['id']} is not drawn")
            continue
        if el.attrs.get("data-kind") != b["kind"]:
            fail("kind", f"block {b['id']} is drawn as {el.attrs.get('data-kind')!r}, source says {b['kind']!r}")
        x, y, w, h = r
        if abs(x - cx) > 1 or abs(w - cw) > 1:
            fail("width", f"block {b['id']} spans x {x:g}-{x + w:g}; blocks fill the content width {cx}-{cx + cw}")
        if y < top or y + h > bottom:
            fail("frame", f"block {b['id']} leaves the frame")
        if prev_end is not None and y < prev_end:
            fail("order", f"block {b['id']} starts at y {y:g}, above the end of the block before it ({prev_end:g})")
        prev_end = y + h
    accents = svg.find("data-accent")
    want = [b["id"] for b in blocks if b.get("accent")]
    if len(accents) > 1 or len(want) > 1:
        fail("accent", f"{max(len(accents), len(want))} accent marks; a wireframe has one goal")
    for a in accents:
        owner = next((nid for nid, el in nodes.items() if a.within(el)), None)
        kind = next((b["kind"] for b in blocks if b["id"] == owner), None)
        if kind not in ("hero", "cta") or owner not in want:
            fail("accent", f"the accent sits in {owner!r} ({kind}); it belongs on the declared hero or cta button")
    if want and not accents:
        fail("accent", f"block {want[0]} is declared the accent but nothing in it is drawn as one")
    numbered = [b for b in blocks if b.get("note")]
    if [b.get("n") for b in numbered] != list(range(1, len(numbered) + 1)):
        fail("notes", f"notes are numbered {[b.get('n') for b in numbered]}; number them 1..{len(numbered)} top to bottom")
    for b in numbered:
        badges = svg.find("data-badge", str(b.get("n")))
        notes = svg.find("data-annotation", str(b.get("n")))
        if len(badges) != 1 or badges[0].attrs.get("data-for") != b["id"]:
            fail("badge", f"note {b.get('n')} needs one badge on block {b['id']}")
        if nodes.get(b["id"]) is not None and nodes[b["id"]].attrs.get("data-note") != str(b.get("n")):
            fail("badge", f"block {b['id']} does not carry note number {b.get('n')}")
        if len(notes) != 1 or " ".join(" ".join(notes[0].texts()).split()) != " ".join(b["note"].split()):
            fail("note", f"note {b.get('n')} is not printed once, word for word")
    extra = {e.attrs["data-badge"] for e in svg.find("data-badge")} - {str(b.get("n")) for b in numbered}
    if extra:
        fail("badge", f"badge(s) {sorted(extra)} point at no note")


def check_accountability(src: dict, svg: El, fail) -> None:
    d = src.get("data", {})
    roles, people = d.get("roles", []), {p["name"] for p in d.get("people", [])}
    nodes = {e.attrs["data-node"]: e for e in svg.find("data-node")}
    seen: dict[str, str] = {}
    held: dict[str | None, set[str]] = {}
    for r in roles:
        oc = r.get("outcomes", [])
        if not 3 <= len(oc) <= 5:
            fail("outcomes", f"role {r['id']} has {len(oc)} outcomes; a role has 3 to 5")
        for o in oc:
            if o in seen:
                fail("double-owner", f"outcome {o!r} sits in both {seen[o]} and {r['id']}; one owner per outcome")
            seen[o] = r["id"]
        owner = r.get("owner")
        if owner is not None and owner not in people:
            fail("owner", f"role {r['id']} is owned by {owner!r}, who is not in the people list")
        held.setdefault(owner, set()).add(r["id"])
        el = nodes.get(r["id"])
        if el is None:
            fail("drawn", f"role {r['id']} is not drawn")
            continue
        if el.attrs.get("data-owner", "") != (owner or ""):
            fail("owner", f"role {r['id']} is drawn owned by {el.attrs.get('data-owner')!r}, source says {owner!r}")
        unowned_cue = dash(node_rect(el)) is not None and "UNOWNED" in el.texts()
        if (owner is None) != unowned_cue:
            fail("unowned-cue", f"role {r['id']}: {'no owner but not drawn dashed and UNOWNED' if owner is None else 'owned but drawn as unowned'}")
        drawn_oc = {e.attrs["data-outcome"] for e in el.find("data-outcome")}
        if drawn_oc != set(oc):
            fail("outcomes", f"role {r['id']} draws outcomes {sorted(drawn_oc)}, source has {sorted(oc)}")
    limit = d.get("overload_at", 3)
    rows = {e.attrs["data-person"]: e for e in svg.find("data-person")}
    for person in sorted(people) + ([None] if None in held else []):
        key = person or "UNOWNED"
        row = rows.get(key)
        if row is None:
            fail("load", f"{key} has no row in the who-holds-what list")
            continue
        got = set(row.attrs.get("data-roles", "").split())
        if got != held.get(person, set()):
            fail("load", f"{key}'s row lists {sorted(got)}, but they hold {sorted(held.get(person, set()))}")
        over = person is not None and len(held.get(person, set())) >= limit
        if over != ("data-overload" in row.attrs):
            fail("overload", f"{key} holds {len(held.get(person, set()))} roles; the {limit}+ flag is {'missing' if over else 'wrong'}")
    for key in set(rows) - {p for p in people} - ({"UNOWNED"} if None in held else set()):
        fail("load", f"row {key!r} is not a listed person")


def check_scope_tiers(src: dict, svg: El, fail) -> None:
    d = src.get("data", {})
    tiers = d.get("tiers", [])
    nodes = {e.attrs["data-node"]: e for e in svg.find("data-node")}
    if not 2 <= len(tiers) <= 4:
        fail("count", f"{len(tiers)} tiers; show 2 to 4")
    prices = [t["price"] for t in tiers]
    if prices != sorted(prices) or len(set(prices)) != len(prices):
        fail("order", f"prices {prices} are not strictly ascending left to right")
    where: dict[str, str] = {}
    for t in tiers:
        for item in t.get("adds", []):
            if item in where:
                fail("repeat", f"{item!r} is in both {where[item]} and {t['id']}; a later tier inherits it")
            where[item] = t["id"]
    rec = d.get("recommended")
    if rec is not None and rec not in {t["id"] for t in tiers}:
        fail("recommended", f"recommended tier {rec!r} does not exist")
    marked = [nid for nid, el in nodes.items() if "data-recommended" in el.attrs]
    if marked != ([rec] if rec else []):
        fail("recommended", f"drawn recommended {marked}, source says {rec!r}")
    for i, t in enumerate(tiers):
        el = nodes.get(t["id"])
        if el is None:
            fail("drawn", f"tier {t['id']} is not drawn")
            continue
        if el.attrs.get("data-price") != str(t["price"]) or f"${t['price']:,}" not in el.texts():
            fail("price", f"tier {t['id']} does not print its price ${t['price']:,}")
        if (t["id"] == rec) != ("RECOMMENDED" in el.texts()):
            fail("recommended", f"tier {t['id']}: the RECOMMENDED tag does not match the source")
        inherits = el.find("data-inherits")
        if i == 0 and inherits:
            fail("inherit", f"tier {t['id']} is first and inherits nothing")
        if i > 0:
            prev = tiers[i - 1]
            line = f"Everything in {prev['name']}, plus:"
            if len(inherits) != 1 or inherits[0].attrs["data-inherits"] != prev["id"] or line not in el.texts():
                fail("inherit", f"tier {t['id']} must open with {line!r}")
        drawn = {e.attrs["data-item"] for e in el.find("data-item")}
        if drawn != set(t.get("adds", [])):
            fail("items", f"tier {t['id']} draws {sorted(drawn)}, source adds {sorted(t.get('adds', []))}")


def check_scope_boundary(src: dict, svg: El, fail) -> None:
    items = src.get("data", {}).get("items", [])
    zones = {e.attrs["data-node"]: e for e in svg.find("data-zone")}
    for z, want in (("in", ("solid",)), ("later", ("dashed",)), ("out", ("none",))):
        el = zones.get(z)
        if el is None:
            fail("zone", f"zone {z} is not drawn")
            continue
        r = node_rect(el)
        got = "none" if r is not None and r.attrs.get("stroke") == "none" else ("dashed" if dash(r) else "solid")
        if got not in want:
            fail("zone-cue", f"zone {z} border is {got}; it should be {want[0]}")
        n = sum(1 for it in items if it.get("zone") == z)
        if f"{n} ITEMS" not in el.texts():
            fail("count", f"zone {z} holds {n} items but does not print {n} ITEMS")
    for it in items:
        z = it.get("zone")
        if z not in ("in", "later", "out"):
            fail("zone", f"item {it['id']} has zone {z!r}; use in, later or out")
            continue
        drawn = svg.find("data-item", it["id"])
        if len(drawn) != 1 or z not in zones or not drawn[0].within(zones[z]) \
                or not inside(extent(drawn[0]), box(node_rect(zones[z]))):
            fail("placement", f"item {it['id']} is not drawn once inside the {z} zone")
            continue
        el = drawn[0]
        if z == "out":
            if not it.get("reason"):
                fail("reason", f"out item {it['id']} has no reason; say why it is out")
            elif it["reason"] not in el.texts() or not el.find("data-strike"):
                fail("reason", f"out item {it['id']} must be struck through with its reason printed")
        if z == "later":
            if not it.get("phase"):
                fail("phase", f"later item {it['id']} has no phase; say when it comes")
            elif el.attrs.get("data-phase") != it["phase"] or it["phase"] not in el.texts():
                fail("phase", f"later item {it['id']} does not print its phase {it['phase']}")


CHECKS = {"sitemap": check_sitemap, "wireframe": check_wireframe, "accountability": check_accountability,
          "scope-tiers": check_scope_tiers, "scope-boundary": check_scope_boundary}


def verify_html(html: str) -> list[str]:
    src = diagram_source.embedded(html)
    if not isinstance(src, dict) or src.get("type") not in CHECKS:
        return [f"no embedded source of a planning type ({', '.join(TYPES)})"]
    found: list[str] = []
    svg = svg_of(html)
    ids = [e.attrs["data-node"] for e in svg.find("data-node")]
    for dup in sorted({i for i in ids if ids.count(i) > 1}):
        found.append(f"drawn: node {dup} is drawn {ids.count(dup)} times; draw each node once")
    # Containment is measured in one coordinate space, so a transform would make it lie.
    for e in svg.find("transform"):
        if any(e is n or e.within(n) for n in svg.find("data-node")):
            found.append(f"transform: a transform inside node drawings ({e.attrs['transform']!r}); place shapes by x and y")
            break
    CHECKS[src["type"]](src, svg, lambda code, msg: found.append(f"{code}: {msg}"))
    return found


def main(argv: list[str]) -> int:
    out_dir = ROOT / "out"
    if "--out" in argv:
        i = argv.index("--out")
        if i + 1 >= len(argv):
            print("--out needs a directory")
            return 2
        out_dir = Path(argv[i + 1])
        argv = argv[:i] + argv[i + 2:]
    if "--all" in argv:
        files = sorted(p for t in TYPES for p in out_dir.glob(f"{t}-*.html"))
        if not files:
            print(f"FAIL --all found no planning examples in {out_dir}; run build-planning-examples.py first")
            return 1
    else:
        files = [Path(a) for a in argv if not a.startswith("--")]
    if not files:
        print(__doc__)
        return 2
    bad = 0
    for f in files:
        found = verify_html(f.read_text(encoding="utf-8"))
        for msg in found:
            print(f"FAIL {f.name} {msg}")
        bad += bool(found)
    print(f"{len(files)} planning diagram(s), {bad} failing")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
