# Output options
Four dials that sit on top of brand, theme and line style. Each has a
default chosen for someone who did not ask for anything unusual; every
non-default value is opt-in.

| Dial | Values | Default |
|---|---|---|
| Lines | `uniform` · `weights` · `types` · `both` · `mixed` | `weights` |
| Fills | `none` · `flat` · `styled` | `flat` |
| Motion | `static` · `animated` | `static` |
| Frame | `none` · `window` · `browser` · `offset` · `polaroid` | `none` (theme may set it) |

Settings travel as attributes on the figure root:
`data-lines="weights" data-fills="flat" data-motion-mode="none" data-chrome="none"`.

## Lines — how much the lines vary

| Value | Weight | Dash type | Line style |
|---|---|---|---|
| `uniform` | one weight (1.2) for everything | solid; semantic dashes removed | one |
| `weights` ★ | structure 0.8 · connection 1.2 · emphasis 2.0 | solid, except semantic dashes | one |
| `types` | one weight | connectors cycle solid → dashed → dotted → dash-dot | one |
| `both` | three weights | cycled types | one |
| `mixed` | three weights | cycled types | connectors drawn in up to three line styles |

Rules:

- **Semantic lines never vary.** The accent path, planned, trust boundary,
  return and inferred lines keep their meaning in every mode and do not count
  toward the composition rule's "two connector treatments".
- **`types`, `both` and `mixed` exceed the composition rule on purpose.** Use
  them only when asked. When a diagram already uses dashes for meaning (most
  network and flowchart variants), stay on `weights`.
- **`mixed` pairings.** The user may name the two partner styles; otherwise use:

  | Own style | Mixes with |
  |---|---|
  | wobbly | sketch + calligraphy |
  | sketch | wobbly + calligraphy |
  | crayon | sketch + calligraphy |
  | calligraphy | sketch + double |
  | double | clean + calligraphy |
  | any other | double + sketch |

  Only per-line styles can be mixed in: clean, wobbly, sketch, crayon,
  calligraphy, double, elbows (`boardroom`), soft track (`botanical`) and
  packets (`schematic`, visible only when animated). Gradient, glow and the
  other whole-diagram styles cannot be assigned to one connector.
- Volume-encoded widths (traffic, branch weight, flows) are data, not
  variety; no Lines value changes them.

## Fills — box backgrounds

| Value | Effect |
|---|---|
| `none` | Boxes, bands and bars are see-through. Clay keeps its fill (it has no outlines). |
| `flat` ★ | The theme's plain fill. |
| `styled` | The background is drawn in the current line style. |

`styled` per style:

| Style | Background |
|---|---|
| wobbly / sketch | loose hatching (sketch cross-hatches) in the border colour |
| crayon | crayon hatching, 2 px broken strokes at 30% |
| calligraphy | two-layer ink wash, 10–15% |
| double, ledger, enterprise | 45° pinstripe |
| clean, schematic | dot grid |
| heirloom, editorial | engraving lines |
| mission | scanlines |
| botanical | soft radial bloom |
| gradient | the stroke's hue sweep at low opacity |
| glow | radial accent glow from the centre |
| hairline, extrude, tilt | top-to-bottom panel gradient |
| glass | brighter glass |

Hatching is kept light (border colour, about 18% density) so labels stay
readable; the first crayon pass at full ink colour failed that test.

## Motion — static or animated deliverable

This is about the exported file, not interaction.

| Value | `data-motion-mode` | Export |
|---|---|---|
| `static` ★ | `none` | `.svg`, `.png`; every loop is stopped and packets are hidden |
| `animated` | `reveal` (one run, ends complete), or `step` when the user wants to page through | `.gif`, `.mp4` via `export.py --all`, plus the static files |

The build order:

1. Assign every element an integer `data-step` 1–8 by flow column (left to
   right; top to bottom for vertical layouts). At most two items enter per
   step (`animation.md`).
2. Connectors draw in (stroke dash from 0 to full length; on baked overlays the
   length is known at bake time); boxes fade and rise 6 px; labels follow one
   step after their box.
3. Pacing comes from the style:

   | Style | Feel |
   |---|---|
   | heirloom | slow ink draw, one clock step = 720 ms (`--motion-hold`) |
   | swiss | fast snap, 160 ms (`--motion-fast`) |
   | boardroom | appear, no tween |
   | ledger | one bar per step |
   | schematic | hop by hop along the path |
   | everything else | `--motion-step` 480 ms |

4. After the build, at most **one** `loop` may run: packets (schematic), the
   marching key path (glow), the drifting line (botanical) or the pulsing
   degraded node (status diagrams).
5. Reduced motion: no build, no loop; the complete frame shows immediately.

## Frame — the wrapper around the output

Extends the theme token `chrome` (today: `window` in `carbon-window.md`). It
applies on top of any theme and to every export format.

| Value | Look | Use |
|---|---|---|
| `none` ★ | the diagram on its paper | docs, slides that already frame images |
| `window` | gradient backdrop in the accent hue (accent → +55° → +110°), 26 px padding, radius 12, three title-bar dots, large soft shadow | social cards, blog headers |
| `browser` | quiet backdrop, title bar with an address pill (`diagrams.local/<slug>`) | product docs, "how it works" sections |
| `offset` | 2 px fg outline, solid 8 px offset shadow in the accent | neubrutalist brands, slides |
| `polaroid` | white mat, 14 px sides, deep bottom with the title as an italic caption, rotated −0.6° | workshops, mood boards, casual decks |

The frame is drawn in the exported SVG/PNG/GIF/MP4, not only in the HTML
page. Do not combine a frame with a host page that already wraps images in a
card (the theme note in `carbon-window.md` applies to every frame).
