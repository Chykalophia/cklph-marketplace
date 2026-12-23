# Changelog

Marketplace-level changes only: plugins added or removed, catalog and repo layout. Each plugin keeps
its own version history in `plugins/<name>/CHANGELOG.md` (cklph-os included).
Format: [Keep a Changelog](https://keepachangelog.com).

## 2026-12-23

### Added
- `SECURITY.md`, `CONTRIBUTING.md`, a pull request template and `CODEOWNERS`.
- `scripts/check_catalog.py`, run in CI: fails on invalid frontmatter, a version with no CHANGELOG entry,
  a catalog description that drifted, or an unlisted plugin.
- Dependabot for GitHub Actions and npm.
- `scripts/scan-credentials.sh`, run by the git hooks and in CI: refuses known key formats.
- `commit-msg` and `pre-push` hooks: scan messages, and every commit being pushed, for client names and credentials.

### Changed
- CI runs with a read-only token, actions pinned to commit SHAs, a time limit on every job, and cancels
  superseded pull request runs.

### Security
- Lockfiles updated to clear known vulnerabilities in `vuln-intel-ext` and the rollback proof harness.

## 2026-11-26

### Added
- `scripts/scan_identifiers.py` and an opt-in `.githooks/pre-commit` that refuse a commit naming a
  client. The hashed denylist stays in `cklph-marketplace-private`; with no denylist the hook refuses
  the commit. Enable with `git config core.hooksPath .githooks`.

## 2026-11-06

### Changed
- `cklph-diagram` 3.7.2 moved in from `Chykalophia/cklph-diagram-skill` to `plugins/cklph-diagram/`,
  with its full git history. The catalog lists it by folder like every other plugin, and its
  `verify.sh` gate runs in the test workflow.

### Added
- `AGENTS.md` with the repo's comment policy, and a `CLAUDE.md` that imports it, so agents stop
  writing history, narration and commented-out code into comments.

## 2026-11-05

### Added
- `cklph-diagram` 3.7.0, listed from its own repo (`Chykalophia/cklph-diagram-skill`, a `github`
  source) rather than copied into `plugins/`. Its tests and CI stay there. Only the four committed
  brands ship; client brands live in `~/.config/cklph-diagram/brands/`.
- `cklph-youtube` 0.1.0: the `transcript` skill, ported from a claude.ai upload, with its dependencies
  moved into a private venv and offline tests run in CI.

### Changed
- `cklph-figma` 0.2.0 gains `figma-write-check` (also from claude.ai). README groups `cklph-youtube` with
  `cro-research-reporting` under "Strategy and research".
- `cro-research-reporting` 0.4.0 merges the line built in the old standalone repo
  (`Chykalophia/cro-research-reporting`) with 0.3.1/0.3.2 from here. This marketplace is now its only
  source; the standalone repo is to be archived. Its unit tests and an `evals/triggers.json` syntax check run in CI.

## 2026-10-27

### Changed
- Repo cleanup: cklph-os's version history moved from this file to
  `plugins/cklph-os/CHANGELOG.md`, like every other plugin. This file now records marketplace
  events only; the marketplace-level entries that history carried (repo rename, `cklph-nextjs`
  launch, marketplace manifest, `private/` overlay) moved here under their dates.
- Catalog: `marketplace.json` descriptions now copy each `plugin.json` verbatim (five had drifted);
  `plugin.json` owns them.
- README lists all eleven plugins, grouped, with what each pairs with; `cklph-os` gets its own
  README like every other plugin. STANDARD.md §4 describes the marketplace layout (it still showed
  the single-plugin repo) and the real install command.
- CI runs every plugin's tests, not just the cklph-os hooks: cwp, el-tools, the cklph-audit
  wrappers and engine, vuln-intel-ext (including a check that the committed `dist/` matches
  `src/`) and the regression-watch engine and self-test.
- `docs/ideas/cklph-os.md` is marked historical.
- Cleanup across the plugins touched in PRs #35–#40: see each affected plugin's CHANGELOG for 2026-10-27.

## 2026-10-26

### Removed
- Two private plugins moved out of the public marketplace.

## 2026-06-09

### Added
- `cklph-regression-watch`: on-demand site regression monitor (baseline a site, surface only
  confirmed regressions with evidence).

## 2026-06-01

### Changed
- The hosting **GitHub repo was renamed** from `Chykalophia/cklph-os` → `Chykalophia/cklph-marketplace`.
  Better reflects what it is — a marketplace hosting several plugins, not a single plugin named
  after its first child. GitHub provides a redirect from the old URL; existing marketplace
  registrations continue to work, but the canonical URL is now the new one.
- **README rewritten** to reflect the marketplace structure (one repo, several plugins) instead of
  the original "cklph-os is a plugin" framing.

## 2026-05-30

### Added
- **`cklph-nextjs` v0.1.0**: opinionated Next.js + Supabase patterns as a sibling plugin in the
  `cklph` marketplace, composing with `vercel:*` framework skills rather than replacing them.
  Install: `claude plugin install cklph-nextjs@cklph`. Its own version log is
  `plugins/cklph-nextjs/CHANGELOG.md`.

## 2026-05-29

### Added
- The `cklph` marketplace manifest (`.claude-plugin/marketplace.json`), with `cklph-os` as its
  first plugin.
- **Private overlay**: `private/` (gitignored except its README) for personal/internal/client skills,
  refs, and notes; documented the user-level private layer (`~/.claude/skills/`, `~/.claude/memory/GLOBAL.md`).

### Changed
- **Privacy:** scrubbed internal/client project names from docs (and history), generic placeholders now.
  The public repo is the shareable core.
