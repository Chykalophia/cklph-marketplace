# Gallery

Every exploration, rendered. These are **reference material**, not templates —
open them, pick what works, then look up the choices in
[`../skills/diagram/references/components/`](../skills/diagram/references/components/).

| Folder | What | Count |
|---|---|---|
| `themes/` | the 14 original themes, same diagram each | 14 |
| `forms/` | structural ideas — geometry, not skin | 10 |
| `ui/` | modern UI material + component specimen + line lab | 12 |
| `artdirected/` | eight style families, the nine fixes, before/after | 22 |
| `lab/` | line styles, output dials and type studios, live controls | 1 |

Text contrast on every page meets AA, and `verify.sh` checks it. The pages do not
meet the brand lint, so do not ship one as a deliverable.

## Start here

- **`artdirected/41-before-after.html`** — the argument. Identical content,
  untreated vs treated. If a theme can't move the left side to the right, it
  isn't finished.
- **`ui/21-component-specimen.html`** — every node style, connector, endpoint,
  elevation step and junction on one sheet.
- **`ui/22-line-lab.html`** — 36 connector treatments, grouped by job.
- **`lab/diagram-lab.html`** — 22 line styles on 14 diagram types, the Lines,
  Fills, Motion and Frame dials, and five type studios (30 variants). Hand-built,
  no generator; edit it directly.

## Regenerating

```bash
python3 scripts/build-themes.py            # gallery/themes
python3 scripts/build-form-explorations.py # gallery/forms
python3 scripts/build-ui-explorations.py   # gallery/ui (11-21)
python3 scripts/build-line-lab.py          # gallery/ui (22)
python3 scripts/build-artdirected.py       # gallery/artdirected
```
