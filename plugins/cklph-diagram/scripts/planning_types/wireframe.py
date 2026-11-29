"""Wireframe: one page as a stack of lo-fi blocks inside a device frame, with numbered notes."""

from __future__ import annotations

from . import base, esc, lines, text

FRAME_X, FRAME_Y, FRAME_W = 32, 24, 480
BAR_H = 28
INNER_X, INNER_W = FRAME_X + 8, FRAME_W - 16
GAP = 8
NOTE_X = 560

BLOCKS = [
    # id, kind, label, height, note
    ("nav", "nav", "NAV", 40, None),
    ("hero", "hero", "HERO", 152, "Headline from the brief. The button opens the quote form."),
    ("logos", "logos", "LOGOS", 48, "Client logos. Each needs written permission."),
    ("services", "cards", "SERVICES", 128, "One card per service page, linking to it."),
    ("proof", "split", "PROOF", 112, None),
    ("cta", "cta", "QUOTE BAND", 72, "Same quote form as the hero, for readers who scrolled."),
    ("footer", "footer", "FOOTER", 64, "Privacy and Accessibility links live here."),
]
ACCENT = "hero"


def wrap(note: str, width: int = 26) -> list[str]:
    out, cur = [], ""
    for word in note.split():
        if cur and len(cur) + 1 + len(word) > width:
            out.append(cur)
            cur = word
        else:
            cur = f"{cur} {word}".strip()
    return out + [cur] if cur else out


def source(brand: str, mode: str) -> dict:
    y = FRAME_Y + BAR_H + GAP
    nodes, blocks, n_note = [], [], 0
    for bid, kind, label, h, note in BLOCKS:
        nodes.append({"id": bid, "label": label, "x": INNER_X, "y": y, "w": INNER_W, "h": h})
        block = {"id": bid, "kind": kind}
        if note:
            n_note += 1
            block |= {"note": note, "n": n_note}
        if bid == ACCENT:
            block["accent"] = True
        blocks.append(block)
        y += h + GAP
    frame_h = y - FRAME_Y
    src = base("wireframe", brand, mode, "Manufacturer home page wireframe",
               "A desktop home page in seven blocks, from navigation to footer, with five numbered notes"
               " on what each block must do.", 784, frame_h + FRAME_Y + 104)
    src["nodes"] = nodes
    src["data"] = {"frame": {"device": "desktop", "x": FRAME_X, "y": FRAME_Y, "w": FRAME_W, "h": frame_h,
                             "content_x": INNER_X, "content_w": INNER_W},
                   "blocks": blocks}
    src["legend"] = [{"label": "Grey bars = copy to write. Crossed box = image. Numbers match the notes."}]
    src["alt"] = {
        "summary": "A lo-fi wireframe of a manufacturer's home page: seven blocks in reading order, five with notes.",
        "reading_order": "Top to bottom inside the browser frame; the numbered notes sit to the right of their blocks.",
        "items": [
            "Nav: logo, four menu links and a quote button.",
            "Hero (note 1): the headline from the brief and the one highlighted button, which opens the quote form.",
            "Logos (note 2): four client logos, each needing written permission.",
            "Services (note 3): three cards, one per service page. Proof: a text column beside an image.",
            "Quote band (note 4) repeats the quote form; Footer (note 5) holds the Privacy and Accessibility links.",
        ],
        "highlighted": "Only the hero's Get a quote button carries the accent: it is the page's single goal.",
    }
    return src


def bars(x: int, y: int, widths: list[int], step: int = 14) -> list[str]:
    return [f'<rect x="{x}" y="{y + i * step}" width="{w}" height="6" fill="var(--rule-solid)"/>'
            for i, w in enumerate(widths)]


def image(x: int, y: int, w: int, h: int) -> list[str]:
    return [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="none" stroke="var(--rule-solid)" stroke-width="1"/>',
            f'<path d="M {x} {y} L {x + w} {y + h} M {x + w} {y} L {x} {y + h}" stroke="var(--rule-solid)" stroke-width="1"/>']


def button(x: int, y: int, w: int, label: str, accent: bool) -> list[str]:
    stroke, fill = ("var(--accent)", "var(--accent-tint)") if accent else ("var(--muted)", "var(--paper)")
    mark = " data-accent=\"\"" if accent else ""
    return [f'<rect x="{x}" y="{y}" width="{w}" height="28" fill="{fill}" stroke="{stroke}"'
            f' stroke-width="{2 if accent else 1}"{mark}/>',
            text(x + w // 2, y + 18, label, face="sans", fill="ink", weight=600, anchor="middle")]


def inside(kind: str, x: int, y: int, w: int, h: int, accent: bool) -> list[str]:
    if kind == "nav":
        return [f'<rect x="{x + 12}" y="{y + 12}" width="48" height="16" fill="var(--rule-solid)"/>',
                *[f'<rect x="{x + 104 + i * 48}" y="{y + 17}" width="36" height="6" fill="var(--rule-solid)"/>' for i in range(4)],
                f'<rect x="{x + w - 160}" y="{y + 8}" width="80" height="24" fill="none" stroke="var(--muted)" stroke-width="1"/>']
    if kind == "hero":
        return [text(x + 16, y + 48, "Precision parts in 10 days", size=16, face="sans", fill="ink", weight=600),
                *bars(x + 16, y + 64, [200, 168]),
                *button(x + 16, y + 100, 120, "Get a quote", accent),
                *image(x + w - 184, y + 24, 168, 112)]
    if kind == "logos":
        return [f'<rect x="{x + 24 + i * 96}" y="{y + 24}" width="64" height="16" fill="var(--rule-solid)"/>' for i in range(4)]
    if kind == "cards":
        cw = (w - 64) // 3
        out = []
        for i in range(3):
            cx = x + 16 + i * (cw + 16)
            out += [f'<rect x="{cx}" y="{y + 28}" width="{cw}" height="88" fill="none" stroke="var(--rule-solid)" stroke-width="1"/>',
                    *image(cx + 8, y + 36, cw - 16, 40), *bars(cx + 8, y + 88, [cw - 40, cw - 64], 12)]
        return out
    if kind == "split":
        return [*bars(x + 16, y + 32, [176, 200, 160, 120]), *image(x + w - 216, y + 24, 200, 72)]
    if kind == "cta":
        return [text(x + 16, y + 42, "Talk to an engineer", face="sans", fill="ink", weight=600),
                *button(x + w - 136, y + 22, 120, "Get a quote", accent)]
    if kind == "footer":
        return [r for i in range(3) for r in bars(x + 16 + i * 144, y + 20, [88, 64, 72], 12)]
    raise ValueError(kind)


def draw(src: dict) -> str:
    f = src["data"]["frame"]
    blocks = {b["id"]: b for b in src["data"]["blocks"]}
    fx, fy, fw, fh = f["x"], f["y"], f["w"], f["h"]
    out = [f'  <rect x="{fx}" y="{fy}" width="{fw}" height="{fh}" fill="var(--paper)" stroke="var(--muted)" stroke-width="1.2" data-frame="desktop"/>',
           f'  <line x1="{fx}" y1="{fy + BAR_H}" x2="{fx + fw}" y2="{fy + BAR_H}" stroke="var(--rule-solid)" stroke-width="1"/>',
           *[f'  <circle cx="{fx + 16 + i * 14}" cy="{fy + 14}" r="4" fill="none" stroke="var(--muted)" stroke-width="1"/>' for i in range(3)],
           f'  <rect x="{fx + 64}" y="{fy + 8}" width="200" height="12" fill="none" stroke="var(--rule-solid)" stroke-width="1"/>']
    for n in src["nodes"]:
        b = blocks[n["id"]]
        x, y, w, h = n["x"], n["y"], n["w"], n["h"]
        num = f' data-note="{b["n"]}"' if b.get("n") else ""
        out.append(f'  <g data-node="{n["id"]}" data-kind="{b["kind"]}"{num}>')
        out.append(f'    <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="var(--paper-2)" stroke="var(--rule-solid)" stroke-width="1"/>')
        out.append("    " + text(x + w - 8, y + 16, n["label"], anchor="end", tracking="0.08em"))
        out += ["    " + s for s in inside(b["kind"], x, y, w, h, bool(b.get("accent")))]
        out.append("  </g>")
        if b.get("n"):
            bx, by = fx + fw + 20, y + 16
            out += [f'  <g data-badge="{b["n"]}" data-for="{n["id"]}">',
                    f'    <circle cx="{bx}" cy="{by}" r="11" fill="var(--paper)" stroke="var(--ink)" stroke-width="1.2"/>',
                    "    " + text(bx, by + 4, str(b["n"]), face="sans", fill="ink", weight=600, anchor="middle"),
                    "  </g>",
                    f'  <g data-annotation="{b["n"]}">',
                    *["    " + text(NOTE_X, by + 4 + i * 18, ln, face="sans", fill="ink") for i, ln in enumerate(wrap(b["note"]))],
                    "  </g>"]
    ly = fy + fh + 48
    out += [f'  <line x1="{fx}" y1="{ly - 16}" x2="752" y2="{ly - 16}" stroke="var(--rule)" stroke-width="1"/>',
            "  " + text(fx, ly + 4, src["legend"][0]["label"])]
    return lines(*out)
