---
theme: aurora-glass
label: Aurora Glass
mode: dark
layout: columns
chrome: none
default: false
---

# Aurora Glass

From the Diagram Atelier style book (Chykalophia, November 2026). Line and box
rules come from its "Lines and nodes" spec; see
[`../components/line-styles.md`](../components/line-styles.md) for the `hairline` line style.

**Reach for it when:** AI products and consumer tech: keynote screens, launch reels, waitlist pages, investor demo videos.

> **Watch out:** Aurora blobs sit behind corners, never behind text. The active card is brighter, not coloured. Keep labels at 4.5:1.

## Geometry and treatment

These are what the theme actually owns. They apply on top of ANY brand.

| Token | Value |
|---|---|
| `radius` | `22` |
| `stroke` | `1` |
| `chrome` | `none` |
| `layout` | `columns` |
| `air` | `1.2` (whitespace multiplier) |
| `tracking` | `0` |
| `line` | `hairline` |

## Component choices

This theme is a set of choices from [`../components/`](../components/). Those
are the parts; this is one assembly of them.

| Component | Choice |
|---|---|
| node style | `glass, stroke graded top to bottom` |
| connector | `thin, 60% opacity` |
| elevation | `1` |
| radius | `22` |
| ground | `aurora blobs` |

## Type

| Role | Family |
|---|---|
| `font-display` | `'Instrument Serif', Georgia, serif` |
| `font-body` | `'Instrument Sans', 'Inter', sans-serif` |
| `font-mono` | `ui-monospace, monospace` |

## Fallback palette

Used **only when no brand is resolved**. When a client brand is set, the brand's
colours and typefaces win, and only the geometry above applies. To use this
palette on a real diagram, onboard it as a brand.

| Role | Value |
|---|---|
| `ground` | `#0b1020` |
| `surface` | `#161b2e` |
| `ink` | `#f1f3fa` |
| `soft` | `#b4b9cc` |
| `accent` | `#f06a4a` |
| `cat-1` | `#f06a4a` |
| `cat-2` | `#1fb3a6` |
| `cat-3` | `#c07adb` |
| `rule` | `#3a4060` |

Every role above is verified at or above 4.5:1 on `ground` by
`scripts/check-themes.py`. A theme that fails is not shippable.
