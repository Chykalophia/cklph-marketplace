# Changelog

All notable changes to `cklph-figma` are documented here.
Format: [Keep a Changelog](https://keepachangelog.com); versioning follows [SemVer](https://semver.org).

## [0.6.3] - 2026-12-23

### Security
- `design-md` runs the design.md linter from its own directory. `npx` prefers a copy in the project's
  `node_modules` that claims the pinned version, so a hostile checkout could run its own code. The
  directory gets a `package.json`, so npm does not pick up a copy planted in the shared `/tmp` either, and
  is removed after the run.

### Fixed
- `contrast` and `census` read an empty color part, such as `rgb(,,)`, as 0 and so as black. It is now
  an error.
- `census` stopped on the first color token it could not read. It now names the token under "Not
  checked" and compares the rest. When it can read no color token at all, it exits 1.
- `figma-audit upload` checks `--out` before the first upload and saves each URL as it arrives, so a bad
  file or a stop halfway no longer costs single-use tickets. It refuses the tickets file as `--out`. Each upload has a 60 second limit.

## [0.6.2] - 2026-11-28

### Fixed
- `design-md`'s census note claimed the MailPrism docs had drifted from their DESIGN.md (indigo
  `#4f46e5` where `#667eea` was documented). They hadn't: the tokens were copied from a local
  checkout 49 commits behind a redesign. Against the current tokens every brand color is on token.
  The note now says to take tokens from the default branch and gives the real result.

## [0.6.1] - 2026-11-26

### Fixed
- `figma-audit` no longer names a fixed ClickUp upload folder. It reads `CLICKUP_UPLOAD_DIR` from
  the server's MCP config and asks when it is unset, so it works wherever the folder lives.

## [0.6.0] - 2026-11-26

### Added
- `design-md` step 6 gets a live-site census: `scripts/census-collect.js` runs in the page and
  counts the computed colors, families, font sizes, radii and spacing it paints, weighted by how
  much of the page each covers; `scripts/census.mjs` compares that with DESIGN.md and reports
  off-token colors (with the token each sits near), near-duplicate colors, and families and sizes
  outside the scale. Radius and spacing only when DESIGN.md has those tokens, else "Not checked".
  Colors are converted to sRGB in the browser (oklab, `color(display-p3 ...)`, lab and `none`
  hues included), near-identical colors come back as one cluster, and the share cut uses the raw
  share.
  The token check went one way (is each token in the CSS?); this goes the other. The idea comes
  from senlindesign/taste-skill's site extraction; the code is our own.
- 20 tests in `tests/census.test.mjs`. Each of eleven injected bugs fails at least one, including
  checking text colors only, compositing over black, the rounded share cut and pairing rare
  colors.

### Fixed
- `contrast.mjs`, `figma-audit.mjs` (and the new `census.mjs`) exited 0 with no output when run
  through a symlinked path (macOS `/tmp`, or a plugin folder reached through a symlink), which reads
  as a pass. They compare real paths now. A test runs all three through a symlink.

## [0.5.0] - 2026-11-15

From the first real-file run (A Safe Place, Dev Hand-off page, 27 screens).

### Added
- Exceptions list: an optional list of things to leave alone, from a ClickUp task or doc, a
  Google Doc, a local file or a message, formatted or as prose. `ignore <kind>: <pattern>` lines,
  kinds text, layer, screen, component, font, color, style, collection and rule, with optional
  `for <rule>` and `because <reason>`. The `exceptions` command shows how a file parses; the agent
  rewrites prose as ignore lines and shows the list before scanning. `script --exceptions FILE`
  and `--allow TEXT` apply it. The report lists each exception with the problems it hid and flags
  any that matched nothing. `--like` carries exceptions into a recheck. Patterns ignore case, and
  a text pattern of eight characters or more also ignores spacing, since the real footer credit
  reads "Website by C H Y K A L O P H I A".
- `contact-sheet`: tiles every screenshot nine to a sheet, and the skill now checks all of them
  before publishing instead of two or three.
- `--unused-styles full|summary`.

### Changed
- Unused text styles are one row with a count by default; they are file-wide and usually used on
  other pages. `--unused-styles full` lists each, for the design-system page.
- The scan returns a compact form that `join` expands, as one plain object when it fits. The
  A Safe Place scan went from 42 KB to 24 KB to copy, and at `--max-groups 6 --max-examples 3`
  it now fits one part (29 KB) where it took two.
- Scans now carry version 2. A recheck also refuses scans made with different exceptions or
  unused-styles mode, and any scan from 0.4.0 (version 1): 0.4.0 read 0% opacity layers as
  visible, so a recheck of an unchanged file would have called those rows fixed. Run a fresh
  audit instead.
- A recheck says "Now covered by an exception" when fewer problems show in a place because an
  exception now hides some there, instead of "Fixed".
- Exceptions: `layer` no longer matches the screen name, `font` matches the whole family, a
  `color` line matches only the flagged paint, a pattern needs three characters, a quoted pattern
  (straight or curly quotes) keeps " for " and " because ", a regex may not repeat a group, and
  `text` also names hidden text layers. Counts are exact, and the report breaks them down by rule,
  flags a line that hides ten or more problems and over a quarter of everything, and tells a line
  that a line above covers from a typo. `--allow` refuses what it cannot use.
- Exceptions travel to Figma as their lines and indentation is stripped from the scan script,
  which leaves room for a 45-line list under the 50,000 character limit. `--chunk-bytes` lowers
  the part size if use_figma ever refuses one.
- Text cut for the scan never splits an emoji, which would break the hash after transport.
- Layers at 0% opacity no longer count as visible children of their frame.

### Fixed
- A layer at 0% opacity counts as hidden. Four invisible image placeholders were reported as
  11px text, an off-brand font and hardcoded greys, with screenshots boxing empty space.
- Hidden layers get a dashed outline and a caption saying they are hidden.
- Captions are cut at a word with an ellipsis; a box that is the whole section says so; the
  report says "1 more place".

## [0.4.0] - 2026-11-13

### Added
- `figma-audit`: a read-only hand-off audit of one Figma page, published as a ClickUp fix list.
  Each row links the section, gives the exact layer path, and shows a crop of the screen with the
  problem boxed in red. Problems inside components are reported once against the main component.
  A recheck adds a new doc page marking each earlier row fixed, open, improved, removed or new.
  Built from a client's feedback on a hand-made audit: links landed on tiny or deleted layers,
  "which part?" had no answer for counted findings, and there were no screenshots.
- `scripts/figma-audit.mjs` and `figma-audit-rules.mjs`: emit the `use_figma` scan, join its
  hash-checked parts (use_figma refuses returns over 48,000 bytes), check every link exists,
  render the report, plan and annotate screenshots with ImageMagick, upload them with ClickUp
  connector tickets, and diff a recheck. Zero dependencies. Tests run the emitted scan against a
  mock Figma file. Rule skips (auto-layout fill widths, icon internals, nested repeats) come from
  false positives on a real file.
- A recheck rescans with `script --like old.json` and refuses two scans made with different
  settings, so a changed threshold or a shift in the inferred brand fonts never reads as fixed.
  `report` requires the link check unless `--unchecked-links` marks a private draft.

## [0.3.0] - 2026-11-11

### Added
- `design-md`: write a client's DESIGN.md (Google's design.md format) in the client repo from the
  real token source, one file per theme or mode, lint it with `@google/design.md@0.4.0` pinned
  through npx, run the contrast check, diff against the live CSS, and re-run on token changes.
- `scripts/contrast.mjs`, the plugin's first script: a zero-dependency WCAG contrast check that
  reads a JSON pair list or a DESIGN.md's components. It composites alpha over the canvas, uses
  3:1 for large text and UI edges, and reads hex, rgb(), rgba() and oklch(). Exit 0 pass, 2 fail,
  1 bad input. Tests in `tests/contrast.test.mjs`, run in CI.

## [0.2.0] — 2026-11-05

### Added
- `figma-write-check`, ported from the claude.ai skill of the same name: confirms the edit-capable
  connector is loaded, the signed-in seat, file access, and a create-and-remove write probe before the
  first edit, then verifies every write landed. Adapted on the way in: Claude Code setup steps (the
  Figma plugin, not a Connectors page), `figma-use` loaded before the probes, a Dev seat can edit its
  own drafts, connection errors are no longer read as "no access", and writes that leave no canvas
  node (variables, styles, deletions) get their own read-back. Both probes pass the parsed `fileKey`
  (they could hit the connector's last file), FigJam and Slides URLs parse, and the write probe
  removes its frame even if the lookup throws.

## [0.1.1] — 2026-10-26

### Changed
- `figma-tokens` example uses neutral brand token names and colors. No behavior change.

## [0.1.0] — 2026-06-09

### Added
- Initial release.
- `figma-read` — URL parsing, tool order (metadata → screenshot → design_context → variable_defs),
  skipping `hidden="true"` alternates, asset download, multi-state component handling.
- `figma-tokens` — distilling colors/type/spacing into a map and binding to the target's existing
  design system (Elementor Kit globals, Tailwind/CSS vars) instead of hardcoding.
