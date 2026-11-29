# Sitemap

**Best for:** the page structure of a website: what pages exist, which section each sits in, which template builds it, and which pages a visitor can reach from the menus. Use it to scope a build, to get sign-off before wireframes, and to show a client how many templates their page count really needs.

**Not this type:**

- Generic parent → child hierarchy with no pages or templates → **Tree** (`type-tree.md`).
- What one page contains → **Wireframe** (`type-wireframe.md`).
- How a visitor moves between pages to finish a task → **User journey** (`type-journey.md`) or **Flowchart** (`type-flowchart.md`).
- The fields each template stores → **ER / data model** (`type-er.md`).

## Layout conventions

- **Home on top, centred.** Footer pages (Privacy, Accessibility, Terms) sit beside Home on the same row, joined by a short dashed line: they hang off Home but are not sections.
- **Sections in one row below Home**, one card each, joined to Home by nested elbows: the outermost route rises highest so no two routes share a run (the geometry gate refuses stacked edges, so there is no shared bus line).
- **Child pages are rows inside their section's card**, not separate cards. A section card has a header (template tag, page name, path) and, below a rule, one row per child page: name in 12px sans 600, template in 12px mono. This keeps a whole site under the 9-node ceiling (C3) and reads like the menu it becomes.
- **Every card and row names its template** as a mono tag (`HUB`, `SERVICE`, `POST`). The template count is the build's real size; the page count is not.
- **A collection is one card, drawn as a stack** of three offset cards with its count in the tag (`CASE x18`). Never draw 18 cards.
- **Budget:** Home, up to 5 sections and up to 2 footer pages (8 cards), 4 child rows per section. A bigger site gets an overview sitemap plus one sitemap per section.

## Treatments

| Page | Treatment |
|---|---|
| In the main menu | solid border |
| Footer link only | dashed border `4,3` |
| In no menu (thank-you, landing, campaign) | dotted border `2,3`, name in `muted` |
| The conversion page | focal: `accent` border, `accent-tint` fill. At most one. |
| Collection | stacked card, count in the tag |

The border style is the cue, so nav level survives greyscale; the legend names each one.

## Source data contract

`data.pages[]`, one entry per page, including the child rows:

```json
{ "id": "seo", "parent": "services", "label": "SEO", "path": "/seo",
  "template": "SERVICE", "nav": "primary" }
{ "id": "work", "parent": "home", "label": "Work", "path": "/work/*",
  "template": "CASE", "nav": "primary", "count": 18 }
```

`nav` is `primary`, `utility` or `hidden`. Home and the section and footer cards are nodes; child pages are drawn as `<g data-page="id" data-parent="section">` inside their section's node. Every page element carries `data-template` and `data-nav`; a collection also carries `data-count`, and its two back cards carry `data-stack="<id>"`.

## Honesty rules

These are executable: `scripts/verify-planning.py` fails on each.

- **One root.** Exactly one page has no parent, and every other page's parent exists, with no cycle.
- **Every page drawn once**, a child page inside its own parent's card, a card page joined to its parent by an edge.
- **The drawing names the template and nav level the source gives,** and the border dash matches the nav level.
- **A collection holds 2 or more** and is drawn stacked with its count; nothing else is drawn stacked.

## Anti-patterns

- One card per blog post or product. Collections are one stacked card.
- Arrows. A sitemap shows containment, not flow; connectors have no heads.
- Colour as the only nav cue.
- Paths so long they wrap. Show the last segment (`/seo`) and let the section imply the rest.

## Example

`scripts/planning_types/sitemap.py` draws the reference example (a manufacturer's site, 14 pages) from its source; `scripts/build-planning-examples.py --brand cklph --types sitemap` renders it to `out/`.
