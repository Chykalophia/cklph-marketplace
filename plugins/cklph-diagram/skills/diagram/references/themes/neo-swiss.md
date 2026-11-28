---
theme: neo-swiss
label: Neo-Swiss
mode: light
layout: columns
chrome: none
default: false
---

# Neo-Swiss

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `swiss` line style.

**Reach for it when:** Agencies and studios: methodology pages, conference talks, brand books, a "how we work" page.

> **Watch out:** One red, one typeface. No boxes, no icons, no centred layouts. If it needs a second accent it is the wrong theme.

## Geometry and treatment

These are what the theme actually owns. They apply on top of ANY brand.

| Token | Value |
|---|---|
| `radius` | `0` |
| `stroke` | `1` |
| `chrome` | `none` |
| `layout` | `columns` |
| `air` | `1.15` (whitespace multiplier) |
| `tracking` | `-0.01em` |
| `line` | `swiss` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `none, a thick rule across the top` |
| connector | `1px black, one red directional line` |
| elevation | `0` |
| radius | `0` |
| ground | `flat` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'Archivo', 'Inter', sans-serif` |
| `font-body` | `'Archivo', 'Inter', sans-serif` |
| `font-mono` | `ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#f2f2ef` |
| `surface` | `#ffffff` |
| `ink` | `#111111` |
| `soft` | `#333333` |
| `accent` | `#d32118` |
| `cat-1` | `#111111` |
| `cat-2` | `#d32118` |
| `cat-3` | `#333333` |
| `rule` | `#111111` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
