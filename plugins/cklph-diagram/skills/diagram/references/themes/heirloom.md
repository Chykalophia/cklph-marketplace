---
theme: heirloom
label: Heirloom
mode: light
layout: columns
chrome: none
default: false
---

# Heirloom

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `heirloom` line style.

**Reach for it when:** Family offices, private banks, trusts, heritage brands: governance charts, estate structures, succession timelines.

> **Watch out:** Anything that looks like software looks like a salesperson here. No gradients, icons, shadows, rounded corners or bright gold.

## Geometry and treatment

These are what the theme actually owns. They apply on top of ANY brand.

| Token | Value |
|---|---|
| `radius` | `0` |
| `stroke` | `0.8` |
| `chrome` | `none` |
| `layout` | `columns` |
| `air` | `1.25` (whitespace multiplier) |
| `tracking` | `0.02em` |
| `line` | `heirloom` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `outlined (double rule)` |
| connector | `hairline, diamond terminals` |
| elevation | `0` |
| radius | `0` |
| ground | `flat` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'Cormorant Garamond', Georgia, serif` |
| `font-body` | `'Cormorant Garamond', Georgia, serif` |
| `font-mono` | `ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#f3eee3` |
| `surface` | `#fbf8f1` |
| `ink` | `#1c2430` |
| `soft` | `#70685b` |
| `accent` | `#6b1e23` |
| `cat-1` | `#1c2430` |
| `cat-2` | `#6b1e23` |
| `cat-3` | `#7e683b` |
| `rule` | `#1c2430` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
