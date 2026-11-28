---
theme: boardroom
label: Boardroom
mode: light
layout: columns
chrome: none
default: false
---

# Boardroom

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `boardroom` line style.

**Reach for it when:** Strategy consulting, board packs, steering committees: issue trees, driver trees, option comparisons, roadmaps.

> **Watch out:** Elbow connectors only, never curves. One highlighted branch. The title states the conclusion, not the topic.

## Geometry and treatment

These are what the theme actually owns. They apply on top of ANY brand.

| Token | Value |
|---|---|
| `radius` | `0` |
| `stroke` | `1` |
| `chrome` | `none` |
| `layout` | `columns` |
| `air` | `1.0` (whitespace multiplier) |
| `tracking` | `0` |
| `line` | `boardroom` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `outlined, answer node tinted` |
| connector | `elbow, 1px grey` |
| elevation | `0` |
| radius | `0` |
| ground | `flat` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'Source Serif 4', Georgia, serif` |
| `font-body` | `'Inter Tight', Arial, sans-serif` |
| `font-mono` | `ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#ffffff` |
| `surface` | `#f2f4f7` |
| `ink` | `#051c2c` |
| `soft` | `#5b6670` |
| `accent` | `#2251ff` |
| `cat-1` | `#051c2c` |
| `cat-2` | `#2251ff` |
| `cat-3` | `#5b6670` |
| `rule` | `#9aa5b1` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
