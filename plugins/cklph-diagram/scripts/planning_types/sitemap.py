"""Sitemap: a site's pages as section cards. Each card lists its child pages as rows."""

from __future__ import annotations

from . import base, esc, lines, route, text

NAV_DASH = {"primary": "", "utility": "4,3", "hidden": "2,3"}
CARD_W, HEAD_H = 136, 80
ROW_H, ROW_STEP = 40, 48
COLS = [28, 176, 324, 472, 620]
LEVEL1_Y = 160

PAGES = [
    # id, parent, label, path, template, nav, count
    ("home", None, "Home", "/", "HOME", "primary", None),
    ("privacy", "home", "Privacy", "/privacy", "LEGAL", "utility", None),
    ("accessibility", "home", "Accessibility", "/accessibility", "LEGAL", "utility", None),
    ("services", "home", "Services", "/services", "HUB", "primary", None),
    ("industries", "home", "Industries", "/industries", "HUB", "primary", None),
    ("work", "home", "Work", "/work/*", "CASE", "primary", 18),
    ("insights", "home", "Insights", "/insights/*", "POST", "primary", 42),
    ("contact", "home", "Contact", "/contact", "FORM", "primary", None),
    ("web-design", "services", "Web design", "/web-design", "SERVICE", "primary", None),
    ("seo", "services", "SEO", "/seo", "SERVICE", "primary", None),
    ("care-plans", "services", "Care plans", "/care-plans", "SERVICE", "primary", None),
    ("industrial", "industries", "Industrial", "/industrial", "INDUSTRY", "primary", None),
    ("packaging", "industries", "Packaging", "/packaging", "INDUSTRY", "primary", None),
    ("thank-you", "contact", "Thank you", "/thank-you", "CONFIRM", "hidden", None),
]
SECTIONS = ["services", "industries", "work", "insights", "contact"]
FOCAL = "contact"


def tag_of(template: str, count: int | None) -> str:
    return f"{template} x{count}" if count else template


def section_height(n_rows: int) -> int:
    return HEAD_H + (8 + n_rows * ROW_STEP if n_rows else 0)


def source(brand: str, mode: str) -> dict:
    src = base("sitemap", brand, mode, "Manufacturer site map",
               "Fourteen pages under Home: five sections with their pages, two footer pages, two"
               " collections and one page no menu links to, each tagged with the template that builds it.",
               784, 496)
    by_id = {p[0]: p for p in PAGES}
    boxes = {"home": (324, 24, CARD_W, HEAD_H), "privacy": (148, 24, 152, HEAD_H),
             "accessibility": (484, 24, 152, HEAD_H)}
    for i, sid in enumerate(SECTIONS):
        rows = [p for p in PAGES if p[1] == sid]
        boxes[sid] = (COLS[i], LEVEL1_Y, CARD_W, section_height(len(rows)))

    nodes, pages = [], []
    for pid, parent, label, path, template, nav, count in PAGES:
        pages.append({"id": pid, "parent": parent, "label": label, "path": path, "template": template,
                      "nav": nav, **({"count": count} if count else {})})
        if pid not in boxes:
            continue
        x, y, w, h = boxes[pid]
        node = {"id": pid, "label": label, "sublabel": path, "tag": tag_of(template, count),
                "x": x, "y": y, "w": w, "h": h}
        if NAV_DASH[nav]:
            node["cue"] = {"dash": NAV_DASH[nav]}
        if pid == FOCAL:
            node["role"] = "focal"
        nodes.append(node)
    assert all(by_id[p["parent"]][0] in boxes for p in pages if p["parent"])

    # Home to each section: nested elbows, the outermost highest, so no two routes share a run.
    attach, rise = [368, 380, 392, 404, 416], [120, 136, None, 136, 120]
    edges = []
    for i, sid in enumerate(SECTIONS):
        cx = COLS[i] + CARD_W // 2
        pts = [[attach[i], 104], [cx, LEVEL1_Y]] if rise[i] is None else \
            [[attach[i], 104], [attach[i], rise[i]], [cx, rise[i]], [cx, LEVEL1_Y]]
        edges.append({"id": f"home-{sid}", "from": "home", "to": sid, "points": pts})
    edges.append({"id": "home-privacy", "from": "home", "to": "privacy", "dash": "4,3",
                  "points": [[324, 64], [300, 64]]})
    edges.append({"id": "home-accessibility", "from": "home", "to": "accessibility", "dash": "4,3",
                  "points": [[460, 64], [484, 64]]})

    src["nodes"], src["edges"] = nodes, edges
    src["data"] = {"pages": pages}
    src["legend"] = [
        {"label": "Primary nav", "cue": {"rx": 0}},
        {"label": "Footer link", "cue": {"rx": 0, "dash": "4,3"}},
        {"label": "Not in nav", "cue": {"rx": 0, "dash": "2,3"}},
        {"label": "Stack = collection"},
    ]
    src["alt"] = {
        "summary": "The site map for a manufacturer's website: every page, its parent, and the template that builds it.",
        "reading_order": "Home at the top, its five sections left to right, each section's pages listed inside it.",
        "items": [
            "Home links to five sections and two footer pages, Privacy and Accessibility (LEGAL template).",
            "Services (HUB) lists three SERVICE pages: Web design, SEO, Care plans.",
            "Industries (HUB) lists two INDUSTRY pages: Industrial and Packaging.",
            "Work is a collection of 18 case studies (CASE); Insights is a collection of 42 posts (POST).",
            "Contact (FORM) is highlighted as the conversion page. Its Thank you page (CONFIRM) is in no menu.",
        ],
        "highlighted": "Contact carries the accent because every other page exists to send visitors there.",
    }
    return src


def dash_of(nav: str) -> str:
    return f' stroke-dasharray="{NAV_DASH[nav]}"' if NAV_DASH[nav] else ""


def page_attrs(page: dict) -> str:
    out = f' data-template="{esc(page["template"])}" data-nav="{page["nav"]}"'
    return out + (f' data-count="{page["count"]}"' if page.get("count") else "")


def card(n: dict, page: dict, rows: list[dict]) -> str:
    x, y, w, h = n["x"], n["y"], n["w"], n["h"]
    focal = n.get("role") == "focal"
    stroke = "var(--accent)" if focal else "var(--muted)"
    fill = "var(--accent-tint)" if focal else "var(--paper-2)"
    out = [f'  <g data-node="{n["id"]}"{page_attrs(page)}>',
           f'    <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="var(--paper)"/>',
           f'    <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" stroke="{stroke}"'
           f' stroke-width="{2 if focal else 1.2}"{dash_of(page["nav"])}/>',
           "    " + text(x + 8, y + 22, n["tag"], tracking="0.08em"),
           "    " + text(x + w // 2, y + 46, n["label"], size=16, face="sans", fill="ink", weight=600, anchor="middle"),
           "    " + text(x + w // 2, y + 66, n["sublabel"], anchor="middle")]
    if rows:
        out.append(f'    <line x1="{x}" y1="{y + HEAD_H}" x2="{x + w}" y2="{y + HEAD_H}"'
                   f' stroke="var(--rule-solid)" stroke-width="1"/>')
    for k, r in enumerate(rows):
        ry = y + HEAD_H + 8 + k * ROW_STEP
        hidden = r["nav"] == "hidden"
        out += [f'    <g data-page="{r["id"]}" data-parent="{n["id"]}"{page_attrs(r)}>',
                f'      <rect x="{x + 8}" y="{ry}" width="{w - 16}" height="{ROW_H}" fill="var(--paper)"'
                f' stroke="var(--muted)" stroke-width="1"{dash_of(r["nav"])}/>',
                "      " + text(x + 16, ry + 17, r["label"], face="sans", fill="muted" if hidden else "ink", weight=600),
                "      " + text(x + 16, ry + 33, r["template"], tracking="0.08em"),
                "    </g>"]
    out.append("  </g>")
    return "\n".join(out)


def legend(src: dict, x: int, y: int) -> list[str]:
    out = [f'  <line x1="{x}" y1="{y - 16}" x2="756" y2="{y - 16}" stroke="var(--rule)" stroke-width="1"/>']
    lx = x
    for item in src["legend"]:
        cue = item.get("cue")
        if cue:
            dash = f' stroke-dasharray="{cue["dash"]}"' if cue.get("dash") else ""
            out.append(f'  <rect x="{lx}" y="{y}" width="16" height="16" fill="none" stroke="var(--muted)"'
                       f' stroke-width="1.2"{dash}/>')
        else:
            for off in (4, 2, 0):
                out.append(f'  <rect x="{lx + off}" y="{y + off}" width="12" height="12" fill="var(--paper-2)"'
                           f' stroke="var(--muted)" stroke-width="1.2"/>')
        out.append("  " + text(lx + 28, y + 13, item["label"]))
        lx += 184
    return out


def draw(src: dict) -> str:
    pages = {p["id"]: p for p in src["data"]["pages"]}
    out = ['  <g fill="none" stroke="var(--muted)" stroke-width="1.2">']
    for e in src["edges"]:
        dash = f' stroke-dasharray="{e["dash"]}"' if e.get("dash") else ""
        out.append(f'    <path data-edge="{e["id"]}" d="{route(e["points"])}"{dash}/>')
    out.append("  </g>")
    for n in src["nodes"]:
        if pages[n["id"]].get("count"):
            for off in (8, 4):
                out.append(f'  <rect x="{n["x"] + off}" y="{n["y"] + off}" width="{n["w"]}" height="{n["h"]}"'
                           f' fill="var(--paper-2)" stroke="var(--muted)" stroke-width="1.2" data-stack="{n["id"]}"/>')
    for n in src["nodes"]:
        rows = [p for p in src["data"]["pages"] if p["parent"] == n["id"] and n["id"] != "home"]
        out.append(card(n, pages[n["id"]], rows))
    out += legend(src, 28, 448)
    return lines(*out)
