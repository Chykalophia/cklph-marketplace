"""Scope tiers: good / better / best options side by side, each adding to the last."""

from __future__ import annotations

from . import base, esc, lines, text

CARD_W, GAP, X0, Y0 = 232, 16, 28, 24
ITEM_STEP = 20

TIERS = [
    ("launch", "Launch", 18000, "6 WEEKS", ["10-page site", "One template set", "Contact and quote form",
                                            "Basic SEO setup", "Launch training"]),
    ("grow", "Grow", 32000, "10 WEEKS", ["25 pages with case studies", "Product catalog", "CRM integration",
                                         "Analytics dashboard"]),
    ("scale", "Scale", 54000, "14 WEEKS", ["Two languages", "Dealer locator", "Quote calculator",
                                           "90 days of CRO tests"]),
]
RECOMMENDED = "grow"
EXCLUDED = ["Copywriting", "Photography", "Hosting fees"]


def money(v: int) -> str:
    return f"${v:,}"


def inherit_line(prev_name: str) -> str:
    return f"Everything in {prev_name}, plus:"


def rows_of(i: int, adds: list[str]) -> int:
    return len(adds) + (1 if i else 0)


def source(brand: str, mode: str) -> dict:
    tallest = max(rows_of(i, t[4]) for i, t in enumerate(TIERS))
    card_h = 108 + tallest * ITEM_STEP + 12
    nodes = []
    for i, (tid, name, price, weeks, _adds) in enumerate(TIERS):
        node = {"id": tid, "label": name, "sublabel": money(price), "tag": weeks,
                "x": X0 + i * (CARD_W + GAP), "y": Y0, "w": CARD_W, "h": card_h}
        if tid == RECOMMENDED:
            node["role"] = "focal"
        nodes.append(node)
    src = base("scope-tiers", brand, mode, "Website build options",
               "Three options for a manufacturer website: Launch at $18,000, Grow at $32,000 (recommended)"
               " and Scale at $54,000, each adding to the one before.", 784, Y0 + card_h + 112)
    src["nodes"] = nodes
    src["data"] = {"currency": "USD",
                   "tiers": [{"id": t, "name": n, "price": p, "timeline": w, "adds": a} for t, n, p, w, a in TIERS],
                   "recommended": RECOMMENDED, "excluded": EXCLUDED}
    src["alt"] = {
        "summary": "Three website build options, each including everything in the cheaper one.",
        "reading_order": "Left to right, cheapest first; the strip below lists what no option includes.",
        "items": [
            "Launch, $18,000, 6 weeks: 10-page site, one template set, contact and quote form, basic SEO setup, launch training.",
            "Grow, $32,000, 10 weeks, recommended: everything in Launch plus 25 pages with case studies, product catalog, CRM integration, analytics dashboard.",
            "Scale, $54,000, 14 weeks: everything in Grow plus two languages, dealer locator, quote calculator, 90 days of CRO tests.",
            "No option includes copywriting, photography or hosting fees.",
        ],
        "highlighted": "Grow is marked recommended: it adds the catalog and CRM sync the sales team asked for.",
    }
    return src


def card(n: dict, tier: dict, prev: dict | None, recommended: bool) -> str:
    x, y, w, h = n["x"], n["y"], n["w"], n["h"]
    stroke = "var(--accent)" if recommended else "var(--muted)"
    fill = "var(--accent-tint)" if recommended else "var(--paper-2)"
    mark = ' data-recommended=""' if recommended else ""
    out = [f'  <g data-node="{n["id"]}" data-price="{tier["price"]}"{mark}>',
           f'    <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="var(--paper)"/>',
           f'    <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" stroke="{stroke}" stroke-width="{2 if recommended else 1.2}"/>',
           "    " + text(x + 16, y + 28, n["tag"], tracking="0.08em")]
    if recommended:
        out += [f'    <rect x="{x + w - 120}" y="{y + 12}" width="104" height="24" fill="var(--paper)" stroke="var(--accent)" stroke-width="1.2"/>',
                "    " + text(x + w - 68, y + 29, "RECOMMENDED", fill="ink", anchor="middle", tracking="0.04em")]
    out += ["    " + text(x + 16, y + 60, n["label"], size=16, face="sans", fill="ink", weight=600),
            "    " + text(x + 16, y + 84, n["sublabel"], size=16, face="sans", fill="ink"),
            f'    <line x1="{x + 16}" y1="{y + 100}" x2="{x + w - 16}" y2="{y + 100}" stroke="var(--rule-solid)" stroke-width="1"/>']
    iy = y + 124
    if prev:
        out.append(f'    <g data-inherits="{prev["id"]}">' + text(x + 16, iy, inherit_line(prev["name"]), face="sans") + "</g>")
        iy += ITEM_STEP
    for k, item in enumerate(tier["adds"]):
        out.append(f'    <g data-item="{esc(item)}">' + text(x + 16, iy + k * ITEM_STEP, f"+ {item}", face="sans", fill="ink") + "</g>")
    out.append("  </g>")
    return "\n".join(out)


def draw(src: dict) -> str:
    d = src["data"]
    tiers = {t["id"]: t for t in d["tiers"]}
    order = [t["id"] for t in d["tiers"]]
    out = []
    for n in src["nodes"]:
        i = order.index(n["id"])
        prev = tiers[order[i - 1]] if i else None
        out.append(card(n, tiers[n["id"]], prev, n["id"] == d["recommended"]))
    y = src["nodes"][0]["y"] + src["nodes"][0]["h"] + 40
    out += [f'  <line x1="{X0}" y1="{y - 16}" x2="756" y2="{y - 16}" stroke="var(--rule-solid)" stroke-width="1"/>',
            f'  <g data-excluded="{esc("|".join(d["excluded"]))}">',
            "    " + text(X0, y + 4, "NOT IN ANY OPTION", tracking="0.16em"),
            "    " + text(X0 + 176, y + 4, ", ".join(d["excluded"]), face="sans", fill="ink"),
            "  </g>",
            "  " + text(X0, y + 36, "Each option includes everything to its left. + = what it adds.")]
    return lines(*out)
