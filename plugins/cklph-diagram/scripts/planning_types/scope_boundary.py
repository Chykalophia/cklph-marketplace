"""Scope boundary: what is in, what moves to a later phase, and what is out and why."""

from __future__ import annotations

from . import base, esc, lines, text

Y0, HEAD_H = 24, 72
ZONES = [
    # id, label, x, w, border dash (None = solid, "" = no border)
    ("in", "In scope", 28, 344, None),
    ("later", "Later", 388, 176, "4,3"),
    ("out", "Out of scope", 580, 176, ""),
]
ITEMS = [
    ("sitemap", "Sitemap and wireframes", "in", None, None),
    ("design-system", "Design system", "in", None, None),
    ("templates", "12 page templates", "in", None, None),
    ("quote-form", "Quote form with CRM sync", "in", None, None),
    ("seo", "On-page SEO", "in", None, None),
    ("a11y", "Accessibility to WCAG AA", "in", None, None),
    ("analytics", "Analytics setup", "in", None, None),
    ("training", "Launch and training", "in", None, None),
    ("catalog", "Product catalog", "later", None, "PHASE 2"),
    ("dealers", "Dealer locator", "later", None, "PHASE 2"),
    ("spanish", "Spanish site", "later", None, "PHASE 3"),
    ("copy", "Copywriting", "out", "Client's agency writes it", None),
    ("photos", "Photography", "out", "Existing photo library", None),
    ("hosting", "Hosting", "out", "Client IT hosts the site", None),
]
STEP = {"in": 40, "later": 56, "out": 56}


def source(brand: str, mode: str) -> dict:
    counts = {z[0]: sum(1 for it in ITEMS if it[2] == z[0]) for z in ZONES}
    zone_h = HEAD_H + max(counts[z] * STEP[z] for z in counts) + 8
    nodes = []
    for zid, label, x, w, dash in ZONES:
        node = {"id": zid, "label": label, "tag": f"{counts[zid]} ITEMS", "x": x, "y": Y0, "w": w, "h": zone_h}
        if dash:
            node["cue"] = {"dash": dash}
        if zid == "in":
            node["role"] = "focal"
        nodes.append(node)
    src = base("scope-boundary", brand, mode, "Website project scope",
               "Eight deliverables are in scope, three move to later phases, and three are out of scope,"
               " each with the reason.", 784, Y0 + zone_h + 88)
    src["nodes"] = nodes
    src["data"] = {"items": [{"id": i, "label": l, "zone": z, **({"reason": r} if r else {}),
                              **({"phase": p} if p else {})} for i, l, z, r, p in ITEMS]}
    src["alt"] = {
        "summary": "What the website project delivers, what waits for a later phase, and what it leaves out.",
        "reading_order": "Left to right: in scope, then later, then out of scope.",
        "items": [
            "In scope (8): sitemap and wireframes, design system, 12 page templates, quote form with CRM sync, on-page SEO, accessibility to WCAG AA, analytics setup, launch and training.",
            "Later (3): product catalog and dealer locator in phase 2, the Spanish site in phase 3.",
            "Out of scope (3): copywriting, because the client's agency writes it; photography, because the existing library is used; hosting, because client IT hosts the site.",
        ],
        "highlighted": "The in-scope zone carries the accent: it is what the price covers.",
    }
    return src


def zone(n: dict, items: list[dict]) -> str:
    x, y, w, h = n["x"], n["y"], n["w"], n["h"]
    zid = n["id"]
    focal = n.get("role") == "focal"
    dash = n.get("cue", {}).get("dash")
    if zid == "out":
        border = 'stroke="none"'
    else:
        border = (f'stroke="var(--{"accent" if focal else "muted"})" stroke-width="{2 if focal else 1.2}"'
                  + (f' stroke-dasharray="{dash}"' if dash else ""))
    fill = "var(--accent-tint)" if focal else "var(--paper)"
    out = [f'  <g data-node="{zid}" data-zone="{zid}">',
           f'    <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" {border}/>',
           "    " + text(x + 16, y + 28, n["label"], size=16, face="sans", fill="ink", weight=600),
           "    " + text(x + 16, y + 50, n["tag"], tracking="0.08em")]
    iy = y + HEAD_H
    for k, it in enumerate(items):
        ry = iy + k * STEP[zid]
        attrs = f' data-item="{it["id"]}"'
        if zid == "in":
            out += [f'    <g{attrs}>',
                    f'      <rect x="{x + 16}" y="{ry}" width="{w - 32}" height="32" rx="16" fill="var(--paper)"'
                    f' stroke="var(--muted)" stroke-width="1"/>',
                    "      " + text(x + 32, ry + 21, it["label"], face="sans", fill="ink", weight=600),
                    "    </g>"]
        elif zid == "later":
            out += [f'    <g{attrs} data-phase="{it.get("phase", "")}">',
                    f'      <rect x="{x + 12}" y="{ry}" width="{w - 24}" height="48" fill="var(--paper)"'
                    f' stroke="var(--muted)" stroke-width="1" stroke-dasharray="4,3"/>',
                    "      " + text(x + 24, ry + 20, it["label"], face="sans", fill="ink", weight=600),
                    "      " + text(x + 24, ry + 38, it.get("phase", ""), tracking="0.08em"),
                    "    </g>"]
        else:
            label_w = round(len(it["label"]) * 12 * 0.58)
            out += [f'    <g{attrs} data-reason="{esc(it.get("reason", ""))}">',
                    "      " + text(x + 16, ry + 20, "x", fill="ink", weight=600),
                    "      " + text(x + 32, ry + 20, it["label"], face="sans", fill="ink", weight=600),
                    f'      <line x1="{x + 32}" y1="{ry + 16}" x2="{x + 32 + label_w}" y2="{ry + 16}"'
                    f' stroke="var(--ink)" stroke-width="1.2" data-strike=""/>',
                    "      " + text(x + 32, ry + 38, it.get("reason", ""), face="sans"),
                    "    </g>"]
    out.append("  </g>")
    return "\n".join(out)


def draw(src: dict) -> str:
    items = src["data"]["items"]
    out = [zone(n, [it for it in items if it["zone"] == n["id"]]) for n in src["nodes"]]
    y = src["nodes"][0]["y"] + src["nodes"][0]["h"] + 40
    out += [f'  <line x1="28" y1="{y - 16}" x2="756" y2="{y - 16}" stroke="var(--rule)" stroke-width="1"/>',
            "  " + text(28, y + 4, "Solid = delivered now. Dashed = a later phase. Struck out = not delivered, with why.")]
    return lines(*out)
