---
theme: enterprise-system
label: Enterprise System
mode: light
layout: columns
chrome: none
default: false
---

# Enterprise System

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `enterprise` line style.

**Reach for it when:** Enterprise IT, security and procurement reviews: reference architectures, data flow and residency, RACI.

> **Watch out:** Version it, date it, name the owner. Vendor icon soup and unlabelled arrows undo the credibility this theme exists for.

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
| `line` | `enterprise` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `outlined 1px, selected node gets a left bar` |
| connector | `standard, boundaries dashed in the accent` |
| elevation | `0` |
| radius | `0` |
| ground | `flat` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'IBM Plex Sans', sans-serif` |
| `font-body` | `'IBM Plex Sans', sans-serif` |
| `font-mono` | `'IBM Plex Mono', ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#ffffff` |
| `surface` | `#f4f4f4` |
| `ink` | `#161616` |
| `soft` | `#6c6c6c` |
| `accent` | `#0f62fe` |
| `cat-1` | `#0f62fe` |
| `cat-2` | `#161616` |
| `cat-3` | `#6f6f6f` |
| `rule` | `#8d8d8d` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
