# Line styles
How every stroke, border and fill is drawn. Pick **one** per diagram; the brand
supplies colour, the theme supplies geometry, the line style supplies the hand.

Reference build: `gallery/lab/diagram-lab.html` in the skill's repo (the "Line &
border styles" strip; click a tile to apply it to every diagram on the page).
Not part of the installed skill.

## The catalog (22)

### Core

| Style | Family | What it does | Reach for it when |
|---|---|---|---|
| `clean` | baseline | Plain vector strokes. | Default. Technical docs. |
| `wobbly` | hand | One pass with a slow waver (wavelengths 90 and 33 px, amplitude 1.3 and 0.55). Closed shapes overshoot their start by 6 px. | Friendly explainer, still readable at small sizes. |
| `sketch` | hand | Two loose passes, offset ±0.5 px, overshoot 10–13 px, second pass at 70% opacity. | Whiteboard / "working idea" register. |
| `crayon` | hand | Three translucent, broken passes (random dash 3–16 px, gaps 0.4–1.8 px), stroke +1.3 px, butt caps. | Workshops, kids-adjacent, warm brands. |
| `calligraphy` | ink | Filled outline, broad nib at 45°: width = w × (0.28 + 1.7·\|sin(θ − 45°)\|), w = 1.6 × stroke. Open paths taper over 14 px. | Heritage, editorial, annual letters. |
| `double` | rule | Solid stroke plus a parallel dash-dot (7 3 1.2 3) 4.2 px inside closed shapes, beside open ones. | Formal, engineering, "drafted" look. |
| `gradient` | modern | Stroke paints with a hue sweep (accent → accent + 80°, userSpaceOnUse, reflect every 280 px). | Launch pages, product marketing. |
| `glow` | modern | Accent-tinted strokes, SVG blur glow on nodes, a soft 6 px underlay on connectors; the key path's dashes march (`loop`). | Dark grounds, AI/consumer tech. |
| `hairline` | modern | 0.75 px strokes, radius + 6, a 1 px inner highlight 1.6 px inside, soft lift shadow. | SaaS, docs, Linear/Vercel register. |
| `extrude` | 3D | Real side faces: each outward-facing edge gets a parallelogram to depth (7, 8) in two tones (side, bottom). | Playful decks, physical metaphors. |
| `clay` | 3D | No outlines; light/dark double shadow (SVG filter), radius + 10, inner highlight. | Consumer, onboarding, friendly UI. |
| `tilt` | 3D | Extrude (6, 10) plus a perspective plane (`rotateX 30°, rotateZ −4°`) on the whole SVG. | Hero images only. Never for reading. |

### From the Diagram Atelier style book (line and box rules only)

| Style | Lines | Boxes | Weights (s / c / e) |
|---|---|---|---|
| `heirloom` | fg hairlines, diamond terminals instead of arrowheads | square, double-ruled frame 3 px inside | 0.75 / 0.75 / 1.25 |
| `schematic` | dim wires in the border colour; signal "packets" (dash `6 120`, 2.6 s) travel each wire | radius 11, focus node gets a blurred glow, never a drop shadow | 1 / 1.5 / 2 |
| `glass` | connectors at 60% opacity | radius 20, glass fill, stroke graded top 100% → bottom 25% (the top-edge highlight is the effect); aurora blobs behind | 1 / 1 / 1.5 |
| `boardroom` | curved connectors re-routed as orthogonal elbows | square, 1 px grey; answer node tinted with a 2 px accent border | 1 / 1 / 2 |
| `ledger` | dotted links (`0.1 3.5`, round caps) | flat square blocks, no stroke | 0.75 / 1.25 / 2 |
| `enterprise` | trust boundaries dashed in the accent | square 1 px boxes; selected node gets a 4 px accent bar on the left | 1 / 1 / 2 |
| `editorial` | thin lines; the key line at 2.5 px | no box: paper tint plus a 1 px underline; the highlight node gets a hand-drawn ellipse | 1 / 1 / 2.5 |
| `swiss` | 1 px fg; the one directional line in signal red | no boxes: a 3.5 px rule across each node's top | 1 / 1 / 3 |
| `mission` | thin dim lines; alerts in amber | corner brackets instead of borders | 1 / 1 / 1.5 |
| `botanical` | thin line over a 9 px translucent track; the line drifts (`loop`) | pebble nodes (full radius), soft tinted fill | 1 / 1.25 / 2 |

Weights here are the style book's own; the skill's stroke scale
(`strokes.md`) applies to the core styles.

## Defaults

| Context | Line style |
|---|---|
| No theme (the house look) | `clean` |
| `product-schematic`, `aurora-glass` | `hairline` |
| `napkin-sketch`, `disciplined-sketch` | `sketch` |
| `isometric-dimensional`, `editorial-isometric` | `extrude` |
| Any other theme | its `line` token, else `clean` |
| The person names a style | that style |

The style-book line styles (`heirloom` to `botanical`) are opt-in by name or
through their theme's `line` token.

## Accessibility

- Every line style keeps the meaning a plain stroke carried: a dashed
  boundary stays visibly dashed, the accent path stays the heaviest line, and
  colour is never the only cue (§13).
- Hatching and washes sit behind labels at low density; check label contrast
  against the darkest point of the fill, not the ground.
- `tilt` distorts text. Use it for a hero image with the same diagram, flat,
  in the deliverable.

## What a line style covers

A style is incomplete until **every** mark matches it. The lab shipped three
partial versions before this list was right:

- node borders, connectors, lifelines, gridlines (`.rule`), today lines
- **arrowheads**: hand and ink styles replace the marker with a drawn chevron
  (9 px long, ±4.5 px) in the same style
- **filled shapes**: bars, ribbons, heatmap cells, dots, milestone diamonds,
  status strips, sparkline areas:
  - hand styles → hatching in the shape's own colour; density follows the
    original opacity (gap = 3.2 + (1 − α)·7 px), plus a hand-drawn outline
  - shapes under 8 px on their short side → one hand-drawn stroke at that
    thickness (hatching would vanish)
  - calligraphy → fill fades to 50%, pen outline in the fill colour
  - double → dash-dot inset outline (shapes ≥ 14 px only)
  - extrude/tilt → side faces in a darker mix of the fill colour (72% / 48%
    with black), depth scaled to the shape's size
- **box backgrounds**, when Fills = Styled (see `output-options.md`)

## Rendering rules

1. **Bake, don't run.** Line styles are computed once and saved as plain SVG
   paths. The deliverable never measures paths or injects markup at runtime
   (`animation.md` contract). See § Baking.
2. **Never use CSS filter functions on SVG shapes.** `filter: drop-shadow()`
   and friends are ignored by WebKit, so depth disappeared on the iPhone.
   Use `<filter>` elements (`feGaussianBlur` → `feOffset` → `feFlood` →
   `feComposite` → `feMerge`) or real geometry (extrude side faces).
3. **Never filter a straight line.** A horizontal line has a zero-height
   bounding box, so an `objectBoundingBox` filter region is empty and the line
   disappears. Glow on connectors is a wider translucent underlay path, not a
   filter.
4. **Overlays copy meaning, not shape classes.** A redrawn path keeps the
   source's semantic classes (accent, dashed, dotted, return, boundary) and a
   role (node / connector / bar), never `.nd` or `.bar-g`; otherwise fill and
   filter rules for boxes leak onto lines.
5. **Encoded width and colour survive every style.** When width or colour
   carries data (traffic as width, subway routes, branch weight), the redrawn
   line keeps it. The lab's first hand-drawn pass flattened them to the ink
   colour and default width and erased the encoding.
6. **Copy the dash pattern with its cap.** Dotted lines are `0.1 4.5` dashes
   with round caps; copy the dasharray without the cap and the line vanishes.
7. **Text is never styled.** Wobble, crayon and calligraphy apply to shapes
   only; labels stay crisp (same rule as `primitive-sketchy.md`).
8. **Seeded randomness.** Every jitter is seeded per element, so a re-export
   is byte-identical.

## Baking

```bash
python3 scripts/export.py <slug>.html --line sketch                 # bake, then SVG + PNG
python3 scripts/export.py <slug>.html --line crayon --fills styled  # hatched box backgrounds
python3 scripts/bake.py <slug>.html --line calligraphy               # just the baked HTML
```

Or declare it on the source: `<svg data-line="sketch" …>`; `export.py` bakes
it without the flag. The source HTML is never changed.

`bake.py` runs `bake_engine.js` once in headless Chrome and applies what it
reports to the source text. It finds shapes by structure, because diagrams
carry colour as inline attributes, not classes:

| Role | What it is |
|---|---|
| connector | a stroked line, polyline or open path |
| node | a stroked rect, polygon, circle, ellipse or closed path |
| mark | a filled shape with no stroke: bars, cells, dots, strips |

Skipped: text, `<defs>`, the full-canvas paper, label plates (paper-filled,
unstroked), and anything under `data-line="none"` or `data-motion-decorative`.
Put `data-line="none"` on a group to keep it crisp in any style.

What the bake guarantees (`scripts/verify-bake.py`, run by `verify.sh`):

- **It only adds.** Strip the overlays, the style and defs block and the
  `data-line-*` attributes, and the source comes back byte for byte.
- **No new lint finding.** Overlays reuse the source's own colour strings
  (a token or a palette hex); derived colours are `color-mix()` of those, and
  filters take token colours with a `flood-opacity`. The style block goes
  after `<title>` and `<desc>` (A3).
- **Meaning survives.** A dashed outline or connector keeps its dash in every
  hand style; `calligraphy` leaves a dashed line as drawn, since a pen stroke
  cannot show gaps. Overlays carry their shape's `transform` and `data-step`, so
  they sit in the right place and enter on the right step of a GIF or MP4. Styles that replace a node's outline (`mission`, `swiss`,
  `editorial`, `ledger`, `enterprise`) leave rounded rects (rx over 6) and
  dashed nodes as they are, because those are often a legend's shape cue.
- **Repeatable.** The same seed gives the same bytes; a baked file is refused
  as input.
- **One bad shape never sinks the bake.** A shape the engine cannot redraw is
  kept as drawn and named on stderr. On a page with several diagrams, each
  root SVG gets rules scoped to itself (`data-line-scope`).

Baked differences from the lab: `gradient` runs from the accent token to the
link token rather than a computed hue; `heirloom` skips the inner rule on
shapes under 24 px; `extrude` scales depth with the shape and shades faces
from its fill; `schematic` packets show only in `loop` motion mode. A baked
SVG uses `var()` and `color-mix()`, so it needs a CSS-capable renderer, like
every SVG this skill exports.

## Relationship to existing references

- `primitive-sketchy.md` (`feTurbulence` displacement) remains the quick
  option; `wobbly`/`sketch` are the baked, controllable versions and are
  preferred for exports.
- `themes/napkin-sketch.md`, `disciplined-sketch.md` → default to `sketch`.
- `themes/isometric-dimensional.md`, `editorial-isometric.md` → may use
  `extrude`.
- `themes/carbon-window.md` → see Frame in `output-options.md`.
- Style-book styles carry only line and box rules; their palettes and type
  belong to the themes pass.
