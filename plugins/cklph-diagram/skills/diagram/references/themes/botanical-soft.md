---
theme: botanical-soft
label: Botanical Soft
mode: light
layout: columns
chrome: none
default: false
---

# Botanical Soft

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `botanical` line style.

**Reach for it when:** Beauty, wellness and DTC brands: customer journeys, loyalty and referral loops, subscription cadences.

> **Watch out:** Use the client's own colours and real day counts. Stock leaf clipart and clinical tables in a soft frame both break it.

## Geometry and treatment

These are what the theme actually owns. They apply on top of ANY brand.

| Token | Value |
|---|---|
| `radius` | `full (pebble)` |
| `stroke` | `1` |
| `chrome` | `none` |
| `layout` | `columns` |
| `air` | `1.25` (whitespace multiplier) |
| `tracking` | `0` |
| `line` | `botanical` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `pebble, soft tint, no stroke` |
| connector | `thin line over a wide translucent track` |
| elevation | `0` |
| radius | `full` |
| ground | `flat` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'Fraunces', Georgia, serif` |
| `font-body` | `'DM Sans', 'Inter', sans-serif` |
| `font-mono` | `ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#f6f4ee` |
| `surface` | `#e7ece2` |
| `ink` | `#2f3b2a` |
| `soft` | `#56624f` |
| `accent` | `#a25849` |
| `cat-1` | `#2f3b2a` |
| `cat-2` | `#a25849` |
| `cat-3` | `#5d6e4d` |
| `rule` | `#c9d2c0` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
