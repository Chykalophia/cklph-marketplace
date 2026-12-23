# Regression Watch thresholds & the confirmation engine

The point of these settings is to make Regression Watch trustworthy. Too loose and it misses breakage; too tight and it cries wolf. Tune per site.

## Retries (anti-flake)
- `retries` (default 3, a whole number of at least 2): every URL with a good baseline is loaded this many times, also when nothing changed. A finding is **confirmed** only if it fails in all runs. Mixed results → **quarantined** (logged, never alerted).
- Raise to 5 for noisy/slow sites. 1 is an error: one load cannot tell a flake from a regression.

## Visual tolerance
- `visual.tolerancePct` (default 1.0, below 100; to switch the check off, set `visual.enabled` to `false`): % of changed pixels (after masking) above which VR1 is a regression. When the page size changed, the % is of the area both screenshots share, and the size change itself is a separate `VR1-size` FYI finding.
- Typical: 0.5–1.0 for stable marketing pages, 2–3 for content-heavy or animated pages.
- A confirmed real change (e.g., hero swap) lands well above this (the fixture demo shows ~29%).

## Masking dynamic regions (the false-alarm killer)
- `visual.masks`: array of CSS selectors for regions that legitimately change every load — timestamps, carousels, A/B slots, live counters, cookie banners, personalized blocks.
- Regression Watch finds every visible element each selector matches at probe time (baseline and current run) and blacks out both positions in both images before diffing. Mask the dynamic; keep watching everything around it.
- If VR1 keeps flapping, the fix is almost always "add a mask," not "raise tolerance."

## Severity → action
The engine itself never alerts; this is the policy for the alert step (SKILL.md step 5).
- Critical/High confirmed → alert.
- Medium → report-only (there is no config switch to alert on it).
- Low / "changed (FYI)" → report-only, never alerts.

## Baseline hygiene
- Capture baseline only from a known-good state. `capture.mjs` refuses a page that fails to load or answers 4xx/5xx. If a URL is meant to answer that, say so: `"expectedStatus": { "/gone": 410 }`.
- A capture that fails leaves the existing baseline as it was.
- Roll the baseline forward on every intentional, accepted change, or you'll get repeat alerts for a change you already approved.
- Keep one baseline dir per site (`baselines/<client>/`).
