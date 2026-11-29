---
theme: editorial-data
label: Editorial Data
mode: light
layout: columns
chrome: none
default: false
---

# Editorial Data

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `editorial` line style.

**Reach for it when:** Reports, newsletters, annual reviews, LinkedIn carousels: one finding a reader gets without a presenter.

> **Watch out:** Direct labels at line ends, never a legend box. One annotation, on the moment that matters.

## Geometry and treatment

These are what the theme actually owns. They apply on top of ANY brand.

| Token | Value |
|---|---|
| `radius` | `4` |
| `stroke` | `1` |
| `chrome` | `none` |
| `layout` | `columns` |
| `air` | `1.15` (whitespace multiplier) |
| `tracking` | `0` |
| `line` | `editorial` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `none, underline only` |
| connector | `thin; the key line at 2.5px` |
| elevation | `0` |
| radius | `4` |
| ground | `paper` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'Newsreader', Georgia, serif` |
| `font-body` | `'Inter Tight', 'Inter', sans-serif` |
| `font-mono` | `ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#fff1e5` |
| `surface` | `#fce6d4` |
| `ink` | `#33302e` |
| `soft` | `#66605c` |
| `accent` | `#990f3d` |
| `cat-1` | `#990f3d` |
| `cat-2` | `#0d7680` |
| `cat-3` | `#33302e` |
| `rule` | `#e6d6c8` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
