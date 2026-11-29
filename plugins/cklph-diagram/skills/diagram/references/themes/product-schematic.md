---
theme: product-schematic
label: Product Schematic
mode: dark
layout: columns
chrome: dot-grid
default: false
---

# Product Schematic

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `hairline` line style.

**Reach for it when:** SaaS and dev tools: homepage "how it works", integration pages, architecture posts, launch videos.

> **Watch out:** One signal hue. Neon on every edge, isometric servers and purple-to-blue gradient fills all read as a template.

## Geometry and treatment

These are what the theme actually owns. They apply on top of ANY brand.

| Token | Value |
|---|---|
| `radius` | `11` |
| `stroke` | `1` |
| `chrome` | `dot-grid` |
| `layout` | `columns` |
| `air` | `1.1` (whitespace multiplier) |
| `tracking` | `0` |
| `line` | `hairline` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `ring, focus node gets a blurred glow` |
| connector | `dim wire, signal overlay on the active path` |
| elevation | `glow only` |
| radius | `11` |
| ground | `dot-grid` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'Geist', 'Inter', sans-serif` |
| `font-body` | `'Geist', 'Inter', sans-serif` |
| `font-mono` | `'Geist Mono', ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#09090b` |
| `surface` | `#111114` |
| `ink` | `#ededef` |
| `soft` | `#a1a1aa` |
| `accent` | `#8b8cff` |
| `cat-1` | `#8b8cff` |
| `cat-2` | `#ededef` |
| `cat-3` | `#5eead4` |
| `rule` | `#2a2a31` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
