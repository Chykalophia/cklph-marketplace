#!/usr/bin/env python3
"""Prove verify-planning.py has teeth.

Each shipped planning example passes. Then each planted defect, made either in
the source (redrawn from it, as an author would) or in the drawing alone, must
fail with the finding named for it. A verifier that passes a broken diagram is
worse than none.

    python3 scripts/test-verify-planning.py
"""

from __future__ import annotations

import copy
import importlib.util
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

from planning_types import build_examples  # noqa: E402

_spec = importlib.util.spec_from_file_location("verify_planning", ROOT / "scripts/verify-planning.py")
vp = importlib.util.module_from_spec(_spec)
assert _spec.loader is not None
_spec.loader.exec_module(vp)

BRAND = "cklph"


def page(mod, src: dict) -> str:
    return build_examples.scaffold.page(src, "light", mod.draw(src))


def module(name: str):
    import importlib
    return importlib.import_module(f"planning_types.{name.replace('-', '_')}")


def at(items: list[dict], key: str, value) -> dict:
    return next(i for i in items if i[key] == value)


# Source defects: change the data, redraw from it.
def s_two_roots(s): at(s["data"]["pages"], "id", "privacy")["parent"] = None
def s_dangling_parent(s): at(s["data"]["pages"], "id", "seo")["parent"] = "blog"
def s_cycle(s):
    pages = s["data"]["pages"]
    at(pages, "id", "home")["parent"] = "seo"
def s_collection_of_one(s): at(s["data"]["pages"], "id", "work")["count"] = 1
def s_two_accents(s): at(s["data"]["blocks"], "id", "cta")["accent"] = True
def s_accent_on_logos(s):
    b = s["data"]["blocks"]
    at(b, "id", "hero").pop("accent")
    at(b, "id", "logos")["accent"] = True
def s_note_gap(s): at(s["data"]["blocks"], "id", "footer")["n"] = 7
def s_outcome_twice(s): at(s["data"]["roles"], "id", "finance")["outcomes"][0] = "Pipeline at 3x target"
def s_two_outcomes(s): at(s["data"]["roles"], "id", "delivery")["outcomes"] = ["Projects on budget", "Clients renew"]
def s_stranger_owner(s): at(s["data"]["roles"], "id", "sales")["owner"] = "Morgan"
def s_price_down(s): at(s["data"]["tiers"], "id", "scale")["price"] = 30000
def s_item_twice(s): at(s["data"]["tiers"], "id", "grow")["adds"].append("Basic SEO setup")
def s_out_no_reason(s): at(s["data"]["items"], "id", "hosting").pop("reason")
def s_later_no_phase(s): at(s["data"]["items"], "id", "spanish").pop("phase")


SOURCE_DEFECTS = [
    ("sitemap", "two roots", s_two_roots, "root"),
    ("sitemap", "parent that is not a page", s_dangling_parent, "parent"),
    ("sitemap", "cycle through the root", s_cycle, "root"),
    ("sitemap", "collection of one", s_collection_of_one, "collection"),
    ("wireframe", "two accent blocks", s_two_accents, "accent"),
    ("wireframe", "accent on a logo strip", s_accent_on_logos, "accent"),
    ("wireframe", "note numbers with a gap", s_note_gap, "notes"),
    ("accountability", "one outcome in two roles", s_outcome_twice, "double-owner"),
    ("accountability", "a role with two outcomes", s_two_outcomes, "outcomes"),
    ("accountability", "an owner who is not listed", s_stranger_owner, "owner"),
    ("scope-tiers", "a dearer tier to the left", s_price_down, "order"),
    ("scope-tiers", "an item in two tiers", s_item_twice, "repeat"),
    ("scope-boundary", "an out item with no reason", s_out_no_reason, "reason"),
    ("scope-boundary", "a later item with no phase", s_later_no_phase, "phase"),
]

# Drawing defects: the source is right, the drawing is not.
DRAWING_DEFECTS = [
    ("sitemap", "footer page drawn solid", lambda h: h.replace('stroke-width="1.2" stroke-dasharray="4,3"/>', 'stroke-width="1.2"/>', 1), "nav-cue"),
    ("sitemap", "collection drawn flat", lambda h: h.replace(' data-stack="work"', ' data-stack="nothing"'), "collection"),
    ("sitemap", "a page drawn twice", lambda h: h.replace('<g data-node="work"', '<g data-node="work"><rect x="0" y="0" width="1" height="1"/></g>\n  <g data-node="work"', 1), "drawn"),
    ("sitemap", "child row moved out of its card", lambda h: h.replace('<rect x="36" y="248"', '<rect x="236" y="248"', 1), "containment"),
    ("sitemap", "child listed under the wrong card", lambda h: h.replace('data-page="seo" data-parent="services"', 'data-page="seo" data-parent="industries"'), "containment"),
    ("wireframe", "badge on the wrong block", lambda h: h.replace('data-badge="2" data-for="logos"', 'data-badge="2" data-for="services"'), "badge"),
    ("wireframe", "note reworded in the drawing", lambda h: h.replace("Each needs written", "Each needs verbal"), "note"),
    ("accountability", "owner swapped in the drawing", lambda h: h.replace('data-node="sales" data-owner="Alex"', 'data-node="sales" data-owner="Sam"'), "owner"),
    ("accountability", "overload flag dropped", lambda h: h.replace(" data-overload=\"\"", ""), "overload"),
    ("accountability", "a role left off its owner's row", lambda h: h.replace('data-roles="visionary sales marketing"', 'data-roles="visionary sales"'), "load"),
    ("scope-tiers", "inherit line missing", lambda h: h.replace("Everything in Launch, plus:", "Includes:"), "inherit"),
    ("scope-tiers", "recommended mark on the wrong tier", lambda h: h.replace(' data-recommended=""', "").replace('data-node="scale" data-price="54000"', 'data-node="scale" data-price="54000" data-recommended=""'), "recommended"),
    ("scope-boundary", "later zone drawn solid", lambda h: h.replace('stroke-width="1.2" stroke-dasharray="4,3"/>', 'stroke-width="1.2"/>', 1), "zone-cue"),
    ("scope-boundary", "out item not struck", lambda h: h.replace(' data-strike=""', "", 1), "reason"),
    ("scope-boundary", "item moved into another zone", lambda h: h.replace('<rect x="44" y="96"', '<rect x="400" y="96"', 1), "placement"),
    ("scope-boundary", "an out item's reason running past its zone", lambda h: h.replace('<text x="612" y="134"', '<text x="700" y="134"', 1), "placement"),
    ("scope-boundary", "a transform inside a zone", lambda h: h.replace('<g data-item="seo">', '<g data-item="seo" transform="translate(400 0)">', 1), "transform"),
    ("scope-boundary", "count printed wrong", lambda h: h.replace(">8 ITEMS<", ">9 ITEMS<"), "count"),
]


def main() -> int:
    fails = 0
    shipped = {}
    for name in vp.TYPES:
        mod = module(name)
        src = mod.source(BRAND, "light")
        shipped[name] = (mod, src)
        found = vp.verify_html(page(mod, src))
        if found:
            fails += 1
            print(f"FAIL shipped {name} should pass: {found}")

    def expect(label: str, html: str, code: str) -> None:
        nonlocal fails
        found = vp.verify_html(html)
        if not any(f.startswith(code + ":") for f in found):
            fails += 1
            print(f"FAIL {label}: expected a {code!r} finding, got {found or 'none'}")

    for name, label, mutate, code in SOURCE_DEFECTS:
        mod, src = shipped[name]
        bad = copy.deepcopy(src)
        mutate(bad)
        expect(f"{name}: {label}", page(mod, bad), code)
    for name, label, mutate, code in DRAWING_DEFECTS:
        mod, src = shipped[name]
        html = page(mod, src)
        broken = mutate(html)
        if broken == html:
            fails += 1
            print(f"FAIL {name}: {label}: the mutation changed nothing, so it proves nothing")
            continue
        expect(f"{name}: {label}", broken, code)

    total = len(vp.TYPES) + len(SOURCE_DEFECTS) + len(DRAWING_DEFECTS)
    print(f"{total} planning verifier case(s), {fails} failing")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
