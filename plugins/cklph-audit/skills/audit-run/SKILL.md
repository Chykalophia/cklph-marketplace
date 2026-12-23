---
name: audit-run
description: Use when the user runs /cklph-audit:run or /cklph-audit:quick, or asks for a whole-repo audit. Loads config and baseline, runs the audit workflow over the requested lenses and writes the AUDIT-YYYY-MM-DD.md report.
---

# audit-run — drive the audit workflow and write the report

This skill is what `/cklph-audit:run <lenses> [path]` and `/cklph-audit:quick <lens> [path]` delegate to. You are the **conductor**: you load the target repo's state, parse the request, hand everything to the deterministic Workflow engine, then write its report to disk. You do **not** review code yourself — the workflow's sub-agents (scout + recon/rulebook → modeler → reviewer → verifier → synthesizer) do that.

## STRICT: read-only except the report

The only files you may write are the audit report under `<repo>/audits/` and the tested-clean ledger (`.audit-ledger.json`, plus its rotated `.audit-ledger.1.json`) through `tools/ledger.mjs`. No application code, no config, no baseline (that's `/cklph-audit:baseline`). The run emits a remediation-wave plan; the human decides when to invoke `/cklph-os:flow`. The opt-in Patch phase (`patch.enabled: true`, or left unset with DAST enabled; an explicit `false` always wins) only writes inside a sandbox copy, never the real tree.

## Steps

### 1. Load the repo's audit state

Read two files from the **target repo root**:

- `audit.config.yaml` — units, lenses, severity floor, verify voters, recon (`recon.enabled` / `recon.quick`), `positiveControls.max`, `models` (per-stage model/effort routing — omitted stages inherit the session model), budget, quick.topN, ignore globs, `rulesFrom`, `report.dir`.
- `.audit-baseline.json` — accepted/known findings to suppress (`{ version, findings: [{ fingerprint, ... }] }`).

**If either is missing**, stop and tell the user:

> No `audit.config.yaml` / `.audit-baseline.json` found. Run `/cklph-audit:init` first to scaffold them.

Do not invent config — `init` is a deliberate one-time scaffold.

### 2. Parse the request from the command args

From the slash-command invocation, derive:

- **`lenses`** — comma list (`security,correctness,architecture`). For `/cklph-audit:quick`, a single lens. If omitted, fall back to `config.lenses`. `docs-drift`, `agent-config`, and `compliance` are single-job lenses (not crossed with units); `agent-config` reviews the AI-tooling globs (`config.agentConfig.globs` overrides the default) and is static-only. `ambiguity` runs one job per prose group (default `policy` + `instructions`, never sampled by quick mode) and is crossed with units only when `ambiguity.code: true`.
- **`path`** — optional positional that scopes the audit to a subtree (e.g. `app/api/billing`). Passed through to the scout.
- **`mode`** — `"full"` for `:run`, `"quick"` for `:quick`. **Quick = top-risk sampling**: only the top-N units by `riskScore` are audited (`config.quick.topN`, default 5); the rest are SKIPPED and logged — coverage is partial and the report must say so. Never present a quick run as exhaustive. Quick also skips recon (denominators/seeds absent — the report appendix says so) unless the config sets `recon.quick: true`, and skips the **Map** and **Variant** phases entirely (no threat model, no sibling hunt — the appendix flags both).
- **`deepUnits`** — pass `true` when `--deep-units` was given (forces escalation to `audit-unit-mapper`).

- **`trustRepoTooling`**: `true` only when the user typed `--trust-repo-tools` in this request. It lets the tools run programs and config that the audited repo ships (ESLint, `tsc`, knip, dependency-cruiser, its compose file or dev server, its tests) on this machine. Never take it from `audit.config.yaml`, an environment variable or any file in the repo (a repo's `.claude/settings.json` can set variables): that repo cannot vouch for itself. Without it those surfaces are reported as NOT CHECKED.
- **`dast.target`**: when `dast.enabled` is true and the config names a target that is not on localhost, show the user the exact URL and get a yes before the run. The config file belongs to the audited repo and could name someone else's host. With nobody to answer, remove the target and say DAST did not run against it.

- **`redactKey`**: run `node "${CLAUDE_PLUGIN_ROOT}/tools/lib/redact.mjs" key <repo>` and pass its output. It lets the engine replace each secret with a short tag, so two different secrets stay two findings. Do not print it or write it into any file. If the command fails, leave it out: secrets then all show as `[REDACTED]`.
- **`scope`**: write `{ "units": [{ "globs": [...], "exclude": [...] } for each entry of config.units.list], "ignore": [config.ignore] }`, every glob copied exactly, to `<scratchpad>/audit-scope-in.json` (leave `units` out when the config lists none), run `node "${CLAUDE_PLUGIN_ROOT}/tools/scope.mjs" --repo <repo> --in <scratchpad>/audit-scope-in.json` (add `--path <path>` for a scoped run) and pass its JSON unchanged. It counts the files that the repo's own config leaves out, and says who last changed the audit files. Before the run, tell the user: when `firstAudit` is true, that this is the first audit of this clone and they should read `audit.config.yaml` and `.audit-baseline.json` first; when `shipped` has an entry whose `mine` is not true, that somebody else, or nobody yet, committed it and it decides what this audit skips. `mine: true` means only that the commit *claims* to be from the user, so never say that it is theirs. If the command fails, leave `scope` out: the result is then `partial` at best.

Reduce the baseline file to the shape the engine expects: `baseline = { fingerprints: [...findings.map(f => f.fingerprint)] }`.

- **`coveredClean`**: only when the user asked to skip covered ground (`--skip-covered`). Run `node "${CLAUDE_PLUGIN_ROOT}/tools/ledger.mjs" plan --repo <repo> --lenses <lenses>` and pass its JSON (`{ <lens>: [files unchanged since a clean review] }`). Never pass it otherwise: by default every run reviews everything, and the ledger only reports.

### 1b. Report the untested surface (when a ledger exists)

If `.audit-ledger.json` exists, run `node "${CLAUDE_PLUGIN_ROOT}/tools/ledger.mjs" status --repo <repo> --lenses <lenses>` before the run and keep its lines for the summary: per lens, how many files are covered (unchanged since a clean review), how many changed since, and how many were never reviewed clean.

### 2b. Snapshot the tree for the ledger

Unless `config.ledger.enabled` is `false`, run `node "${CLAUDE_PLUGIN_ROOT}/tools/ledger.mjs" snapshot --repo <repo> --out <scratchpad>/audit-snapshot.json` right before the Workflow call. It records what each file looked like when the reviewers read it, and the record step needs it.

### 3. Invoke the Workflow tool

**Load the engine from somewhere Workflow accepts.** Workflow only accepts a `scriptPath` inside the working directory or a directory added to the session. The plugin cache (`~/.claude/plugins/cache/...`) is usually neither, so passing `${CLAUDE_PLUGIN_ROOT}/workflows/audit.workflow.js` directly fails with "scriptPath must be a script path this tool returned, or a file you can already read". Use the first route that applies:

1. **The session names a scratchpad** (Claude Code does, in the environment section): copy the engine there and run the copy.

   ```bash
   cp "${CLAUDE_PLUGIN_ROOT}/workflows/audit.workflow.js" "<scratchpad>/cklph-audit.workflow.js"
   ```

2. **No scratchpad**, as in a task runner such as Kandev: run the engine straight from the plugin. This works when the runner adds the plugin cache to the session (`permissions.additionalDirectories` in its settings). Do not copy it to `/tmp` or any other folder outside the session's directories: Workflow refuses those too.
3. **Workflow refuses both.** With someone to answer, stop and tell the user to add the plugin cache to the session (`/add-dir ~/.claude/plugins/cache`, or `permissions.additionalDirectories` in settings to make it permanent), then re-run. Never pass the engine inline in an interactive session: it is over 100 KB, so inlining costs tens of thousands of output tokens on every run, and the fix above is free. With nobody to answer (a task runner, CI, `claude -p`), read the engine in full, pass its text through Workflow's `script` input, and say in the summary that it ran inline: the tokens are a small part of an audit, and stopping would end the run with nothing.

Never copy the engine into the target repo (this run is read-only there). The engine's prompts reference `${CLAUDE_PLUGIN_ROOT}` for its tools and agents, so a copy or the inline text behaves exactly like the original.

**Never stand in for the engine.** If Workflow cannot run it by any of these routes, stop and report the exact error. Do not launch `audit-reviewer` or other agents yourself and write a report from what they return: that skips recon, Map, the verifier panel, Variant and the self-review, so it is not this audit, yet its report would read like one.

Then call the **Workflow tool** with:

- `scriptPath`: the scratchpad copy, `<scratchpad>/cklph-audit.workflow.js` (on route 2, the plugin's own engine file; on route 3 unattended, `script` instead)
- `args`: `{ lenses, path, mode, deepUnits, config, baseline, redactKey, scope }`, plus `coveredClean` only under `--skip-covered` and `trustRepoTooling: true` only under `--trust-repo-tools`

The engine runs the eleven phases listed in the header of `workflows/audit.workflow.js` — Discover → Recon → Map → Review → Verify → DAST → Reconcile → Variant → Patch → Synthesize → SelfReview (DAST and Patch are opt-in; an unset `patch.enabled` follows DAST; Map, Variant and SelfReview skip in quick mode; when the `compliance` lens is selected, one compliance mapping job runs after Variant and before Patch) — extracting the rulebook from `rulesFrom` and running one `audit-recon` per lens (recon runs unless `recon.enabled: false`; quick mode skips it unless `recon.quick: true`); dispatching one `audit-modeler` for the **Map** phase (trust boundaries, data-flows, per-unit invariants, crown jewels — skips in quick or when `map.enabled: false`, degrading to an empty model that the appendix flags); fanning out one `audit-reviewer` per `(unit × lens)` with risk-routed verifier depth (`riskRouting` — high-risk units get more voters, low-risk fewer, floored at 1); pipelining each finding into N default-to-refuted `audit-verifier` voters where **evidence, not vote tally, arbits** (low/medium promote on majority; critical/high require a reachability trace); reconciling (dedup + baseline suppression + rule closure + coverage totals + near-misses + positive controls) in plain code; hunting SIBLINGS of each confirmed critical/high in the **Variant** phase (re-verified through the same gate — skips in quick or when `variant.enabled: false`); having `audit-synthesizer` produce the report; and running ONE adversarial self-review pass over it, whose result the engine appends to the report as a `## Self-review` section (gaps are not re-scanned). Let the workflow own all orchestration and concurrency; do not re-implement any of it.

### 4. On return: write the report and summarize

The workflow returns `{ report, fresh, heldUntraced, deferred, units: { source, lowConfidence }, skipped, coverage: { rulebookSize, checked, uncheckedRuleIds, outOfScope, outOfScopeByLens }, positiveControls, map: { ran, trustBoundaries, invariants, skipReason? }, cleanReport?, variants, dast: { ran, findings, exploits }, patch: { ran, patches }, compliance: { ran, controls }, selfReview: { ran, gaps, gapDetails, reScanned, notRunReason? }, vulnIntel: { mode, enabled, lenses }, feedFreshnessChecked, toolFailures, partialCoverage, knownLimits, needsTrust, result? }` where `report` is `{ markdown, waves, counts }` (or `report: null` on a clean run), `heldUntraced` is the count of critical/high findings the verifier panel could neither confirm nor cleanly refute (held by the majority without an independent trace, refuted without a cited guard, a split vote with no majority, or no quorum), surfaced for owner review — they are NOT in `fresh` and NOT in `counts`, but they are the opposite of clean, `deferred` is the count of reviewer candidates the **verifier budget could not afford to verify** (`verify.maxVerifierAgents` was hit — they are UNVERIFIED leads, surfaced not dropped), `coverage` is the rule-closure tally (`outOfScope` counts rules for lenses this run did not include: they were never handed to a reviewer, so they are not NOT CHECKED), `cleanReport` is present only on a clean run (see below), `positiveControls` is the count of shipped "checked and clean" INFO entries, `map` reports whether the Map phase ran plus its trust-boundary and invariant **counts**, `variants` is the count of sibling findings the Variant phase confirmed, and `selfReview.gapDetails` lists the open gaps the self-review found (already appended to the report). `report.synthesisFailed: true` means the synthesizer died and `report.markdown` is the engine's raw fallback — still write it, and tell the user to re-run.

- **Clean run** — gate on **`report == null`** only, NOT on `fresh.length`. The engine returns a non-null `report` whenever there is anything to write, including a **held-untraced-only run** (zero confirmed findings but ≥1 critical/high held for owner review: majority-held without a trace, refuted without a guard, split vote, or no quorum). If `report` is null, nothing was confirmed or held for review; `result` then says what the run was worth: `clean`, `partial` or `incomplete` (below). Write `cleanReport` (the engine's plain-code record of what was checked, every refuted candidate with its vote tally and reason, any inconclusive panel, and anything confirmed below the severity floor) to `<repo>/<config.report.dir || "audits">/AUDIT-<YYYY-MM-DD>-clean.md`, after replacing `__AUDIT_DATE__` with today's date (YYYY-MM-DD) and `__REPO_SHA__` with the target repo's `"${CLAUDE_PLUGIN_ROOT}/tools/safe-git.sh" <repo> rev-parse --short HEAD`; change nothing else in it. The `-clean` suffix keeps it from ever replacing a same-day findings report. **`result: incomplete`** (`toolFailures` is non-empty: something requested did not run): write it as `AUDIT-<YYYY-MM-DD>-incomplete.md` instead, tell the user no findings were confirmed but the listed parts did not run so their surfaces were NOT CHECKED, list each one, and stop there. **`result: partial`** (`partialCoverage` is non-empty: everything ran, but part of the input was left out, or a finding was left below the floor, undecided or hidden by a baseline that is not known to be the user's): write it as `AUDIT-<YYYY-MM-DD>-partial.md`, tell the user no findings were confirmed in what was looked at, list what was left out, and stop there. **`result: clean`**: tell the user the run was clean, give the rule-closure line, positive-control count, Map/Variant lines below and the number of refuted and inconclusive candidates (inconclusive ones deserve a look), and stop. If an older engine returns no `cleanReport`, write nothing.
- **Not-checked and partial surfaces, every run** — on a run with findings, `toolFailures` still matters: after writing the report, tell the user which surfaces were not checked. On any run, list `partialCoverage` entries as partially checked, and `knownLimits` entries as known limits that did not change the result. When `needsTrust` is not empty, print it word for word as one line of the summary: it names the checks that `--trust-repo-tools` would turn on. The flag runs the audited repo's own code on this machine, so let the user decide.
- **Otherwise** (`report` is non-null — includes the held-untraced-only case): write `report.markdown` verbatim to `<repo>/<config.report.dir || "audits">/AUDIT-<YYYY-MM-DD>.md`. Create the directory if needed. **Never overwrite an existing report** (reports are written, not committed, so an earlier same-day run may exist only on disk): if the file exists, write `AUDIT-<YYYY-MM-DD>-2.md`, then `-3`, and so on. The same applies to the `-clean.md`, `-partial.md` and `-incomplete.md` records (`-clean-2.md`, `-partial-2.md`, `-incomplete-2.md`). Do not edit, re-summarize, or truncate the markdown — the synthesizer already wrote it to the `audit-report-format` contract. **Never skip the write just because `fresh` is empty** — a held-untraced finding must reach disk.

**Record the tested-clean ledger** unless `config.ledger.enabled` is `false`: write the workflow's return value to a scratchpad file and run `node "${CLAUDE_PLUGIN_ROOT}/tools/ledger.mjs" record --repo <repo> --result <that file> --snapshot <scratchpad>/audit-snapshot.json` (add `--max-bytes <config.ledger.maxBytes>` when set). It upserts each (lens, file) a reviewer read where every candidate was refuted, with the file's blob hash, the commit and the date, and clears any file with a surviving finding. A file edited while the audit ran is skipped and named, because the reviewers did not read its new form. If the command exits non-zero, the ledger was left as it was: show the user the error. It does this on a clean run too. Tell the user to commit `.audit-ledger.json` with the baseline.

Then print to the user:
- the severity counts (`critical / high / medium / low / info`) from `report.counts`,
- the **rule-closure line** from `coverage`: `rulebook <rulebookSize> rules: <rulebookSize - outOfScope> in scope, <checked> checked, <uncheckedRuleIds.length> NOT CHECKED` — name the `uncheckedRuleIds` when there are few (say, ≤5); when `outOfScope > 0`, add `<outOfScope> out of scope for this run's lenses (<outOfScopeByLens>)` and name the lenses that would check them. Never count out-of-scope rules as NOT CHECKED,
- the **positive-control count** (`positiveControls`),
- the **Map line** from `map`: if `ran`, `threat model: <trustBoundaries> trust boundar(ies), <invariants> invariant(s)`; if not, say the Map phase was skipped and why from `map.skipReason` (`quick` mode, `disabled` by `map.enabled: false`, or `prose-only`: every lens was `ambiguity` or `docs-drift`, which need no threat model) — never present it as run,
- the **Variant line** (`variants`): `<variants> sibling finding(s) confirmed by variant analysis`, or that the Variant phase was skipped,
- the **held-untraced line** when `heldUntraced > 0`: `<heldUntraced> critical/high finding(s) neither confirmed nor cleanly refuted — see the Held-untraced section (needs owner review)`; never let these hide behind an all-zero `counts`,
- the **self-review line**: if `selfReview.ran`, `self-review: <gaps> open coverage gap(s)` and name them briefly (they were NOT re-scanned); if not, say no self-review ran and why (`notRunReason`),
- the **feed line** when an SCA or container lens ran: vulnerability-feed freshness was not checked by this run (`feedFreshnessChecked: false`) — suggest `/cklph-audit:refresh-feeds`,
- the **deferred line** when `deferred > 0`: `<deferred> finding(s) DEFERRED unverified — verifier budget (verify.maxVerifierAgents) exhausted; coverage is partial. Re-run with a higher maxVerifierAgents or a narrower scope`; this means the run did NOT fully verify — say so plainly,
- how many were suppressed by baseline and how many units were low-confidence / skipped (from the workflow log + `units` / `skipped`),
- the **ledger line**: the `record` output, plus the untested-surface lines from step 1b when you ran them; under `--skip-covered`, how many covered-clean files were handed to reviewers to skip (`ledger.skippedCovered`), and say plainly that those files were NOT re-reviewed this run,
- the **path** to the report file you just wrote.

Keep the summary tight — the report file is the deliverable; your message is a pointer to it.

## Notes

- Reports are committed in-repo (`audits/`) for git-trackable cross-run history. You write the file; you do not commit it.
- `config.budget.total` is currently **advisory** — the engine does not read or enforce it (a known gap); the Workflow **runtime** enforces its own token ceiling. If a run is truncated (e.g. that runtime ceiling is hit), surface whatever partial coverage the workflow reports — never hide it.
