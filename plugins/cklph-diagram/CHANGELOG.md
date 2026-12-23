# Changelog

All notable changes to this project are recorded here. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versioning is
[semantic](https://semver.org/).

The major version tracks the skill's `metadata.version` in
`skills/diagram/SKILL.md`, which inherits `3.x` from the upstream skill
this forked from.

## [3.11.0] — 2026-12-23

### Security

- `self_check.py` accepts only the markup it knows, so a script inside an SVG
  `<style>`, an odd attribute or a parser difference can no longer pass. The bake
  and export scripts apply the same rules before they write a file, and again to
  what they write.
- The safety rules are allow lists: CSS functions and at-rules, SMIL targets,
  the approved font host. Every `srcset` candidate is read, strings and comments in
  CSS are read as a browser reads them, and only UTF-8 is accepted. A reference to
  a local file or another host is refused, except a plain relative link on `<a>`.
- `export_svg.py` never lifts an SVG, a style or a font link out of a comment or an
  attribute.
- `page_guard.py` opens every page in Chrome inside a sandboxed frame with a content
  security policy: no request except Google Fonts, no local file, and no page script
  but the motion controller. It holds even when the safety rules miss something. The
  repository's own contrast gate also runs the scripts of two pages it ships, the style
  lab and the example index.
- The browser check takes its result only from its own script, so a page cannot
  report a pass for itself.
- `install.sh --bundle` packs tracked files and the four shipped brands only. A
  client brand or a licensed font never enters the bundle.
- `install.sh --uninstall` refuses while the installed copy holds a brand file
  that exists nowhere else. `--delete-brands` removes it on purpose.
- The draw.io extractor limits pages, nodes, edges and decoded size.

### Added

- The browser check measures the contrast of visible text against the colours
  painted behind it, so faded text, paper on paper and text on a node are caught.
  Text marked `aria-hidden` inside an SVG is exempt.
- `scripts/verify-contrast.py`, run by `verify.sh`, measures every shipped
  page, all of `gallery/` included, at 1440px and at 375px.
- `scripts/test-lint.py` and `scripts/test-extractors.py`.
- A commands table in the README.

### Changed

- `lint-a11y.py` accepts only colours from the brand palette, ignores comments,
  and adds A9: `lang`, a real title, zoom allowed, `alt` on images. A file that
  does not exist is an error with exit code 2.
- Text tokens are audited on `paper-2` as well as `paper`. A client brand that
  fails there is refused until its tokens are darkened. The house brand's `soft`
  is now `#6e6f73`.
- The scroller around a diagram takes keyboard focus and has a name. Pages made
  with an earlier scaffold fail A8 until `scaffold.py` runs on them again.
- The arrow keys scroll a wide animated diagram while its scroller has focus, instead
  of changing the step. The motion controller changed, so an animated page made
  earlier fails `self_check.py` until its controller is replaced: run `scaffold.py --motion`
  on it again, or copy the script from `template-motion.html`.
- `check.py` measures a true 375px page and checks the whole drawn route.
- The docs say what the scripts check and that a person reviews the rest.
- The README and `SKILL.md` say plainly that the shipped examples do not yet meet
  the brand lint.

### Fixed

- Text contrast in two gallery pages for readers without the Inter or Comic Neue font: Liquid Glass and
  Disciplined Sketch.
- SVG export no longer fails on a page with `--` inside a comment. Pages made from
  `template.html` have one.
- Text contrast in the shipped examples, the gallery index, the icon page and the
  style lab. The dark bar, Gantt and scatter examples drew light text on a light
  canvas.
- Text contrast in 12 gallery pages, fixed in their build scripts. The caption of
  Dark Node UI ran off its canvas, the sparklines of Annotated Report covered their
  labels, and Depth of Field now names its blurred nodes in the prose.
- The `5/5` badge of the queue example on a phone, and the style lab toolbar, which ran
  off a phone screen.
- Soft lines and arrowheads in the examples use the same soft colour as the text.
- PNG export checks a drawing for safety before it looks for Chrome, so the tests pass
  with `ALLOW_NO_BROWSER=1` on a machine without Chrome.
- The full examples put cards at heading level 2, and a keyboard can reach their
  scrollers.
- The gallery index scrolls on a short window instead of hiding the preview.
- The style lab has a language, a viewport and scrollers a keyboard can reach.
- Mermaid names with hyphens, sources with dots in the name, self-loops in
  `layout.py`, and a stale PNG after a failed export.
- References no longer name checks that this fork does not ship.
- Steps that wait in an animated diagram are fully hidden instead of faded to 12%,
  which left text on screen that nobody could read. The contrast check reads
  animated pages while they run, at every step.
- `export_svg.py` exports a diagram that has an SVG nested inside its SVG.

### Removed

- `scripts/fix-mojibake.py`, a one-off that nothing called.

## [3.10.1] — 2026-11-29

### Fixed

- The `--resolve --from` example in `skills/diagram/scripts/brand-tokens.py` uses a generic
  project path.

## [3.10.0] — 2026-11-29

### Added
- Five planning types for client and agency work, each with a type reference,
  a source data contract and a worked example:
  - **Sitemap** (`type-sitemap.md`): Home, sections and footer pages as cards,
    child pages as rows inside their section, every page tagged with its
    template, nav level shown by border, collections drawn stacked with a count.
  - **Wireframe** (`type-wireframe.md`): one page as lo-fi blocks in a device
    frame, from a fixed block vocabulary, one accent on the page's goal, and
    numbered notes. Pairs with `--line sketch`.
  - **Accountability map** (`type-accountability.md`): EOS roles with 3 to 5
    outcomes and one owner each, a who-holds-what strip, unowned roles and
    overloaded people flagged without relying on colour.
  - **Scope tiers** (`type-scope-tiers.md`): 2 to 4 cumulative options at
    rising prices, each opening with what it inherits, one recommended, and
    what no option includes.
  - **Scope boundary** (`type-scope-boundary.md`): in scope, later (with the
    phase) and out of scope (struck, with the reason).
- `scripts/build-planning-examples.py` and `scripts/planning_types/`: render
  the five examples from their sources in every live brand and mode.
  `verify.sh` step 2 renders them and step 3 runs `check.py` on each.
- `scripts/verify-planning.py`: fails a planning diagram that breaks its data
  contract (one root, one owner per outcome, cumulative tiers, items in their
  zones). `scripts/test-verify-planning.py` proves it: the shipped examples
  pass and 27 planted defects each fail with their named finding. Both run in
  `verify.sh` step 4a2.
- SKILL.md §12 "Called from another skill": what a calling skill passes (the
  content, the type, the brand, the preset) and what it gets back (file
  paths, the prose alternative, gate results).

### Changed
- Org chart is titled "Org Chart"; ownership without reporting lines now
  routes to the accountability map.
- The visual-type guide lists 46 types.

## [3.9.0] — 2026-11-29

### Added

- **Line styles bake into exports.** `export.py --line <style>` (and
  `--fills styled`) draws any of the 22 line styles into the SVG, PNG, GIF and
  MP4; a source can also declare `<svg data-line="…">`. `scripts/bake.py`
  writes the baked HTML on its own. The engine (`bake_engine.js`) runs once in
  headless Chrome and its result is applied to the source text, so the
  deliverable carries plain SVG and no script.
- **`scripts/verify-bake.py`**, run by `verify.sh`: every style must only add
  to the source (stripping the additions returns it byte for byte), add no
  lint finding, export well-formed SVG, and bake the same bytes twice. A
  fixture covers inline style over attribute, relative subpaths, transformed
  shapes, stepped shapes, zero-area marks, empty paths, dashed lines under
  calligraphy, single-quoted `data-line` and two diagrams on one page.

## [3.8.0] — 2026-11-28

### Added

- **Line styles.** `references/components/line-styles.md`: 22 ways to draw a
  diagram's strokes, filled shapes and arrowheads. Hand (`wobbly`, `sketch`,
  `crayon`), ink (`calligraphy`), `double` rule, modern (`gradient`, `glow`,
  `hairline`), 3D (`extrude`, `clay`, `tilt`) and ten style-book treatments.
  Themes pick one with a new `line` token; no theme means `clean`.
- **Output dials.** `references/output-options.md`: Lines (`uniform`,
  `weights`, `types`, `both`, `mixed`), Fills (`none`, `flat`, `styled`),
  Motion (`static`, `animated`) and Frame, which extends the `chrome` token
  with `browser`, `offset` and `polaroid`. Defaults stay conservative;
  `mixed` is opt-in only.
- **Type studio.** `references/type-studio.md`: name the question a diagram
  answers, then pick one of six variants for network, flowchart, workflow,
  decision tree, and project and operations diagrams (30 in all, ★ defaults).
- **Ten themes** from the Diagram Atelier style book: `heirloom`,
  `product-schematic`, `aurora-glass`, `boardroom`, `ledger`,
  `enterprise-system`, `editorial-data`, `neo-swiss`, `mission-control`,
  `botanical-soft`. Fallback palettes pass `check-themes.py`; five colours were
  darkened slightly to reach 4.5:1 (Heirloom stone and brass, the Neo-Swiss
  red, the Botanical clay rose, one Enterprise grey).
- **`gallery/lab/diagram-lab.html`**: the line styles, dials and type studios
  with live controls. Hand-built.

### Changed

- SKILL.md §0.5 lists `line` among the tokens a theme owns and counts 33
  themes; §0.6 points to line styles and output dials; §3 asks for the
  diagram's question before drawing; §12 draws the frame into every export.

## [3.7.2] — 2026-11-06

### Changed

- **New home.** The plugin moved from `Chykalophia/cklph-diagram-skill` into
  `Chykalophia/cklph-marketplace` at `plugins/cklph-diagram/`, with its full git history.
  Both catalogs list it like every other public plugin, and `cklph-private` mirrors it by
  `git-subdir`. Nothing changes for installs: the plugin name, the skill name, the brands
  directory (`~/.config/cklph-diagram/brands/`), `install.sh` and the claude.ai bundle all
  work as before. `./scripts/verify.sh` runs from the plugin folder.

## [3.7.1] — 2026-11-06

### Changed

- Comments only, no code change. Six comments in `install.sh`, the CI workflow and
  `scripts/` state the current reason instead of history ("so every install shipped a
  stale .pyc", "were checked by nothing"). One thinking-out-loud comment is gone.

## [3.7.0] — 2026-11-05

### Added

- **A plugin.** `.claude-plugin/plugin.json` at the repo root makes the repo a
  Claude Code plugin (`cklph-diagram`), so it can be listed in the `cklph` and
  `cklph-private` marketplaces instead of installed as a loose skill.
- **A local brands directory.** Client brands and licensed fonts now live in
  `~/.config/cklph-diagram/brands/` (or `$XDG_CONFIG_HOME/cklph-diagram/brands/`,
  or `$CKLPH_DIAGRAM_BRANDS` when set), outside the skill folder. A plugin update
  replaces the skill folder, which used to be the only place a client brand
  could live. `brand-tokens.py` searches the local directory first, then the
  bundled registry. Fonts are found in `fonts/<slug>/` beside either one.
  `--list` marks local brands and prints both directories.
- **`scripts/test-brands-dir.py`**, run by `verify.sh`: 21 cases with a
  throwaway HOME. 19 of them fail on 3.6.0.
- **`scripts/test-skill-name.py`**, run by `verify.sh`: the plugin skill is
  named `diagram`, a loose install and the claude.ai bundle are named
  `cklph-diagram`, and a copy installed before the move still updates.

### Changed

- The skill moved from `skills/cklph-diagram/` to `skills/diagram/`, and
  SKILL.md says `name: diagram`. In the plugin it is `cklph-diagram:diagram`,
  not `cklph-diagram:cklph-diagram`. A loose install and the claude.ai bundle
  have no namespace, so `install.sh` writes `name: cklph-diagram` into the copy
  it makes. That copy replaces the skill already installed or uploaded.
  The old folder stays git-ignored, because a checkout leaves git-ignored client
  files behind in it.
- A brand slug defined both locally and in the bundle is refused, and so are an
  alias claimed by two brands and a `CKLPH_DIAGRAM_BRANDS` that is not a
  directory. None of them falls back.
- `lint-a11y.py` drops its own copy of the brands lookup, which nothing used,
  and goes through `brand-tokens.py` only. A missing brand now prints the
  refusal instead of a traceback.
- `verify.sh` points `CKLPH_DIAGRAM_BRANDS` at an empty directory, so a machine
  with real client brands gets the same result as CI.
- Theme files said a client brand keeps the theme's type. SKILL.md says brand
  typefaces always win. The 23 themes and `build-themes.py` now agree with SKILL.md.
- CI installs ffmpeg. `test-tools.py` needs it for the GIF and MP4 cases,
  so `verify` was red on the runner (it was on #11 too).
- The onboarding guide, SKILL.md §0, `cklph.md` and `install.sh` say where
  client brands and fonts go now.

### Fixed

- `install.sh` follows the move in git history, so a brand file installed
  before 3.7.0 is still recognised as an older committed version.
- `verify.sh` prints a failing test's `FAIL` lines. Under `pipefail` it used to
  stop before printing them.

## [3.6.0] — 2026-10-21

### Added

- **Themes and the component library**, ported from the generic `diagram-kit`
  v1.0.0 line, which built them on 2026-08-12/13 and never reached this repo:
  23 themes in `references/themes/` and ten component files in
  `references/components/`. Themes are opt-in, with no default, so an unthemed
  diagram looks exactly as before. A brand is always resolved here, so brand
  colour and brand typefaces win; a theme contributes geometry, chrome, density
  and texture. SKILL.md §0.5 and §0.6.
- **`gallery/`** (repo only, not bundled): every theme, ten structural forms,
  a component specimen sheet, a 36-treatment line lab and 22 art-directed demos,
  with their generators (`build-themes.py`, `build-artdirected.py`,
  `build-form-explorations.py`, `build-ui-explorations.py`, `build-line-lab.py`).
  Regenerating reproduces the ported files byte for byte.
- **`scripts/check-themes.py`**, run by `verify.sh`. Every theme file already
  claimed to be verified by it, but it never existed, and the nine hand-written
  art-directed themes were checked by nothing. It reads each theme's fallback
  palette table and fails on any text role below 4.5:1.

## [3.5.1] — 2026-10-01

### Fixed

- **Reinstalling refused after every update to a tracked brand.** The
  brand-protection guard could not tell "the repo moved ahead" from "someone
  edited the installed copy". A differing brand file that matches any committed
  version of itself is now recognised as out of date and updated; only a file
  that matches no committed version stops the install.

## [3.5.0] — 2026-10-01

### Added

- **Licensed brand fonts in deliverables.** A brand file can list local font
  files (`### Local fonts`); `scaffold.py` embeds them in every page as
  `@font-face` data and `export.py` carries them into SVG, PNG, GIF and MP4.
  CKLPH now renders its titles in The Silver Editorial instead of Georgia.
  The files live in `references/brands/fonts/<slug>/`, git-ignored because this
  repo is public; `install.sh` installs them and keeps installed-only ones.
- `self_check.py` accepts embedded font data (font MIME types only, inside
  CSS), and strips it before the remote-URL check (base64 can contain `//`).
- `export_svg.py` carries `@font-face` rules unscoped.
- `test-tools.py`: 5 font cases, including one proving a mangled
  `#root @font-face` is caught.

## [3.4.0] — 2026-10-01

Deliverables first, and the friction from the first real diagram removed. A
diagram is now made from grid intent, scaffolded, drawn, checked and exported
to SVG, PNG and (when it has steps) GIF and MP4.

### Added

- **`export.py`**: SVG, PNG (2x by default, `--scale 1–4`, `--transparent`),
  and GIF + MP4 built from the source's steps: one still per step, cross-faded,
  ending on the complete diagram. Needs Chrome and ffmpeg; the PNG is checked
  for its exact pixel size. Replaces the Playwright procedure, which the skill
  never installed.
- **`scaffold.py`**: builds the page from the source (brand tokens, fonts,
  title, `<svg>` element, arrow markers, prose alternative, embedded source)
  for every mode, leaving only the drawing between `cklph:draw` markers.
  Re-running keeps the drawing; a page without markers is refused, not
  overwritten. `--motion` builds on the canonical motion controller.
- **`layout.py`**: `layout` grid + node `at` / group `lane` → coordinates;
  orthogonal routes (straight, L, Z) for edges without points, attach points
  fanned in far-endpoint order, labels on the visible gap. Reproduces the
  hand-built trial swimlane exactly.
- Source format: `kind: "decision"` (diamond), `step` on nodes and edges,
  `layout`, `at`, `span`, `lane`. `check.py` matches diamonds and steps.
- **Where diagrams live**: the project folder they were requested from;
  otherwise `~/Documents/cklph-diagrams/`, also published as a Claude artifact.
- `test-tools.py`: 30 outcome tests for scaffold, layout, export, decisions and
  steps. In `verify.sh`.

### Changed

- Every diagram is exported as part of finishing it (SVG + PNG; GIF + MP4 when
  animated). Export used to be "manual only".
- The node treatment table is written in tokens (`fill="var(--ink)"
  fill-opacity="0.05"`), so following it literally passes the a11y lint.
- `build-examples.py` builds its pages through `scaffold.py`: one page shell.

### Fixed

- Arrowheads scaled with stroke width (a 2px accent line got a doubled head):
  every marker is `markerUnits="userSpaceOnUse"`.
- Legends stacked a second rule on a diagram's last full-width rule.
- `diagram-source.md` told authors to escape `<` as `<` (should be `\u003c`).

## [3.3.1] — 2026-10-01

### Fixed

- **Reinstalling could delete or overwrite a client brand.** `install.sh`
  replaced the installed copy wholesale, so a brand onboarded straight into it
  was deleted and a local edit to a brand file was overwritten. It now carries
  installed-only brand files across, and refuses to install while a brand file
  differs between the two copies until `--brands-from installed|repo` says
  which wins.

## [3.3.0] — 2026-10-01

Layout rules adapted from Archify's authoring contract, enforced on the source
before anything is drawn.

### Added

- **Placement recipe** (`layout-budget.md`): main path first, every other edge
  classified (branch/store, return, second entrance, fan-out), each gap
  budgeted from the label that crosses it, boxes sized from their text.
- **Source-time layout checks** in `diagram_source.py`: text fit (per-character
  width estimate, wide glyphs 1em), arrow label on a node or on its own line,
  segments under 16px, attach points under 8px apart. Warnings for attach
  spacing under 12px, attach order that crosses at the box, detours and more
  than three bends.
- `label_mask_width()`, one formula shared by the drawing and the checker.
- Connector rule 4 now orders attach points by where each line goes.
- `test-check.py`: 24 planted-defect cases plus 3 warning cases.

### Fixed

- `check.py` crashed with a traceback when headless Chrome hung. The probe now
  retries once and reports `probe-failed` as a failed gate.
- The proof generator drew every arrow-label mask at 48px whatever the text.

## [3.2.1] — 2026-10-01

### Fixed

- **The claude.ai upload was rejected** ("Zip contains too many files (maximum
  200)"): `install.sh --bundle` packed 262 files. The bundle now keeps one
  inherited example per type (the light variant; they are layout reading, never
  the copy path) and still ships every template, reference, script and brand:
  151 files. The build fails, writing nothing, if a bundle ever exceeds 200.

## [3.2.0] — 2026-10-01

Source-first diagrams and a real-browser gate. Ideas borrowed, adapted, from
[`tt-a1i/archify`](https://github.com/tt-a1i/archify) (MIT); record in
`FORK-NOTES.md` § Lessons from Archify.

### Added

- **Diagram source** (`references/diagram-source.md`). Every diagram is a JSON
  record of its content *and* placement, written before drawing and read back
  on every edit; the HTML is drawn from it and embeds a copy. Claude is the
  renderer; there is no renderer program. `diagram_source.py` validates it
  (strict fields, stable ids, sound geometry: no diagonals, no edge through a
  node, no stacked edges, no overlapping nodes), embeds it, matches it against
  the drawing, and diffs two versions by id — refusing when they share no id.
- **`check.py`**: one verdict per diagram. Gates source → embed → match → a11y
  → safety → browser, stopping at the first failure, at most eight findings,
  each with what was measured and a fix.
- **`browser_check.py`**: headless Chrome, stdlib only, at 1440px and 375px:
  rendered text size, text spilling out of boxes, overlapping text, labels on
  nodes, clipping, sideways page scroll. A missing Chrome is "skipped", never a
  pass.
- **`test-check.py`**: 19 planted-defect cases plus a clean baseline, each
  asserting the gate and code that catches it. In `verify.sh`.
- One folder per request (`diagrams/<type>-<slug>-<timestamp>/`), never
  overwritten; updates get a new folder seeded with the old source.
- Repair rules (fix the source first, gate order, two rounds then report) and
  truthful hand-over reporting (checks passed vs browser ran vs actually viewed).
- Logo provenance rules in `primitive-icons.md`.

### Fixed

- **Text shrank below 12px on phones.** The proof diagrams scaled to a 375px
  screen (labels at 6.7px) while `lint-a11y.py` passed them, because it assumes
  the declared render width. The SVG now holds its width in a scrolling
  container, and the browser gate measures the real size.
- `verify-geometry.py` ignored 16px label masks, so it checked nothing on
  this fork's own output.
- **Five logos had no licence.** Hop, Pentaho, Dagster, SAS and Stata were
  fetched straight from vendor sites and logo CDNs, marked "verify license
  before use", and never verified, while this public repo redistributed them.
  Stata is replaced by Devicon's MIT `stata-original-wordmark`; the other four
  have no licensed version in Simple Icons or Devicon and are removed (label
  those products in text). `build-icons.py` now refuses direct-fetch sources.

## [3.1.0] — 2026-10-01

Synced with upstream [`cathrynlavery/diagram-design`](https://github.com/cathrynlavery/diagram-design)
@ `57148ac` (2.6.46), 123 commits past the fork point. Full record, including
what was skipped and why, in `FORK-NOTES.md` § Upstream sync.

### Added

- **14 visual types** (27 → 41): polar, waterfall, treemap (+ marimekko),
  heatmap, Sankey, fishbone, Wardley map, kanban, user journey, deployment,
  dependency graph, UML class, story map, database schema. Plus slopegraph,
  ridgeline, streamgraph and bump (line), dumbbell (bar), bubble and beeswarm
  (scatter) variants, and 73 example files.
- **Semantic patterns** (`semantic-patterns.md`): pick a behavioural pattern
  before the layout type. SKILL.md §3 now routes through it.
- **Accessible motion**: `animation.md` and `template-motion.html`, ported to
  the brand-token vocabulary.
- **Excalidraw import**: `excalidraw_extract.py`, `import-excalidraw.md`, and
  the `import-excalidraw` command and prompt.
- **`export_svg.py`** standalone SVG exporter and the `--registry` metadata
  sidecar (`export-registry.md`).
- **`self_check.py`**, which an installed skill runs on its own output.
- `print-a3-landscape` size preset; "confirm before drawing" step (§3), which
  here also states the resolved brand.
- `verify.sh` steps 4–5: self-check and SVG-export checks on every rendered
  brand file, template lint, label geometry, the motion contract, and 14
  per-type data-contract verifiers over the inherited examples.
- SKILL.md §13 (Accessibility) and §14 (Cognitive load), cited since 3.0.0
  but never written.
- **Project brand marker.** A `.cklph-diagram` file (`brand: <slug>`) at a
  client repo's root pins its brand; `brand-tokens.py --resolve --from <dir>`
  reports it. Precedence: brand named in the request → marker → house brand.
  Unlike upstream, a malformed marker or one naming a missing/stub brand is
  refused, never ignored — ignoring it would fall back to house colours. The
  search stops at the git root. `scripts/test-brand-marker.py` (23 cases, in
  `verify.sh`) covers hostile content and the search boundary.

### Fixed

- **SVG export shipped the wrong brand's fonts.** Upstream's exporter
  hardcoded its own Google Fonts import; it now uses the source page's link.
  `scripts/verify-export.py` asserts the outcome.
- **Template arrowheads and backgrounds ignored the brand.** The static
  templates' markers and background rect still carried upstream hexes.
- **Templates failed their own linter** (no prose-alternative slot, no
  `data-render-width`). `template.html`, `template-dark.html` and
  `template-motion.html` now lint clean and are gated.
- `self_check.py` rejected every brand-rendered file (URLs in provenance
  comments, the font `preconnect`).
- Templates scroll locally on narrow screens instead of scrolling the page,
  and print without clipping (from upstream).

### Changed

- SKILL.md detail moved to `primitives-core.md` and `layout-budget.md`, as
  upstream did; their snippets are rewritten in brand tokens at the 12px floor.

## [3.0.0] — 2026-08-13

First public release. Forked from
[`cathrynlavery/diagram-design`](https://github.com/cathrynlavery/diagram-design)
@ `3c5c34b` (MIT).

### Added

- **Multi-brand token registry** (`references/brands/`), resolved per request,
  replacing upstream's single global `style-guide.md`. Ships `cklph` (house),
  `_default` (neutral editorial), `_template`, and `_example-stub`.
- **The refusal path.** A named client whose brand file is missing, still a
  stub, or still contains `TODO`s stops the run instead of falling back to house
  colours. `scripts/verify.sh` asserts the non-zero exit rather than trusting the
  error message.
- **Mechanical accessibility.** Rules A1–A8 in `references/accessibility.md`,
  enforced by `scripts/lint-a11y.py`, which fails the build. Includes a 12px
  floor measured against *rendered* px, a mandatory non-colour cue for every
  colour distinction, and a required prose alternative.
- **Cognitive-load rules** C1–C9 — predictable grammar, one reading order, a hard
  node ceiling, no crossing lines.
- **Categorical / sequential / diverging scales** per brand, each AA-verified,
  with monotonic-lightness and step-separation checks in `scripts/colorlib.py`.
- **CI** (`.github/workflows/verify.yml`) running the same `./scripts/verify.sh`
  a developer runs locally.
- `NOTICE` recording full provenance and bundled icon-set licences.

### Fixed

Found while preparing the fork for publication:

- **Templates spoke a different token vocabulary than the brand system.**
  `assets/template*.html` — the files `SKILL.md` §10 tells you to copy as step 1
  of every diagram — defined `--color-paper` / `--color-ink` / `--color-accent`,
  while `brand-tokens.py` emits `--paper` / `--ink` / `--accent`. Copying a
  template and resolving a brand produced a file where *none* of the brand's
  tokens resolved, and the diagram silently rendered in upstream's palette —
  precisely the failure the refusal path exists to prevent, sitting in the
  default path.
- **Fonts ignored the brand file.** `build-examples.py` selected typefaces with
  an `if slug == "cklph"` branch, so every other brand rendered in Geist and
  Instrument Serif regardless of its Typography table. `brand-tokens.py` now
  parses that table and emits `--font-display` / `--font-sans` / `--font-mono`,
  and a `live` brand naming no faces fails `--check`.
- **Every `commands/*.md` reference link was broken** — they pointed into
  `skills/diagram-design/`, which does not exist in this fork.
- **`SKILL.md` contradicted itself**: the §9 taste gate asked "No JetBrains Mono
  anywhere?" while §5 established it as the house mono. The check now tests the
  rule (mono is for technical content) rather than the typeface.
- **`scripts/verify.sh` was not executable**, so the CI step `run:
  ./scripts/verify.sh` could never have run.
- `install.sh` pruned `__pycache__` and then recreated it in its own
  verification step, shipping a stale bytecode cache with every install.
- `prompts/*.md` referenced a different agent product by name.

### Removed

- `scripts/lint-skin.py` and its baseline. It enforced the deprecated single-skin
  `style-guide.md` palette, which in a multi-brand fork is not merely dead but
  inverted — it would flag correctly brand-resolved colours as violations.
  Superseded by `lint-a11y.py`.
- Client brand files. Three real client brands existed in the pre-publication
  working copy; they and the notes assessing those clients' sites were removed
  before publication, and `.gitignore` now keeps the brands directory clear of
  everything except the four shipped files.

### Known limitations

- The inherited `assets/example-*.html` files predate these accessibility rules
  and all fail the lint — see [#1](https://github.com/Chykalophia/cklph-diagram-skill/issues/1).
  The three `template*.html` files a user actually copies are fixed.
- `lint-a11y.py` rule A2 misreads numeric HTML entities as untokenised colours —
  see [#3](https://github.com/Chykalophia/cklph-diagram-skill/issues/3).
- Upstream's connector rules (§6) are mandatory prose with no routing engine
  behind them; C4 ("no crossing lines") remains a human-checked rule.

[3.0.0]: https://github.com/Chykalophia/cklph-diagram-skill/releases/tag/v3.0.0
