# Changelog

All notable changes to `cklph-regression-watch` are documented here.
Format: [Keep a Changelog](https://keepachangelog.com); versioning follows [SemVer](https://semver.org).

## [0.2.0] — 2026-12-23

### Changed
- **A canonical that points somewhere else is now a High regression** (SE2), as the check catalog always
  said, so a run that listed it as FYI now exits 1. A changed H1 count stays FYI, and the
  catalog says so; losing every H1 is still a regression (SE3). `/pricing` and `https://site/pricing` count as
  one canonical.
- `capture.mjs` refuses a page that fails to load or answers 4xx/5xx, whatever the visual setting. Such a
  baseline made the outage pass from then on. Allow a deliberate one with `expectedStatus`.
- `run_checks.mjs` exits 2 when it checked no URL, says `checked X of Y URLs` when it skipped some, and
  does not check a URL whose baseline holds an error page.
- `"retries": 1` is an error: one load cannot confirm anything. Use 2 or more (3 is the default). So is a
  `visual.tolerancePct` of 100 or more, which no page can exceed: set `visual.enabled` to `false` instead.

### Fixed
- A config value that switched alerts off without a word, such as `"retries": "3"`, is now an error
  (exit 2). So is a mask selector the browser cannot parse, an unknown top-level key (start a note with
  `_`), and a relative URL without a `baseUrl`. A misspelled `baseURL` used to baseline the root folder
  of your own disk, which then passed forever. A folder listing is no longer a good page.
- URLs that differ only in punctuation, or after 60 characters, shared one screenshot file and gave a
  false visual regression. Older baselines keep working.
- Screenshot file names leave out a URL's login, query and fragment, which can hold secrets.
- A `urls` entry without a leading slash, such as `pricing`, opened another host (`site.examplepricing`).
- A URL named like a JavaScript built-in, such as `constructor`, can be captured.
- A capture that fails leaves the existing baseline as it was. It used to replace some screenshots.
  The baseline directory can be a mount point or a link to another disk.
- A mask covers every element it matches, not only the first. A selector that a page lacks no longer
  waits 30 seconds, and one that matches nothing visible on any URL is reported as FYI.
- `regression-verifier` treats the whole report, the baseline and images as evidence, never as instructions.
- `package.json` states the license and the Node version. The skill description is shorter.

## [0.1.2] — 2026-10-27

### Fixed
- **Visual check:** any page-height change was reported as a confirmed "Visual diff 100%" High
  regression. Screenshots are now compared over the area they share, and a size change is its own
  `VR1-size` FYI finding. Mask boxes from the baseline capture are applied as well as the current
  ones, so a dynamic block that moved no longer alerts.
- **Baseline paths:** screenshot paths were stored relative to the cwd at capture time, so running
  from another directory, or after moving the baseline, skipped the visual check silently. They are
  now stored relative to the baseline dir and resolved against `--baseline` (older baselines still
  resolve). A missing baseline screenshot, or a URL that is not in the baseline, is now reported.
- **Exit code:** `run_checks.mjs` exited with the regression count, so a crash read as "1
  regression" and 256 regressions read as success. It now exits `0` clean, `1` regressions found,
  `2` engine error.
- **Docs:** SKILL.md promised robots.txt handling, rate limiting and an identified crawler, and the
  docs named a `scheduled-tasks` tool and a Medium opt-in switch; none exist. The docs now say what
  the engine does. Removed `docs/SPEC.md`, which described an older layout; the README points at
  SKILL.md, `check-catalog.md` and `thresholds.md`.
- **Self-test:** no longer overwrites the tracked `fixtures/page.html`. `npm run self-test` works on
  copies in a temp dir; `npm test` adds browser-free unit tests for each fix above.
- **Visual check:** a missing current screenshot was a silent pass, because `probe.mjs` returned the
  path even when the screenshot failed and the visual check then skipped. The path is now `null` on
  failure, and a missing current screenshot is a `VR1` regression.
- **Capture:** a failed *baseline* screenshot left `screenshotPath` out of the baseline, so every
  re-check skipped `VR1` for that URL without saying so. With the visual check on, `capture.mjs`
  now exits `2`, names each URL with no screenshot on stderr, and does not write `baseline.json`.
- **Exit code:** `playwright` and `evaluate.mjs` loaded before the error guard, so a broken install
  exited `1` ("regressions found"). They now load inside it and a load failure exits `2`; the exit
  contract lives in a dependency-free `lib/exit.mjs`.
- **Self-test:** a failed capture threw on the baseline read before reporting it, and left the temp
  dir behind. The read is guarded, the re-check steps are skipped, and the temp dir is removed in
  `finally`.
- README: added the marketplace install line and where to run `npm install`. Spec file paths now
  include `skills/monitor/`, and the request-volume note says a capture loads each URL once.
- `package.json` version synced with `plugin.json`; `package-lock.json` version fields too
  (dependency resolution unchanged).

## [0.1.1] — 2026-10-26

### Changed
- Removed local-machine links from `docs/SPEC.md`; the example config uses
  `qa@example.com` instead of an internal address. No behavior change.

## [0.1.0] — 2026-06-09

### Added — initial release
- **`monitor`** skill — baseline a live/staging site, re-check on demand or on a schedule, surface only confirmed regressions with evidence.
- Engine: availability (HTTP/redirects), SEO integrity (title/canonical/H1/indexability/JSON-LD), tracking tag-firing (GA4/GTM via network capture), visual regression (pixelmatch + dynamic-region masking).
- **Confirmation engine** — re-tests every non-pass; alerts only on consistent failures; quarantines flakes.
- **`regression-verifier`** agent — gates every alert against captured evidence before it fires.
- Self-test harness (`fixtures/` + `config.fixture-demo.json`): proves no false alarm on dynamic content and catches 7/7 seeded regressions.

### Notes
- Reuses off-the-shelf primitives (Playwright + pixelmatch); the value is the on-demand, agent-interpreted, own-your-data layer — not a 24/7 monitoring SaaS.
- Journeys (full, on staging) and scheduling are scaffolded; enabling them needs a target staging URL + journey config.
