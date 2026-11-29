---
theme: mission-control
label: Mission Control
mode: dark
layout: columns
chrome: line-grid
default: false
---

# Mission Control

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `mission` line style.

**Reach for it when:** Hard tech, defence, infrastructure, incident briefs: system status, sensor networks, readiness reviews.

> **Watch out:** Amber only for state that needs a human. No green-on-black hacker look, no fake HUD clutter, no red with amber.

## Geometry and treatment

These are what the theme actually owns. They apply on top of ANY brand.

| Token | Value |
|---|---|
| `radius` | `0` |
| `stroke` | `1` |
| `chrome` | `line-grid` |
| `layout` | `columns` |
| `air` | `1.0` (whitespace multiplier) |
| `tracking` | `0.04em` |
| `line` | `mission` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `corner brackets, small squares for points` |
| connector | `thin, dim; amber for alerts` |
| elevation | `0` |
| radius | `0` |
| ground | `graticule` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'Barlow Condensed', 'Inter', sans-serif` |
| `font-body` | `'IBM Plex Mono', ui-monospace, monospace` |
| `font-mono` | `'IBM Plex Mono', ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#070a09` |
| `surface` | `#0f1412` |
| `ink` | `#e8e2d2` |
| `soft` | `#8c8676` |
| `accent` | `#ffb000` |
| `cat-1` | `#ffb000` |
| `cat-2` | `#e8e2d2` |
| `cat-3` | `#8fb8a8` |
| `rule` | `#2a2f25` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
