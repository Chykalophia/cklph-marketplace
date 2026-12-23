# Accessibility — checked by script, then reviewed by a person

Nine rules. The parts marked **[lint]** are checked by `scripts/lint-a11y.py`,
the parts marked **[browser]** by `scripts/browser_check.py` in a real Chrome.
The parts marked **[human]** cannot be automated and belong on the pre-output
checklist in [`SKILL.md` § 9](../SKILL.md).

The scripts find some failures. They do not establish WCAG conformance, and a
clean run is not a statement that a page conforms. A person still reviews every
diagram: whether the prose says what the picture says, whether the reading order
makes sense, and how it works with a keyboard and a screen reader.

`check.py` runs both scripts on one diagram. To lint a set:

```bash
python scripts/lint-a11y.py out/*.html --brand cklph
```

---

## A1 — Never encode by colour alone `[lint: partial]` `[human]`

Every colour distinction carries a redundant cue: **shape, pattern, border
weight, or a direct label.** The categorical scale in each brand file ships with
its shape pairing already assigned — `cat-1` is square-cornered, `cat-2` is
rounded, `cat-3` is double-hairline, and so on. Use the pairing; don't invent a
new one per diagram.

The linter checks the mechanical half: if a diagram uses more than one `cat-*`
token, it must also vary `rx`, `stroke-width`, or `stroke-dasharray` across
those elements. Whether the cue is *legible* is a human call.

Roughly 1 in 12 men has a colour-vision difference. A red/green status pair with
no second cue is invisible to them, and it is invisible in greyscale print, and
it is invisible on a bad projector. Same fix covers all three.

## A2 — AA contrast at the sizes actually used `[lint]` `[browser]`

Diagram text is small text. WCAG's 3:1 large-text allowance applies at 18pt
(24px) regular or 14pt (18.66px) bold — almost nothing in a diagram qualifies.
**Assume 4.5:1 unless the linter says otherwise.**

Three checks, because none of them can see the whole question:

**The brand.** `brand-tokens.py` refuses a brand unless these pairs
(`contrast_pairs` in `colorlib.py`) pass in both light and dark:

- `ink`, `ink-2`, `muted`, `soft`, `accent`, `link` on `paper`
- `cat-1`, `cat-2`, `cat-3`, `cat-4`, `cat-5` on `paper`
- `rule-solid` on `paper`
- `ink`, `ink-2`, `muted`, `soft`, `accent`, `link` on `paper-2`
- `accent` on `accent-tint`

`rule-solid` is a border, not text, so it needs 3:1 (WCAG 1.4.11). The rest need
4.5:1.

**The source.** The linter proves that every colour is a brand token. It accepts
`var(--token)`, `url(#id)`, `none`, `transparent`, `currentColor`, `inherit`, a
`color-mix()` of tokens, or a literal from the palette. A named colour, `hsl()`, or
any other form it cannot read is an error.

**The page.** The browser check measures each visible text against the colours
painted under it, with opacity applied. A gradient counts at its worst stop. A
wide opaque outline painted under the letters (`paint-order: stroke`) counts as
their background. The check takes a `<pattern>` as transparent and does not see
filters, masks or blend modes, so look at those by eye. SVG text that is pure
decoration takes `aria-hidden="true"` and is skipped.

## A3 — SVG semantics `[lint]`

Inherited from upstream and kept as-is, because it was already right:

1. `<svg>` carries `role="img"` and `aria-labelledby`.
2. `<title>` is the **first child** of `<svg>`, before `<defs>`.
3. IDs are prefixed per diagram *and* variant — `arch-cklph-title`, never bare
   `title`. Two inline diagrams with bare IDs will announce the wrong name.
4. `<title>` ≤ 60 chars, the subject's name.
5. `<desc>` states what the diagram *shows*, in content terms — "Order pipeline
   routing paid orders to fulfilment with a manual review branch", not "a box at
   the top with five boxes below it." Shape-by-shape narration is worse than
   nothing.
6. Decorative marks carry `aria-hidden="true"` instead.

## A4 — Text alternative `[lint]` `[human]`

Every generated diagram ships with a prose description block alongside the
figure — not only inside `<desc>`. See
[`prose-alternative.md`](prose-alternative.md) for the required shape.

`<desc>` is one sentence for a screen reader arriving at the figure. The prose
block is the diagram's content in linear form, for someone who cannot see it,
cannot load it, or is reading a printout. It also happens to be the only part of
a diagram a search engine or an LLM can index — which is why it earns its place
on a client site.

## A5 — Minimum rendered font size `[lint]` `[browser]`

**Floor: 12px rendered.** Not 12px in the `viewBox` — 12px on the reader's
screen, after the SVG has been scaled to its container.

This matters because an SVG with `viewBox="0 0 1200 700"` displayed at 600px
wide halves every font size. Upstream's 7–8px mono eyebrows become 3.5px. The
linter computes:

```
rendered_px = font_size × (declared_render_width ÷ viewBox_width)
```

and fails anything under 12. Declare the render width with
`data-render-width="720"` on the `<svg>`; the linter assumes 720 if absent.

12 rather than 11 because the 4px grid (§7) has no 11. The floor rounds up.

## A6 — `prefers-reduced-motion` `[lint]`

Put any CSS `animation` or `transition` inside:

```css
@media (prefers-reduced-motion: no-preference) { … }
```

or turn it off in a `prefers-reduced-motion: reduce` block. CSS cannot pause SVG
animation (`<animate>`, `<animateMotion>`, `<set>`), so hide those elements with
`display: none` in the `reduce` block. A guard inside a comment does not count.

Static diagrams pass trivially. This rule exists so that the first person to add
a hover state doesn't quietly break it for someone with a vestibular disorder.

## A7 — `prefers-contrast: more` `[lint]`

Every diagram ships a high-contrast variant block:

```css
@media (prefers-contrast: more) {
  :root {
    --ink: #000;
    --muted: #000;
    --rule: rgba(0,0,0,0.55);
    --paper: #fff;
  }
}
```

Tokens are CSS custom properties precisely so this override is three lines
rather than a re-render.

## A8 — Focus order and visible focus ring `[lint: partial]` `[human]`

A diagram wider than the screen scrolls inside `.diagram-container`. A keyboard can
only scroll what it can focus, so that element carries `tabindex="0"`,
`role="region"`, an `aria-label`, and a `:focus-visible` outline. The linter checks
the attributes.

If a diagram becomes interactive (clickable nodes, tooltips, toggles):

- Focusable elements follow the reading order defined in
  [`cognitive-load.md`](cognitive-load.md) rule C2.
- The focus ring is visible against both `paper` and `accent-tint` — 2px solid
  `ink` with a 2px `paper` offset works against both.
- **Nothing is conveyed by hover alone** — see rule C8. Hover has no keyboard
  or touch equivalent.

## A9 — Page basics `[lint]`

`<html>` has a `lang`, the page has a real `<title>`, the viewport lets the reader
zoom to 200%, and every `<img>` has an `alt` (empty when it is decoration).

---

## What the scripts are for

Contrast ratios and rendered font sizes are arithmetic, and arithmetic should not
be a judgement call made at 11pm before a client review. Run the scripts in CI so
that a person's review time goes to the questions only a person can answer. They
are a floor, not a conformance claim.
