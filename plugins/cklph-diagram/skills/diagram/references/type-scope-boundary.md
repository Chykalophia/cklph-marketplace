# Scope Boundary

**Best for:** the edge of one agreed scope: what the project delivers, what moves to a later phase, and what it does not do, with the reason for each exclusion. Use it in a proposal or a kickoff deck, and again when a change request arrives.

**Not this type:**

- Options at different prices → **Scope tiers** (`type-scope-tiers.md`).
- Work sliced into releases along a user's journey → **Story map** (`type-story-map.md`).
- Overlap between two sets → **Venn** (`type-venn.md`).

## Layout conventions

- **Three zones left to right:** In scope (widest, about half the width), Later, Out of scope. Each zone is a node; its header is the zone name (16px sans 600) and its count as a mono tag (`8 ITEMS`).
- **In scope:** one rounded pill per deliverable, 12px sans 600.
- **Later:** one dashed box per item, with the phase it moves to (`PHASE 2`) in mono below its name.
- **Out of scope:** no zone border. Each item is struck through, marked `x`, with its reason below it in `muted`. The reason is required: an exclusion without one is an argument waiting to happen. Keep it to one line, about 20 characters at 784px; the long form goes in the prose alternative.
- **Budget:** up to 10 items in scope, 5 later, 5 out. More than that is two diagrams or a document.

## Treatments

| Zone | Border | Item |
|---|---|---|
| In scope | solid; focal `accent` (it is what the price covers) | pill |
| Later | dashed `4,3` | dashed box with phase |
| Out of scope | none | struck through, `x`, reason |

Three different borders and three different item shapes, so the zones survive greyscale.

## Source data contract

```json
"data": {
  "items": [
    { "id": "seo", "label": "On-page SEO", "zone": "in" },
    { "id": "catalog", "label": "Product catalog", "zone": "later", "phase": "PHASE 2" },
    { "id": "copy", "label": "Copywriting", "zone": "out", "reason": "Agency writes copy" }
  ]
}
```

Each zone node carries `data-zone`. Each item is `<g data-item="<id>">` inside its zone's node; later items add `data-phase`, out items add `data-reason` and a strike line marked `data-strike`.

## Honesty rules

Checked by `scripts/verify-planning.py`:

- **Every item is drawn once, inside its own zone:** its whole extent (shapes, strike line and estimated text width), not just its first mark.
- **Every out item has a reason, printed, and is struck through.** Every later item has a phase, printed.
- **Each zone's printed count matches its items,** and its border matches its zone.

## Anti-patterns

- An out zone with no reasons.
- "Later" items with no phase: that is a polite "out" and should say so.
- Vague items ("design", "SEO"). Name the deliverable ("12 page templates", "On-page SEO").
- Using colour alone (green in, red out).

## Example

`scripts/planning_types/scope_boundary.py` draws the reference example (a website project: 8 in, 3 later, 3 out).
