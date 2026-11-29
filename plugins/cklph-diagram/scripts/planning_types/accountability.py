"""Accountability map: roles with their outcomes and one owner each, then who holds what."""

from __future__ import annotations

from . import base, esc, lines, text

CARD_W, CARD_H, GAP = 176, 160, 12
X0, Y0 = 28, 24
COLS = 4
OVERLOAD = 3   # a person holding this many roles or more is flagged
ROW_STEP = 28

ROLES = [
    ("visionary", "Visionary", "Alex", ["Ten-year target set", "Big client relationships", "New service lines"]),
    ("integrator", "Integrator", "Sam", ["Rocks hit each quarter", "Weekly sync runs", "Leaders agree on plan"]),
    ("sales", "Sales", "Alex", ["Pipeline at 3x target", "Proposals out in 48h", "Close rate over 30%"]),
    ("marketing", "Marketing", "Alex", ["Two leads a week", "Case study each month", "Site converts at 2%"]),
    ("delivery", "Delivery", "Jordan", ["Projects on budget", "Clients renew", "QA before launch", "Hours logged daily"]),
    ("finance", "Finance", "Sam", ["Invoices out on day 1", "Six months of runway", "Books closed in 5 days"]),
    ("people", "People", None, ["Hires start on time", "Reviews twice a year", "Roles kept current"]),
]
PEOPLE = ["Alex", "Sam", "Jordan"]


def source(brand: str, mode: str) -> dict:
    nodes = []
    for i, (rid, name, owner, outcomes) in enumerate(ROLES):
        node = {"id": rid, "label": name, "sublabel": owner or "UNOWNED",
                "x": X0 + (i % COLS) * (CARD_W + GAP), "y": Y0 + (i // COLS) * (CARD_H + 16),
                "w": CARD_W, "h": CARD_H}
        if owner is None:
            node["cue"] = {"dash": "4,3"}
            node["role"] = "focal"
        nodes.append(node)
    rows = len(PEOPLE) + (1 if any(o is None for _r, _n, o, _ in ROLES) else 0)
    strip_y = Y0 + 2 * (CARD_H + 16) + 32
    src = base("accountability", brand, mode, "Leadership accountability map",
               "Seven roles, each with three or four outcomes and one owner. People has no owner, and"
               " Alex holds three roles.", 784, strip_y + 40 + rows * ROW_STEP + 72)
    src["nodes"] = nodes
    src["data"] = {
        "roles": [{"id": r, "name": n, "owner": o, "outcomes": oc} for r, n, o, oc in ROLES],
        "people": [{"name": p} for p in PEOPLE],
        "overload_at": OVERLOAD,
        "strip_y": strip_y,
    }
    src["legend"] = [{"label": "Dashed card = no owner yet. 3+ ROLES = one person holds three or more."}]
    src["alt"] = {
        "summary": "Who owns which leadership role, what each role must produce, and where ownership is missing.",
        "reading_order": "Role cards left to right, top row first; then the list of who holds which roles.",
        "items": [
            "Visionary, Sales and Marketing are all owned by Alex, who is flagged for holding three roles.",
            "Integrator and Finance are owned by Sam; Delivery is owned by Jordan.",
            "Each role lists three or four outcomes, for example Sales: pipeline at 3x target, proposals out in 48 hours, close rate over 30%.",
            "People has no owner. Its outcomes (hires start on time, reviews twice a year, roles kept current) belong to nobody.",
        ],
        "highlighted": "The People card is highlighted and dashed because it is the gap to fill first.",
    }
    return src


def card(n: dict, role: dict) -> str:
    x, y, w, h = n["x"], n["y"], n["w"], n["h"]
    unowned = role["owner"] is None
    stroke = "var(--accent)" if unowned else "var(--muted)"
    fill = "var(--accent-tint)" if unowned else "var(--paper-2)"
    dash = ' stroke-dasharray="4,3"' if unowned else ""
    chip_w = 96
    out = [f'  <g data-node="{n["id"]}" data-owner="{esc(role["owner"] or "")}">',
           f'    <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="var(--paper)"/>',
           f'    <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" stroke="{stroke}"'
           f' stroke-width="{2 if unowned else 1.2}"{dash}/>',
           "    " + text(x + 12, y + 28, n["label"], size=16, face="sans", fill="ink", weight=600),
           f'    <rect x="{x + 12}" y="{y + 40}" width="{chip_w}" height="24" fill="var(--paper)"'
           f' stroke="var(--{"accent" if unowned else "muted"})" stroke-width="1"{dash}/>',
           "    " + text(x + 12 + chip_w // 2, y + 57, n["sublabel"], fill="ink", anchor="middle", tracking="0.04em"),
           f'    <line x1="{x + 12}" y1="{y + 76}" x2="{x + w - 12}" y2="{y + 76}" stroke="var(--rule-solid)" stroke-width="1"/>']
    for k, oc in enumerate(role["outcomes"]):
        out.append(f'    <g data-outcome="{esc(oc)}">' + text(x + 12, y + 96 + k * 18, oc, face="sans", fill="ink") + "</g>")
    out.append("  </g>")
    return "\n".join(out)


def load_strip(src: dict) -> list[str]:
    d = src["data"]
    y = d["strip_y"]
    names = {r["id"]: r["name"] for r in d["roles"]}
    held: dict[str | None, list[str]] = {}
    for r in d["roles"]:
        held.setdefault(r["owner"], []).append(r["id"])
    out = ["  " + text(X0, y, "WHO HOLDS WHAT", tracking="0.16em"),
           f'  <line x1="{X0}" y1="{y + 12}" x2="756" y2="{y + 12}" stroke="var(--rule-solid)" stroke-width="1"/>']
    order = [p["name"] for p in d["people"]] + ([None] if None in held else [])
    for k, person in enumerate(order):
        ry = y + 40 + k * ROW_STEP
        roles = held.get(person, [])
        over = person is not None and len(roles) >= d["overload_at"]
        who = person or "UNOWNED"
        mark = ' data-overload=""' if over else ""
        out.append(f'  <g data-person="{esc(who)}" data-roles="{" ".join(roles)}"{mark}>')
        out.append("    " + text(X0, ry, who, face="sans" if person else "mono", fill="ink", weight=600 if person else None))
        out.append("    " + text(X0 + 120, ry, ", ".join(names[r] for r in roles), face="sans", fill="ink"))
        if over:
            out += [f'    <rect x="{X0 + 440}" y="{ry - 16}" width="88" height="22" fill="none" stroke="var(--ink)" stroke-width="1.2"/>',
                    "    " + text(X0 + 484, ry, f'{d["overload_at"]}+ ROLES', fill="ink", anchor="middle", tracking="0.04em")]
        out.append("  </g>")
    ly = y + 40 + len(order) * ROW_STEP + 24
    out += [f'  <line x1="{X0}" y1="{ly - 16}" x2="756" y2="{ly - 16}" stroke="var(--rule)" stroke-width="1"/>',
            "  " + text(X0, ly + 4, src["legend"][0]["label"])]
    return out


def draw(src: dict) -> str:
    roles = {r["id"]: r for r in src["data"]["roles"]}
    return lines(*[card(n, roles[n["id"]]) for n in src["nodes"]], *load_strip(src))
