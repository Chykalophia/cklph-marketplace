---
theme: ledger
label: Ledger
mode: light
layout: columns
chrome: none
default: false
---

# Ledger

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `ledger` line style.

**Reach for it when:** Private equity and finance: value bridges, value creation plans, IC memos, sources and uses, deal structures.

> **Watch out:** Green and red mean accretive and dilutive, nothing else. No 3D, no icons on bars, no count-up animation.

## Geometry and treatment

These are what the theme actually owns. They apply on top of ANY brand.

| Token | Value |
|---|---|
| `radius` | `0` |
| `stroke` | `0.8` |
| `chrome` | `none` |
| `layout` | `columns` |
| `air` | `1.05` (whitespace multiplier) |
| `tracking` | `0` |
| `line` | `ledger` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `flat, square` |
| connector | `dotted 0.75px` |
| elevation | `0` |
| radius | `0` |
| ground | `flat` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'Source Serif 4', Georgia, serif` |
| `font-body` | `'Public Sans', 'Inter', sans-serif` |
| `font-mono` | `ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#fbfaf7` |
| `surface` | `#f1efea` |
| `ink` | `#0f2742` |
| `soft` | `#5d6876` |
| `accent` | `#0f2742` |
| `cat-1` | `#2e6b4f` |
| `cat-2` | `#a33a3a` |
| `cat-3` | `#5d6876` |
| `rule` | `#d9d4ca` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
