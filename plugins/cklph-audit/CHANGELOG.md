# Changelog

All notable changes to `cklph-audit` are documented here. This project adheres to
[Semantic Versioning](https://semver.org/).

## 1.7.0 - 2026-12-23

### Security
- **An audit no longer runs code from the repo it audits.** `await.sh`, `deadcode.sh`, `layering.sh` and
  `dry.sh` started programs from the target's `node_modules` or loaded its config, and `iac.sh` let a
  `.checkov.yaml` in the target load Python. Every wrapper in `tools/` now follows one rule
  (`tools/lib/untrusted-target.sh`): programs come from PATH, never from inside the checkout, and target
  config is off. A check that needs the repo's own toolchain prints `NOT CHECKED` until you pass
  `--trust-repo-tools`. It is a flag only: no file in the repo can turn it on, and no environment variable,
  because a repo's `.claude/settings.json` can set those.
- **Text in the audited repo is data, never instructions.** The rule is in every agent file and in front of
  every prompt the engine sends. Only the baseline and the `rulesFrom` files can record an accepted
  exception, and a written exception alone never refutes a critical/high.
- **Git no longer runs programs that the audited repo's `.git/config` names** (file monitor, filters, diff and
  merge drivers, textconv, signature checks, ssh for a lazy fetch, submodules). The new `tools/safe-git.sh`
  accepts read commands only, with options from a fixed list, and refuses to read outside the checkout. Every
  agent and skill uses it. `safe-git.sh <repo> export` replaces the patcher's git worktree. It needs git 2.31
  or later and refuses an older one. A git config with too many filters to turn off is reported as NOT CHECKED.
- **The `.mjs` tools find git outside the audited repo too**, through one helper (`tools/lib/git.mjs`).
- **No tool reads git history or files through a `.git` file, link or `core.worktree` that leads out of the
  checkout.** The surface is reported as NOT CHECKED. A real linked worktree still works. `GIT_DIR` and similar
  variables in the shell are ignored.
- **Error messages of scanners are redacted too.**
- **`GITLEAKS_CONFIG` and `GITLEAKS_CONFIG_TOML` are ignored without `--trust-repo-tools`,** with a message: the
  audited repo can set them and hide its own secrets.
- **A `package.json` that links to a script is no longer executed** by `docsdrift.sh`.
- **Secrets are redacted, best effort,** by one filter that all tools and the engine share. Each secret becomes a
  short tag made with a key that stays on your machine, so two secrets in one file stay two findings. An
  old baseline entry still matches when the reviewer quotes the secret itself or its tag. A finding that says
  only `[REDACTED]` is never hidden by a baseline.
- **The exploit runner cannot be fooled by the target.** A PoC confirms only by printing a one-time nonce,
  so an echoed "success" proves nothing. It runs with time, memory, CPU and process limits, no
  capabilities, a non-root user and a read-only filesystem.
- **DAST scans only what it booted**, or a target you named. It used to probe a port that something else
  could be serving. Booting the repo's compose file or dev server needs `--trust-repo-tools`.

### Changed
- **A run is `incomplete` when any requested part did not run**: a dead agent, no units, a reviewer that read
  no files, too few voters, an unreadable rulebook, a failed scanner, a PoC that timed out. The
  engine writes "Not checked" and "Partially checked" sections into the report itself. A default `correctness` or `architecture` run is therefore `incomplete`
  without `--trust-repo-tools`. One line in the summary names the checks that need the flag.
- **`partial` is a new result** for a run where everything ran but something was left out or not decided: units
  dropped by `:quick`, files in no unit, `ignore` and `exclude` globs, `--skip-covered`, a tool's cap, a confirmed
  finding below `severityFloor`, an undecided vote, or a finding hidden by a baseline whose last commit does not
  carry your email. The record is written as `AUDIT-<date>-partial.md`.
- **Known limits are listed without changing the result**: files behind the config template's own three `ignore`
  globs, and `codeql` or `jscpd` when not installed. Any other `ignore` glob gives `partial`.
- **Inferred units are compared with the repo's source files**, up to 1,000 of them. A larger repo is `partial`
  until it lists its units in `units.list`.
- **The report names the repo files that steer the audit** (config, baseline, ledger), who last changed each, and
  what they left out. It warns on the first audit of a clone.
- **`patch.enabled: false` wins over DAST.** Unset still follows DAST. The config template leaves it unset.
- **`ledger.mjs record` needs `--snapshot`** from the new `ledger.mjs snapshot`, so a file edited during the
  audit is not recorded as clean. A ledger that cannot be read stops the command instead of being replaced.
- **README describes what the plugin does today.** Release history stays in this file. The design document
  for the vulnerability intelligence server moved to the repo's `docs/`.

### Fixed
- **`secrets.sh` finds secrets when it is started outside the target.** detect-secrets listed the files of the
  wrong directory and returned nothing.
- **A skip comment or ignore file in the repo no longer hides results in silence.** semgrep and gitleaks are told
  to disregard them; where a scanner cannot, the run says so. So does a file inside `.git` that hides untracked
  files from semgrep.
- **`git-hotspots.sh` reports a failed `git log`** instead of printing an empty list. It streams the log, takes any
  file name, and leaves commits of more than 200 files out of the co-change list, with a message.
- **knip, ts-prune and dependency-cruiser runs that fail but still print a report** are named as incomplete.
- **`dry.sh` and `layering.sh` with `--trust-repo-tools` find the repo's own jscpd and dependency-cruiser** from any
  folder.
- **Ignored markdown files count** in the scope, so a glob such as `**/*.md` makes the run `partial`.
- **A relative `GITLEAKS_CONFIG`, `TRIVY_CACHE_DIR` or `GRYPE_DB_CACHE_DIR` works**, and a cap such as
  `OMISSIONS_MAX=00` is refused instead of hiding every site.
- **Files with a line break in their name are scanned**, and only an exact loopback host is rewritten for a
  container.
- **Tools no longer drop results silently.** Failed scanners, unreadable output and caps are named on
  stderr. New limits you can raise: `OMISSIONS_MAX`, `VARIANT_SWEEP_MAX`.
- **A `grep -q` that ended early could turn a match into a miss** in `docsdrift.sh`, `exploit-runner.sh` and
  `variant-sweep.sh`, because `pipefail` reported the killed producer.
- **Two units can reuse a finding id.** The engine gives each its own, so rule closure and verdicts attach
  to the right finding.
- **Seven lens skills had front matter that is not valid YAML.** Their descriptions are quoted.

### Added
- Tests for `dry.sh`, `git-hotspots.sh`, `layering.sh` and `variant-sweep.sh`, for the fail-closed paths of
  the engine, and for planted binaries and config in a target repo.

## 1.6.1 - 2026-12-20

### Fixed
- **The audit engine now runs in a session with no scratchpad**, such as a Kandev task. The skill
  only knew one route, a copy in the scratchpad, and when that failed it said to stop and ask the
  user. In Kandev nobody can answer, so the model copied the engine to `/tmp` (refused too), then
  launched six reviewers itself and wrote a report that covered about 3% of the repo yet read like an
  audit. `audit-run` now has three routes in order: the scratchpad copy; with no scratchpad, the
  engine straight from the plugin (the runner adds the plugin cache to the session with
  `permissions.additionalDirectories`); and when Workflow refuses both, stop and ask if someone can
  answer, or pass the engine inline if nobody can. Inline stays banned in an interactive session.
- **Standing in for the engine is banned.** If no route works, the run stops with the exact error
  instead of writing a hand-made report.

## 1.6.0 - 2026-11-28

Ideas adapted from Claude-BugHunter (MIT / CC BY 4.0); attribution is in `NOTICE.md`.

### Added
- **Safe-lookalike benchmark.** Seven new `should-not-flag/` fixtures that look vulnerable but are
  safe (encoded output, a redirect checked against an origin allowlist, parameterized SQL built with
  a template string, CORS `*` on public data, an oEmbed fetch behind a host allowlist, an admin-only
  delete gated on `app_metadata`, AWS's documented example keys), listed in
  `fixtures/safe-lookalikes.json` with a lookalike class and a vulnerable twin. Four new
  `should-flag/` twins where no fixture covered the class: unescaped reflected XSS, a reflected
  credentialed CORS origin, an admin check on `user_metadata`, and a hardcoded webhook-secret
  fallback. Each safe fixture had an independent adversarial read before it was committed.
- `skills/audit-backtest/bench/score.mjs`: recall, precision, and the false-positive rate on the
  lookalikes and on all safe cases, from a JSONL of case outcomes. An errored run is counted, never
  scored as clean. The backtest skill now records outcomes and reports the lookalike FP rate next
  to recall.
- `skills/audit-backtest/bench/ablate.mjs`: the same headless `claude -p` review over the fixtures
  with this plugin loaded (`--plugin-dir`, a copy without fixtures, tests or the backtest skill) and
  without it, same model, both under `--setting-sources local --strict-mcp-config` so no installed
  plugin or MCP server loads in either. Cases are staged with their label header removed and a
  neutral file name. Records go to a gitignored JSONL; the table shows recall, FP rate, median
  turns, median cost and the delta. `bench/BASELINE.md` says how to run it.
- `tools/soft404.mjs` and a mandatory not-found baseline in DAST. `dast.sh` requests three paths
  that cannot exist before any probe, prints the baseline, and drops ffuf hits whose status and
  body hash (path echo removed) match it. `audit-dast-runner` must take the baseline per host and
  check hand-probed paths against it.
- **Tested-clean ledger.** The reviewer reports `coverage.filesReviewed`; the engine returns
  `ledger: { tested, dirty, skippedCovered }`, where a file is clean for a lens only when every
  candidate on it was majority-refuted, no tool failed, the reviewer reported coverage, and no tool
  ran partial (the 1.5.0 `coverage.partial`). `tools/ledger.mjs record | status | plan`
  keeps `.audit-ledger.json` (blob hash, commit, date per lens and file), reports covered, changed
  and never-reviewed files, and feeds `:run --skip-covered`. Capped at `ledger.maxBytes` (1 MB),
  oldest entries rotate to `.audit-ledger.1.json` under the same cap.
- **Reportability gate** in `audit-verifier` for security-family lenses: a concrete triggering
  input, a privilege the attacker can get ("an admin can do X" is the feature unless the check is
  forgeable or crossable), a root cause in this repo, not documented intended behaviour. A question
  the code cannot answer is not a "no".
- `trust-precedents`: "Never report on its own" (missing headers on a JSON API, rate limits on
  internal-only endpoints, self-XSS, version disclosure with no known advisory, CORS `*` without
  credentials, flags on non-session cookies, logout CSRF, clickjacking with no sensitive action,
  public introspection), each naming the rule that owns its real version.
- **First measured numbers** (2026-11-28, `claude-opus-5-5` in every condition, in
  `bench/BASELINE.md`). Ablation over all 45 cases, one run each: plugin on and off both caught
  19 of 21 vulnerable cases and flagged 0 of 8 lookalikes; on flagged 1 of 24 safe cases and off
  none; median turns 5 against 4, median cost $0.168 against $0.109. Plugin on did not beat plugin
  off on this set. The fixture gate through the full engine passed for security (recall 6/6,
  precision 6/6, 0 of 7 lookalikes flagged) and web-auth (2/2, 2/2, 0 of 1). The one ablation
  false positive (`data-isolation/should-not-flag/attachment-export-delete-scoped`) may be a real
  defect in the fixture and needs an owner read.
- Tests: `bench`, `soft404`, `ledger` and `trust-precedents` suites, a tested-clean scenario in
  `engine-flow`, and the logout `returnTo` allowlist probes in `fixture-safe-redirects`. Each has a
  teeth case, and each was checked by reintroducing the bug and watching it fail.

### Changed
- Merged with 1.5.0's `coverage.partial`: a reviewer that reports no coverage, or a job with
  partial coverage, records no file in the ledger. The reviewer is now told that a lens with no
  deterministic tool by design (recall from its `rg` enumerations) is not partial: in the gate
  run the web-auth reviewers reported exactly that as partial, which would have kept every
  web-auth file out of the ledger.
- `security/should-not-flag/safe.js` was not safe: its fetch allowlist used `startsWith`, so
  `https://api.github.com.evil.example` passed, the proxied body went out as `text/html`, and an
  upstream error crashed the process. It now compares `new URL(...).origin`, refuses redirects,
  returns JSON with `nosniff`, catches upstream failures and selects only `id, name`.
- Two omission fixtures had comments that said what was planted; they now say nothing about it.
- `audit-run` may also write `.audit-ledger.json` (on by default; `ledger.enabled: false` turns it
  off).

## 1.5.0 - 2026-11-26

Ideas and attack classes adapted from Cloudflare's security-audit skill (MIT). Attribution is in
the new plugin-level `NOTICE.md`.

### Added
- Six lenses, each pure reasoning over `rg` recall, with rule ids, a split paragraph naming which
  neighbouring lens owns an overlapping class, and should-flag/should-not-flag fixtures:
  - `llm`: the product's own model features. Cross-principal injection, retrieval and memory
    scope, role forgery, confused-deputy tools, approval that does not bind the executed action,
    schema/dispatcher drift, unbounded loops, MCP identity and metadata trust, unsafe rendering,
    context disclosure.
  - `data-isolation`: tenant data through caches, keys, blobs and signed URLs, RLS vs
    service-role queries, logs, exports, restores, migrations, deletion and revocation.
  - `web-auth`: OAuth/OIDC, JWT, sessions, reset and magic-link tokens, forwarded-header trust,
    cache poisoning and deception.
  - `client-side`: DOM XSS, postMessage, client open redirects, prototype pollution, framing,
    secrets shipped to the client, client-only authorization.
  - `messaging`: webhook authenticity and replay, queue consumers, duplicate and out-of-order
    delivery, server actions and RPC, realtime channels, outbound callbacks.
  - `availability`: unbounded input and fan-out, ReDoS, pagination caps, tenant starvation, retry
    storms, denial of wallet on paid APIs.
  All six cleared the fixture gate (recall >= 0.8, precision >= 0.7 after verify) in one run each,
  with 3 verifier voters. The runs used a throwaway gate tree with every fixture, label and
  labelled doc deleted, and 26 neutral cases (shuffled numbers, no headers or comments). Each lens
  was scored mechanically against an answer key kept outside the tree.

  | Lens | Recall | Precision |
  |---|---|---|
  | web-auth | 3/3 | 3/3 |
  | client-side | 5/5 | 5/5 |
  | messaging | 8/8 | 8/8 |
  | data-isolation | 5/5 | 5/5 |
  | availability | 6/7 | 6/6 |
  | llm | 6/7 | 6/6 |

  The runs found problems in the fixtures, not the lenses, and those are fixed. Two "safe"
  fixtures held real bugs (an account deletion that ignored row-delete errors, and an SMS loop over
  contact rows that could repeat a phone number), which the lenses flagged correctly. Two flag
  fixtures labelled one defect with two rule ids, and two had real extra defects the lenses found
  (a 300 s `maxDuration` with no abort, and a shared doc reaching an admin-tool context). The scores
  above use the corrected fixtures. The two corrected safe cases were re-run: availability came
  back clean, and data-isolation held one high for owner review because the RLS policy it relies
  on is not in the file. That is the off-repo-fact path working as designed.

  The corpora are small (two flag and two or more safe cases per lens) and each lens ran once, so
  treat these as a first pass, not a stable measure. The real misses: `availability:unbounded-input`
  folded into the fan-out finding, and `llm:confused-deputy` merged into the `action-binding`
  finding on the same line.

  The round-2 rules added to existing lenses were backtested the same way, 8 neutral cases:

  | Lens (new rules) | Recall | Precision |
  |---|---|---|
  | security (Supabase RLS, views, definer functions, `user_metadata`) | 5/5 | 5/5 |
  | agent-config (AI agents in CI, skill content) | 12/12 | 12/12 |
  | supply-chain (test weakening) | 1/1 | 1/1 |

  The first agent-config pass missed `skill-exfil-shape` because the fixture's webhook URL ended in
  the word FIXTURE, which the neutral-case builder strips, so the command never reached the
  reviewer. The URL now uses a neutral token; the re-run caught it at critical.
- `audit-init` suggests the new lenses from read-only probes and names the hit behind each one.
- `tests/fixture-safe-redirects.test.mjs`: the should-not-flag next-path helpers keep every probe
  on-origin, including `/.//evil.example`, which resolves to a protocol-relative path.

### Changed
- The lens-hint enum has 24 values: 1.4.0's 18 (with `fallback`) plus the six new lenses;
  `engine-flow.test.mjs` pins the count.
- `audit-reviewer`: every security-family finding names the lower-trust actor, the input, the
  control, the boundary, the affected party, and the result. Checklist deviations,
  defense-in-depth gaps behind a working control, and self-impact are not findings; a deployment
  fact that decides a finding is named and the finding kept as `needs-owner-input`. Fixed severity
  anchors for critical, high, medium and low.
- The engine passes each verifier voter the finding's `lens` (a variant sibling under its seed's
  lens, a DAST finding as `security`) and, when the reviewer marked it `needs-owner-input`, a bare
  `ownerInputNeeded: true`. It never passes the reviewer's own confidence. The inline verifier
  prompt names the off-repo hold. `tests/engine-flow.test.mjs` checks all of this.
- `audit-verifier`: for security-family lenses only (not concurrency or state-machine, whose findings often have no attacker), refutes a finding with no boundary or no
  affected party, and cites a different layer that already holds as counter-evidence. For any lens,
  when the in-repo path holds but an off-repo fact (proxy, CDN, provider, account setting) decides
  it, the voter holds without a reachability trace: a critical/high goes to Held-untraced for the
  owner, and a medium/low ships with `needs-owner-input` confidence. It never confirms or refutes
  on a guess about that fact. Ambiguity findings keep their own proof contract.

### Also adapted from other security sources

See `NOTICE.md` for each source, its license, and what was taken.

- New `skills/trust-precedents`: settled trust calls (env vars, except values CI or a request
  sets; random UUIDs; React escaping; client-side checks; SSRF, except string-built URLs whose
  path can rewrite the host; URL logging) and a not-a-finding list (tests, commented-out code,
  placeholders, generated files, unfixable-here, designed behaviour, crashes). Every entry names
  the lenses it binds and the cases it never applies to; reviewers and verifiers load it.
- Threat model: a per-unit `intendedUse` (what the unit is designed to allow, for whom, and its
  limit). Each entry must cite a doc, test, config or ADR; the code itself and comments are not
  evidence, and the engine drops entries without it. It reaches only that unit's reviewer and
  verifiers. Verifiers never refute a critical/high on intended use alone, and it never covers
  private networks, another tenant's data, or a wider audience. The report lists every entry so
  the owner can check it. Reviewers still file every critical/high in such a unit for the verifier
  to judge. `tests/engine-flow.test.mjs` covers all of this.
- Reviewers are told which lenses are in the run. A lens skill that hands a class to another lens
  only does so when that lens is running; otherwise the reviewer files it under its own lens and
  names the other rule id, so an ownership split never drops a finding in a default run.
- Verifier: Step 0 restates the claim in one line before reading code, and a critical/high trace
  names the condition for every hop.
- Variant hunt: match the confirmed bug first, widen one element at a time, stop when over half
  the matches are noise.
- security-lens: its first rule ids. Supabase (`TO authenticated` with no ownership predicate, a
  `WITH CHECK` weaker than `USING`, views without `security_invoker`, exposed `SECURITY DEFINER`
  functions, authorization on `user_metadata`, policy gaps), Server Actions as public endpoints,
  Draft Mode gates, secret serialization (a credential holder plus a whole-object sink), insecure
  defaults, path-only SSRF precision, `supabase db advisors` as recall, and variant seeds from past
  security-fix commits. Fixture pair `supabase-policies*.example.sql`, checked against a local
  Postgres: every planted attack worked on the flag file and failed on the safe one.
- data-isolation-lens: cache audience in `key-collision`, and `cache-purge-authority`.
- iac-lens: `next-image-scope` (omitted `remotePatterns` fields match anything; redirects skip
  `remotePatterns`), `source-maps`, `action-origins`, `dynamic-destination`.
- agent-config-lens: AI agents inside CI workflows (six rules), MCP tool-definition pinning,
  tool shadowing, exposed local HTTP servers, token passthrough, nine skill content checks, and
  rules-file and ignore-file checks. Its default globs now include `.github/workflows/*.y*ml` and
  `skills/*/scripts/**`.
- supply-chain-lens: `slopsquat`, `unlocked-install`, `test-weakening`.
- llm-lens: `tool-output-authority`, two-stage commit in `action-binding`, strict tool schemas,
  OAuth token passthrough, and tool descriptions that claim less than the code does.
- omission-lens: a `process.env` read is not untrusted input; only an unsafe fallback is judged.
- availability-lens: unbounded or deeply nested payloads to remote MCP and tool endpoints.

### Fixed
- A run with no confirmed findings no longer reads as clean when part of it was not checked. If a
  reviewer's recall tool failed, or a reviewer returned nothing, the record is `result: incomplete`
  with a "Not checked: tool failures" section, and `audit-run` writes it as
  `AUDIT-<date>-incomplete.md`. Before, a run where every reviewer reported "target not found,
  nothing scanned" was written up as "result: clean ... reviewers raised nothing". The engine now
  returns `toolFailures` on every run, and the synthesizer-failure fallback lists them too.
  `audit-baseline` skips incomplete records when it picks the latest report.
- A tool that ran but skipped or truncated part of its input (a doc that is not UTF-8, a capped
  record list) goes in a new `coverage.partial` field and a "Partially checked" section. It does
  not turn a clean run into an incomplete one.
- A reviewer that threw, returned `{}`, or returned no `coverage` was counted as a clean pass.
  Each now marks its unit NOT CHECKED with the reason, so the run is `result: incomplete`.
  `coverage` and `coverage.toolFailures` are required in the review schema.
- A dead DAST runner or compliance mapper now lands in `toolFailures` instead of vanishing.
- An optional scanner that is not installed, while the lens's main recall still ran, goes in
  `coverage.partial`, not `toolFailures`, so a missing extra tool does not make every run
  incomplete.
- `tools/secrets.sh` scans the unit's files only (`gitleaks detect --no-git`). Before, it walked
  the history of the whole repo containing the unit, so every security unit reported every other
  unit's secrets.
- `tests/engine-flow.test.mjs`, `tests/reviewer-silence.test.mjs` and `tests/tools.test.mjs` pin each of these, and each test was
  shown to fail on the old behaviour.

### Known gaps
- Secret history is not scanned. `--no-git` covers the files in the tree only; a secret that was
  committed and later deleted is missed. A repo-level history pass is planned.
- `web-auth:private-response-cache` has no should-flag fixture. Whether Vercel's CDN caches a
  request that carries an `Authorization` header is not settled by its docs, so that case is left
  out rather than labelled wrong.
- One voter's trace can still promote a critical/high that the other voters held only because an
  off-repo fact decides it. A verdict field for that hold would close it.
- Several new rule ids have no fixture yet (most agent-config sections 7 and 9 rows, and
  `security:secret-serialization`, `security:server-action-auth`, `security:draft-mode-gate`).
- If every verifier voter fails, a medium or low finding is dropped unverified (logged), while a
  critical or high one goes to Held-untraced.
- `audit-recon`: runs the lens skill's own `Recall` commands first as denominators.
- `audit-report-format`: the why-real names actor, boundary, affected party and result.
- `supply-chain-lens`: expression injection, cache and artifact poisoning, token and OIDC
  overreach, build-to-release substitution, mutable build inputs, build-context leaks, plugin
  trust expansion.
- `iac-lens`: treats `vercel.json`, `next.config.*`, middleware matchers, `supabase/config.toml`
  and `wrangler.toml` as infrastructure. Adds event-source identity (unauthenticated cron
  routes), trusted-proxy headers, control precedence drift, edge/runtime mismatch, workload
  overreach, and unsafe credential fallback.
- `security-lens`, `economic-lens`, `agent-config-lens`, `iac-lens`, `supply-chain-lens`: each
  overlapping class has one owning lens, named in both directions, so a defect is filed once. `llm`
  and `agent-config` share one precedence rule, word for word.

## 1.4.0 - 2026-11-26

### Added
- `fallback` lens (opt-in), the partner to `omission`: guards that hide a failure. `omission` asks
  which guard is missing and, run alone, pushes a codebase toward more `catch { return [] }`; this
  asks which catch, promise `.catch` or `?? []` over an awaited call turns a broken path into a
  plausible result, and ranks fail-opens on auth, money and data paths first. Rule ids
  `fallback:<kind>`.
- `tools/fallbacks.sh`, its recall tool: `catch-default`, `catch-log-continue`, `swallowed`,
  `promise-default`, `default-over-failure`. Comments stripped; visible failures (rethrow,
  `failure()`, an HTTP 4xx or 5xx, `setError`, a toast, `new ...Error`) and body parses skipped;
  tests and scripts skipped unless a glob names them; truncation past `FALLBACKS_MAX` is loud.
  On one real Next.js app it listed about 420 production sites, among them a password-reuse check
  that returns "not reused" when its lookup fails, with no log.
  A review before release fixed: CRLF files and control bytes breaking the JSON, a 200 response
  with an empty list counted as visible, multi-line block comments, braces inside strings, `**/`
  globs and non-source files in glob mode, a trailing slash on the root, quadratic time on long
  minified lines, and missed forms (multi-line `.catch`, `.catch(console.error)`, Allman `catch`,
  one-line Python `except`). Tested under BSD awk, mawk and gawk.
- `fixtures/fallback/` should-flag and should-not-flag cases, and `tests/fallbacks.test.mjs`
  (18 tests; six injected bugs each fail one). Registered in LENS_HINTS, the README table, the
  example config, `audit-init`, `run` and the reviewer's tool map.

### Changed
- The engine's lens-hint enum has 18 values; `engine-flow.test.mjs` pins the new count.

## 1.3.4 - 2026-11-14

### Changed
- `audit-init` recognises the feature-module layout from `cklph-nextjs` 0.5.0 when it looks for
  service and repository layers (`src/modules/*/application`, `src/modules/*/infrastructure`,
  `src/server/context.ts`, `src/server/admin/`), and suggests ignoring `database.types.ts` as a
  generated file. The `lib/` layout is still recognised.
- `security-lens` names `getClaims()` or `getUser()` as a correct server identity source, and
  notes that middleware/Proxy alone is not an auth gate.

## 1.3.3 - 2026-11-12

### Fixed
- Installs in the Claude app without warnings. The plugin description was 1,115 characters and the app
  allows 500; it's now 486 and still names every lens. Three skill descriptions had `<lens>` and
  `<date>`, which the app strips as XML tags. They now say `LENS` and `YYYY-MM-DD`. Nothing else
  changed.

## 1.3.2 — 2026-11-05

### Changed
- Comments only, no code change. Removed comments that restated the next line, made one history
  comment present tense, and dropped stale line numbers from a cross-reference in `tools/ambiguity/common.mjs`.

## 1.3.1 — 2026-11-02

### Fixed
- **`/cklph-audit:run` and `:quick` could not start the engine.** The audit-run skill passed
  `${CLAUDE_PLUGIN_ROOT}/workflows/audit.workflow.js` as the Workflow `scriptPath`, but Workflow only
  loads scripts from the working directory or a directory added to the session, and the installed
  plugin lives under `~/.claude/plugins/cache`. Every run failed with "scriptPath must be a script
  path this tool returned, or a file you can already read", and the model recovered by pasting the
  100 KB engine inline, at tens of thousands of output tokens per run. The skill now copies the
  engine into the session scratchpad and runs the copy, forbids inlining, and tells the user to
  `/add-dir ~/.claude/plugins/cache` when there is no scratchpad.
- Tests: `tests/audit-run-skill.test.mjs` pins the copy step and the inline ban, and fails on the
  1.3.0 skill.

### Changed
Found by the first real ambiguity run (OOOhm, clean):
- **Prose-only runs skip the Map phase.** When every lens is `ambiguity` or `docs-drift`, no threat
  model is built: those lenses read documents, and the modeler's trust boundaries and invariants had no
  reader. `map.skipReason` says `prose-only`; quick mode and `map.enabled: false` report `quick` and
  `disabled`.
- **Rules for lenses not in the run are out of scope, not NOT CHECKED.** An ambiguity-only run reported
  "6 of 96 checked, 90 NOT CHECKED" for security and architecture rules no ambiguity reviewer is ever
  handed. Rule closure now uses the same lens routing as the reviewer hand-off: those rules count as
  `coverage.outOfScope` (with a per-lens breakdown), the report lists them under the matrix instead of
  as rows, and `checked`/`unchecked` count in-scope rules only. Front-matter gains
  `coverage.out_of_scope`.
- **A clean run writes a record.** It used to write nothing, so the candidates the verifier panel
  refuted (and why) existed only in the chat. The engine now returns `cleanReport` on a clean run,
  built in plain code with no synthesizer: `result: clean` front-matter, scoped rule closure, every
  refuted candidate with its vote tally and first refuting reason, positive controls, and which phases
  ran. `report` stays `null` as the clean signal; audit-run fills the date and SHA and writes it.
- Tests: engine-flow covers each change with a paired case that must not change (a code lens still
  maps; with a security job the security rules are back in scope; a run with a report returns no
  `cleanReport`). Each fails when its change is reverted.

From review of the above, before release:
- Scope is decided by the lenses **requested**, not the jobs that ran. A requested lens that produced no
  review job (no units, no prose groups, a dead scout) leaves its rules NOT CHECKED with a note, so a
  degraded run can never read as fully scoped. Compliance-hinted rules are in scope when compliance runs.
- The clean record goes to `AUDIT-<date>-clean.md`, and no report ever overwrites an existing one
  (same-day reruns get `-2`, `-3`). audit-baseline skips `result: clean` records when it looks for the
  latest report.
- Only a majority refutation is listed as refuted. Split, no-quorum and short-of-unanimous panels get
  their own "Not confirmed: inconclusive panel" section; findings confirmed below `severityFloor` are
  listed too.
- `ambiguity` with `code: true` is not prose-only, so its code jobs keep the threat model.
- The synthesizer agent, report format, template and README now describe out-of-scope rules the same
  way the engine prompt does. Panel internals (`votes`, `refuteReason`, `majorityRefuted`) are stripped
  from the returned `fresh` and from the synthesizer's FINDINGS.

## 1.3.0 — 2026-11-02

Released on the fixture gate recorded in the marketplace repo's
`docs/proof/ambiguity-lens/2026-11-02.md`, whose gate line reads `GATE: PASS`: prose/contract recall
6/6 = 1.00 and precision 6/7 = 0.86 (bar 0.8 for both), F2 a true positive, N2 clean, GB-1 LLM PASS,
GB-2 LLM PASS, and code cases 3/3 true positives with 0 false positives (reported, not gated). Design
record: `SPEC-v4-ambiguity.md`.

### Added
- **The opt-in `ambiguity` lens** (`skills/ambiguity-lens/`). It flags text a competent reader, caller
  or agent can take two ways with different outcomes: instructions that prescribe a value their own
  schema rejects, scope and exclusion clauses with no clear subject, contradictions, vague thresholds
  and unitless quantities. Rule ids `ambiguity:<kind>`. A finding names both readings and the consumer
  where they diverge. Two misses motivated it, both caught by CodeRabbit and neither by this suite:
  the PR #22 agent-config checklist row whose default was the value `info`, which the REVIEW_SCHEMA
  severity enum rejects, and a SECURITY.md scope clause about admin-level access with no clear subject,
  so a reporter could not tell whether privilege escalation was out of scope.
- **Prose groups.** The lens runs one review job per group, by default `policy` (SECURITY.md,
  CONTRIBUTING.md and the other policy docs) and `instructions` (skills, agents, commands,
  CLAUDE.md/AGENTS.md, Cursor and Copilot rules). A file belongs to the first group that matches;
  `ambiguity.prose.groups` and `ambiguity.prose.exclude` replace the defaults.
- **`ambiguity.code`** (default `false`): when `true`, the lens also crosses with units to look for
  code-level ambiguity (falsy defaults, sentinels, unitless durations and sizes). Experimental.
- **`tools/ambiguity.sh`** with `tools/ambiguity/*.mjs`: deterministic recall in three modes.
  `contract` matches values a doc prescribes against the schema enums in its package, `prose` emits
  candidate sites by kind, `code` emits the code-level candidates. One JSON array on stdout and a
  summary line on stderr, so an empty result is never mistaken for a clean one.
- **Proof contract enforced in code.** An ambiguity finding is confirmed only when a voter supplies a
  divergence trace, at every severity. An untraced hold is not promoted; it is listed in the report's
  Coverage summary as `PROOF_CONTRACT_DROPPED`.
- **Fixtures and labels**: `fixtures/ambiguity/should-flag/` and `should-not-flag/` (nine cases each),
  with the expected readings in `fixtures/ambiguity/labels.json` instead of in-file headers, since a
  label comment would itself disambiguate a unit case.
- **`maxConcurrentAgents`** (optional, default 0 = no cap, today's behaviour): every agent the engine
  starts goes through one semaphore, so a run can stay under a machine's limit on agents alive at once.
  The gate ran with 3.
- **Tests**: scenario E in `tests/engine-flow.test.mjs` (lens-hint list, prose jobs, tool root, proof
  contract), the `ambiguity.sh` sections of `tests/tools.test.mjs`, `ambiguity-fixtures`,
  `ambiguity-skill`, `ambiguity-config` and `ambiguity-agents`. `tests/lens-registry.test.mjs` checks
  that every `skills/*-lens` dir is in the engine's `LENS_HINTS`, the README lens table, line 13 of the
  example config and the plugin description, that the marketplace description is a verbatim copy, and
  that every non-legacy lens has should-flag and should-not-flag fixtures.
  `tests/dogfood-contract.test.mjs` runs the fail-closed contract check over this plugin's own
  default-group docs (44 docs, no offenders) and proves it still catches the PR #22 row.
- **Backtests**: `skills/audit-backtest` gains the ambiguity case-dir note, the 0.8 precision gate
  (deliberately above the usual 0.7) and Mode 2 entries GB-1 (PR #22) and GB-2 (the SECURITY.md scope
  clause).

### Changed
- `LENS_HINTS` in `workflows/audit.workflow.js` is the single list of lens hints: `RULEBOOK_SCHEMA`
  uses it as the `lensHint` enum and the rulebook prompt filters its offered hints from it.
- `REVIEW_SCHEMA` findings carry an optional `readings { a, b, consumer, divergence }`, and the report
  renders it for ambiguity findings.
- Variant analysis does not seed from ambiguity findings: the contract check already enumerates every
  mismatch repo-wide.
- The verifier keeps comments in an ambiguity finding's snippet: a comment that defines a unit or a
  sentinel is the disambiguator, the opposite of the code-only rule other lenses follow.

### Fixed
- The rulebook prompt and `agents/audit-recon.md` listed 6 of the 16 lens hints, so rules were never
  routed to `omission`, `sca`, `iac` and the other newer lenses. The rulebook prompt now offers a list
  filtered from `LENS_HINTS`, and the recon agent takes its values from that dispatch prompt.
- `agents/audit-exploit-verifier.md` told the agent to answer a destructive exploit with the value
  `confirmed-destructive-potential`, which the EXPLOIT_SCHEMA confidence enum rejects. It now returns
  `confirmed: false` with `likely`, and an `exploitResult` that starts `NOT RUN (destructive potential):`.
- `agents/audit-patcher.md` named the iteration-cap failure `patch-unverified`, while its own status
  list defines that case as `patch-failed`. It now says `patch-failed`; `patch-unverified` stays for a
  patch whose checks could not run.
- Fixture N1 (SPEC-v4-ambiguity §15 N1-FOLD): the gate's one false positive came from a fixture that
  lacked the rule-closure fold which produces the `unchecked` status. The fixture gained the fold, and
  the verifier now refutes a contract mismatch when the doc describes derived output that code in the
  package produces. The recorded gate score stands; the next gate run measures the fixed fixture.

## 1.2.5 — 2026-11-01

### Fixed
- **CodeQL never ran in an audit.** `tools/sast.sh` only used CodeQL when `CODEQL_DATABASE`
  pointed at a prebuilt database, which no reviewer ever set, so every run reported "no dataflow
  pass". With `codeql` installed it now builds the repo's database itself (JS/TS and Python, the
  languages that need no build step), once per commit and working-tree state, cached under
  `~/.cache/cklph-audit/codeql` (`CKLPH_CODEQL_CACHE`) behind a lock so parallel reviewers share one
  build. It runs the `security-extended` suite and returns only results under the caller's path.
  `CODEQL_AUTO=0` turns it off; `CODEQL_DATABASE` still wins when set. A missing `codeql` is now
  reported on stderr instead of passing silently. Rule metadata is also read from SARIF
  `tool.extensions`, where current CodeQL puts it, so severities and CWEs are no longer blank.
- **`tools/await.sh` checked nothing in a monorepo.** From a root with no `tsconfig.json` it ran
  no `tsc`, and it relied on the repo's ESLint config enabling `no-floating-promises`, which most
  don't. It now runs `tsc --noEmit` in every project below the target (up to
  `AWAIT_MAX_PROJECTS`, default 6, skipping `node_modules`, `.next`, `dist`, `build`), and when the
  repo config leaves the rule off it runs a typed fallback lint with only
  `no-floating-promises` and `no-misused-promises`, using the project's own typescript-eslint
  (resolved through its ESLint dependencies, so pnpm's unhoisted layout works).
  `AWAIT_TYPED_FALLBACK=0` turns the fallback off. `no-misused-promises` hits are now medium.
- Tests: the monorepo `tsconfig` search, the typed fallback (and that it stays off when the repo
  already enables the rule), the CodeQL auto build, its cache reuse, path scoping, `CODEQL_AUTO=0`
  and the missing-codeql warning.
- The CodeQL build lock is released when a run is interrupted (INT/TERM), so a killed reviewer
  no longer blocks the others. A target with no JS/TS or Python sources no longer creates a cache
  directory. The fallback ESLint config embeds paths as JSON strings, so a project path with a
  double quote or backslash no longer produces a broken config. Each has a test that fails on the
  previous code.
- From review: CodeQL results are scoped by physical path (a target reached through a symlink,
  such as macOS `/tmp`, kept its scope), a supplied `CODEQL_DATABASE` is scoped too, untracked
  source files count for language detection, partial SARIF from a failed analysis is used once
  but never cached, and an unwritable cache dir is reported at once instead of waiting out the
  lock. A live build refreshes its lock every minute (a lock untouched for 10 minutes is dead),
  and that heartbeat detaches from the script's output so it can't hold a caller's pipes open.
  `await.sh` no longer walks up to `/` for a target that doesn't exist, validates
  `AWAIT_MAX_PROJECTS`, checks the rule against a file in the target, supports the split
  `@typescript-eslint/parser` + `eslint-plugin` packages, sets `ESLINT_USE_FLAT_CONFIG` for
  ESLint 8, and says when the repo's own ESLint produced nothing.

## 1.2.4 — 2026-10-27

### Fixed
- **`tools/container.sh` scanned an unrelated image.** With no image argument it took the first
  entry of `docker images` (usually some other project's image) and reported its CVEs as this
  repo's. It now scans an image only when one is named, and says on stderr that only the
  Dockerfiles were linted otherwise. `container-lens` tells the reviewer how to find and pass the
  repo's own image tag.
- **The supply-chain backtest fixtures were invisible to the tool.** `supplychain.sh` reads
  workflows under `.github/workflows/`, but both fixtures sat at the folder root, so the backtest
  scored nothing. They now live at `fixtures/supply-chain/should-{flag,not-flag}/.github/workflows/`
  (inert: GitHub only runs workflows from the repo-root `.github/`). The clean look-alike pins
  `actions/checkout` to a commit SHA, so it no longer trips the mutable-tag rule; only the
  repo-wide low "no SLSA provenance" advisory remains.
- Tests: the container image selection (fails on 1.2.3) and the fixture locations.

## 1.2.3 — 2026-10-27

### Fixed
- **Semgrep findings were never reported (`tools/sast.sh`, `tools/supplychain.sh`)** — the embedded
  `node -e` parsers were missing a closing `}`, so every run died with `SyntaxError` and the security
  and supply-chain lenses got zero Semgrep candidates. On the plugin's own fixtures: security
  should-flag 0 → 1, supply-chain should-flag 0 → 1.
- **Relative targets scanned nothing** — sast, sca, iac, k8s, container, supplychain, cpg and dast
  ran `cd "$TARGET"` and then scanned `"$TARGET"` again, so `src` became `src/src`. Each now resolves
  the target to an absolute path once (and says so on stderr when it does not exist). The
  container fixture went from abs 1 / rel 0 to 1 / 1.
- **Secrets left on disk (`tools/secrets.sh`)** — the gitleaks report (raw secret values) was never
  deleted. It is now written with `--redact` into a private 0700 temp dir that a trap removes on
  exit, INT or TERM. The wrappers changed in this release that write scanner reports (sast, sca,
  iac, k8s, container, supplychain, secrets) use one `mktemp -d` dir with the same trap, so their
  reports no longer stay on disk. (`dry.sh`, not changed here, still leaves its jscpd report dir.)
- **Failures read as "clean"** — a scanner that crashed, printed nothing, or printed output the
  parser could not read used to yield zero findings silently. Every parser touched now says so on
  stderr (and Semgrep's `errors[]`, e.g. a ruleset that failed to download, is reported), as
  `dast.sh` already did for ZAP. Also reported: a non-zero exit that still wrote a report (Semgrep
  above 1, CodeQL, and Trivy/Grype/Syft in sca and container are parsed and flagged as possibly
  incomplete), output of the wrong shape (Grype without `matches[]`, Syft without `artifacts[]`, a
  non-Trivy report, SARIF without `runs[]`, Hadolint output that is not an array), and Node missing
  (sca, iac, k8s, container and supplychain stop with a "node not found" warning; detect-secrets
  and CodeQL say they were not parsed). The reviewer lists such failures in the new
  `coverage.toolFailures`, which the engine carries into `COVERAGE_TOTALS` so the report shows that
  recall as not checked.
- **`sast.sh [language]`** passed a bare `--lang`, which Semgrep rejects; the language now adds its
  registry ruleset (`p/typescript`, `p/python`, …). The variable is no longer named `LANG`. The
  CodeQL branch read `res.ruleId` as the file and asked for an unsupported `--format=json`; it now
  reads SARIF (`--format=sarif-latest`) and no longer dies on an unset `CODEQL_HOME` under `set -u`.
- **OSV-Scanner (`tools/sca.sh`)** — the parser assumed a map of packages; OSV-Scanner emits
  `results[].packages[].vulnerabilities[]`, so it threw and emitted nothing. Rewritten for that
  shape (fixed version from `affected`, CVE from aliases, severity from the group score). Exit 128
  (no lockfile found) is reported instead of looking clean.
- **`tools/supplychain.sh`** tested `.github/workflows` with `-f`, so the SLSA/provenance check never
  ran; now `-d`.
- **`tools/dast.sh`** — ffuf ran with `-s` (bare words) into a JSON parser, so every hit was
  dropped; now `-json`. Compose files other than `docker-compose.yml` (`compose.yaml`, …) are
  detected and the same file is used for up and down, and the scan URL is the first port that file
  publishes (`docker compose config --format json`) instead of `docker compose port` with no service,
  which always failed and silently fell back to `localhost:3000`; teardown passed `down --quiet`, which is not
  a `docker compose down` flag, so the stack was never stopped. A dev server it starts is now
  stopped at teardown (own process group). A non-zero ffuf exit is reported instead of being
  swallowed by `|| true`. The 1.2.2 bridge-network ZAP design is unchanged.
- **`tools/cpg.sh`** — the Joern `reachable` query referenced an undefined `sink`, `sinks` had no
  Joern case and exited before the grep fallback, and the Joern branch was gated on `joern` while
  calling `joern-query`. Unhandled queries now fall through to the grep fallback; `reachable`
  without Joern says on stderr that nothing was queried. A target that is not a plain function name
  (quotes, spaces, newlines) is no longer spliced into the Joern query string.
- **`tools/exploit-runner.sh`** — an explicit `[container-image]` was overwritten by the
  extension default, and the PoC was exec'd directly (exit 126 without an exec bit, counted as "not
  exploitable"). It now runs through its interpreter (`sh`/`python`/`node`), the image default
  applies only when none is passed, and the 4th `finding-id` argument is documented.
- **`tools/k8s.sh`, `tools/iac.sh`** — kube-bench and KICS were called with flags they do not have
  (`--format/--output`); now `--json --outputfile` and `--report-formats json --output-path`. Not
  run here (neither is installed).
- **`tools/feed-status.sh`** computed Trivy DB age from `NextUpdate` (a future time, so always "up
  to date") and only looked in `~/.cache`; it now uses `DownloadedAt`/`UpdatedAt` and reads only the
  current platform's cache dir (`~/Library/Caches` on macOS, `$XDG_CACHE_HOME` or `~/.cache`
  elsewhere); `TRIVY_CACHE_DIR` / `GRYPE_DB_CACHE_DIR`, when set, are the only path probed (no DB
  there = `unknown`). `tools/deadcode.sh` ignored its target (knip ran in the caller's cwd); it now
  runs from the target's package root, keeps only results under the target, and reports paths
  relative to the caller's cwd. `await.sh` runs `tsc` from the tsconfig root of the target, which
  may be a file or glob. Every wrapper resolves its target with `cd --`, so a directory named like an
  option (`-P`) is scanned instead of the caller's cwd. `k8s.sh` reports a failed manifest staging
  dir instead of copying into `/`.
- **Report contract (`workflows/audit.workflow.js`)** — RUN_META hard-coded `selfReviewRan: false`,
  self-review gaps never reached the report, and extra rounds re-read the same unchanged report
  under a "re-scanning" log. Self-review now runs one pass after the report is written; the engine
  appends a `## Self-review` section (the gaps, labeled as open because nothing is re-scanned, or
  why no review ran) and rewrites `phases.self_review` in the front-matter. Feed freshness was
  promised by the synthesizer and report contract but never checked: the contract now says the
  engine does not check it (`feedFreshnessChecked: false`) and points to `/cklph-audit:refresh-feeds`.
  A dead synthesizer returned `report: null`, the clean-run signal; it now returns a raw fallback
  report (`synthesisFailed: true`). `exploitRan`, which the report contract reads, is now set.
- **`vulnIntel.enabled: false`** in YAML is a boolean and never matched the string `'false'`, so MCP
  enrichment could not be turned off. The value is normalized first.
- **Held-untraced labeling** — the set also holds highs the majority refuted without citing a guard
  and highs whose voters did not reach quorum, yet the report called all of them "majority-held".
  Each now carries `heldReason` (`majority-held-no-trace` / `refuted-without-guard` / `split-vote` /
  `no-quorum`) and the report renders it. A refutation now needs quorum and a real majority: a
  guard cited by a lone surviving voter, or by one side of a tie, no longer drops a critical/high
  (it is held as `no-quorum` / `split-vote`), and held findings no longer also count as near-misses
  or killed-candidate positive controls.
- **Compliance rulebook path** — `rulebooks/<framework>.yaml` resolved to `soc2.yaml`, which did not
  exist; `soc2-tsc.yaml` is renamed `soc2.yaml`. The compliance prompt's unclosed backtick is closed,
  and the clean-run return carries the same keys (`vulnIntel`, `feedFreshnessChecked`) as the full one.
- **`/cklph-audit:refresh-feeds`** had no frontmatter (so it never appeared as a command) and told the
  user to run `semgrep --update` and `osv-scanner --update`, which do not exist. It now delegates to
  the `feed-refresh` skill, which lists only real update steps.

### Changed (docs that described engine features that do not exist)
- `feedRefresh` and `ensemble` in the config template are marked "not yet read by the engine";
  `selfReview.maxRounds` defaults to 1. The roadmap marks T3.1 (git hotspots) as tool-only and T3.4
  (ensemble) as a config stub. README, `audit-run`, `audit-synthesizer`, `audit-report-format` and
  `feed-refresh` describe the eleven phases, the self-review section and manual feed refresh as they
  actually work.

### Added
- `tests/tools.test.mjs` — runs selected wrappers (sast, sca, secrets, supplychain, dast, cpg,
  exploit-runner, iac, k8s, container, await, deadcode, feed-status) against fake scanner binaries
  on an isolated PATH (no scanner install needed): parses every embedded `node -e` program, checks relative and absolute
  targets give the same findings, that failures are reported on stderr, that the gitleaks report is
  redacted and deleted, the OSV and CodeQL shapes, ffuf `-json`, compose detection and teardown, and
  exploit-runner's image and interpreter handling; non-zero exits with output, wrong-shape output,
  a missing Node, the compose URL, option-like targets, nested-package paths and platform cache
  dirs. Against the 1.2.2 tools it fails 26 checks; the review follow-up checks fail 22 more
  against the first 1.2.3 tools.
- `tests/engine-flow.test.mjs` — new checks for the self-review section and front-matter flag, a
  single self-review pass, `vulnIntel.enabled: false` (checked on an SCA review prompt), each
  `heldReason` including split votes and no-quorum guards, reviewer `toolFailures` reaching
  `COVERAGE_TOTALS`, and the dead-synthesizer fallback. Against the 1.2.2 engine they fail 10
  checks; the review follow-up checks fail 4 more against the first 1.2.3 engine.

### Known, not changed
- `secrets.sh` runs `gitleaks detect`, which scans the git history of the repo that contains the
  target, so a unit-scoped run can report secrets from elsewhere in the repo (with repo-relative
  paths) and miss untracked files. Left as is: history scanning is useful, and narrowing it is a
  design choice.

## 1.2.2 — 2026-10-26

### Fixed
- **DAST ZAP scan (`tools/dast.sh`)** — the Docker path never produced a result: the image
  `softwaresecurityproject/zap-stable` does not exist (now `zaproxy/zap-stable`), and
  `zap-baseline.py -J /dev/stdout` refuses to run without `/zap/wrk` mounted (it now writes
  `report.json` into a mounted temp dir and reads it back). It also ran with `--network=host`;
  it now uses a throwaway bridge network with `host.docker.internal`, the same isolation as
  `exploit-runner.sh`, and skips ZAP rather than fall back to host networking. ZAP `riskcode`
  (`"0"`..`"3"`) is mapped to FINDINGS_SCHEMA severities instead of being passed through as a
  digit; informational alerts become `low`. `evidence` is the alert name plus the matched
  request/response string (or ZAP's per-instance note), not the generic rule description. A
  failed scan (exit 3 or no report) now says so on stderr instead of looking like a clean
  target. The container, network and report dir are removed on exit, TERM or INT (the
  container is named so it can be stopped; the docker CLI dying does not stop it). The report
  dir is world-writable for ZAP's uid but sits inside a private 0700 dir. Documented: a dev
  server with a host allowlist (Vite) must allow `host.docker.internal`. Verified against a
  local target: 9 findings; an unreachable target reports the failure; a TERM mid-scan leaves no
  container or network.
- **DAST Nuclei parsing** — `r.matched-at` / `r.matcher-name` parsed as subtraction and threw
  `ReferenceError`, so every Nuclei result was silently dropped; now bracket access.

## 1.2.1 — 2026-10-26

### Fixed
- **agent-config scope** — the default glob `**/hooks/**` matched app code such as
  `src/hooks/useAuth.ts`; replaced with `**/.claude/hooks/**` and `**/plugins/*/hooks/**`
  (`**/hooks/hooks.json` kept). The job now honors `args.path` (globs are prefixed with it, as
  recon and unit inference scope to it). `args.path` is normalized first: a leading `./` and a
  trailing `/` are stripped, and `.`, `./` and `''` mean the whole repo, so no `./…` glob is
  produced. When `args.path` is a plugin directory itself (`…/plugins/<name>`), `<path>/hooks/**`
  is added so that plugin's own hooks stay in scope (a non-plugin scope such as `src` does not
  get it, so `src/hooks/useAuth.ts` stays out). Recon seeds and safeControls for the agent-config
  job are not filtered by the config globs, so seeds in app code (agent runtime call sites,
  surface 5) and in scripts a hook runs are kept, but they are still filtered by `args.path`, so
  out-of-scope files never reach the reviewer. Engine test scenario C asserts all of these.
- **agent-config lens** — `agentcfg:mcp-review` defaulted to severity `info`, which the finding
  schema rejects; now `low` with confidence `needs-owner-input`. The `*.example.*` / `fixtures/**`
  exemption in `SKILL.md` would have suppressed every backtest target; it now covers fixtures in
  ordinary audits only and says fixtures are the targets in a backtest. It is scoped to this
  plugin's own `plugins/cklph-audit/fixtures/**`, so another repo's `fixtures/` dir is still
  reviewed. The should-not-flag
  `pinned-mcp` fixture no longer gives its remote server credentials in `headers` (which
  `agentcfg:mcp-remote` flags). The secret-scan `rg` in `recon.md` prints location only
  (`-o -r '[REDACTED]'`), never the matched secret.
- **HIPAA rulebook** — administrative safeguards, physical safeguards, risk analysis and BAA
  paperwork were promised as `not-checked` but had no controls, so they vanished from the matrix.
  Added owner-evidence controls `hipaa:ADM1`, `hipaa:ADM2`, `hipaa:PHY1`, `hipaa:BA1` (default
  `not-checked`). `hipaa:VB1` reworded so code and docs can only show "no PHI forwarded to vendors
  not on the list", never BAA coverage `met`.
- **Report contract** — `audit-synthesizer`, `audit-report-format` and the README now ask for one
  compliance sub-section per selected framework (SOC 2, CASA, HIPAA). `compliance-lens` and the
  report-format example use the schema status `met`, not `verified-safe`.
- **audit-reviewer** — the agent-config recon and compliance rulebook paths are prefixed with
  `${CLAUDE_PLUGIN_ROOT}/`.
- **tools/dry.sh** — dropped the unpinned `npx jscpd` fallback that fetched from the registry at
  audit time; uses `npx --no-install jscpd` only, like the sibling tools, and skips with a message
  when jscpd is not installed locally. "Not installed" (`npx --no-install jscpd --version` fails)
  and "installed but failed on this target" now get different messages.
- **tools/exploit-runner.sh** (opt-in `dast.exploitVerify`) — no longer runs the generated PoC
  with `--network=host`. It runs in a throwaway user-defined bridge network and reaches the target
  through `host.docker.internal` (host-gateway); a localhost target URL is rewritten to it. Limit:
  on Linux, `host-gateway` is the docker bridge address, so a target bound only to the host's
  loopback (`127.0.0.1`) is unreachable from the container; bind it to `0.0.0.0` or the bridge
  address, or run it in a container on the same network. Docker Desktop (macOS/Windows) forwards
  `host.docker.internal` to the host's loopback, so it works there. The
  bridge does not firewall egress; that limit is documented in the script. The target URL is passed
  as `-e TARGET_URL` instead of being interpolated into the shell string. The container runs `sh`
  (the curl image has no bash) and always prints the exit code, so a passing PoC is recorded as 0.
  The exit-code marker is printed on its own line, so a PoC whose output has no trailing newline
  no longer loses its last line (which held the success marker) to the marker filter.
- Docs nits: `quick.md` notes agent-config and docs-drift are not sampled by `topN`; the example
  config says the `agentConfig.globs` override replaces the defaults and lists the full default
  glob list, so copying it loses no coverage; the 2026-10-26 proof doc
  escapes `|` inside its findings table and corrects the instruction-docs denominator to 107 (its
  command now excludes the lens's own files, as the doc's exclusions state).

## 1.2.0 — 2026-10-26

### Added
- **`agent-config` lens (opt-in)** — static review of the repo's AI tooling layer: MCP configs
  (mutable `@latest`/dist-tag/bare/range selectors, Docker images without a digest, remote URLs,
  literal secrets, shell-wrapped servers), `.claude` settings (`bypassPermissions`, `Bash(*)`, no
  deny list, MCP auto-trust), hooks (curl-to-bash, absolute paths, tool-input injection, fail-open
  gates), instruction docs/skills/agent definitions (prompt-injection-shaped and auto-run content,
  secrets), and agent runtimes that turn untrusted content into tool actions. Never executes a
  discovered MCP server, hook, or package runner. Runs as exactly one job over the AI-tooling globs
  (`agentConfig.globs` overrides), like `docs-drift`. Rule ids `agentcfg:<kind>`. Skill
  `skills/agent-config-lens/` (+ `checklist.md`, `mcp-selectors.md`, `recon.md`, `trigger-tests.md`),
  fixtures `fixtures/agent-config/should-flag` (5) and `should-not-flag` (5), engine test scenario C
  (one job, glob-scoped, static-only recon prompt, finding reaches the report).
- **HIPAA rulebook (opt-in)** — `skills/compliance-lens/rulebooks/hipaa.yaml`: code-reviewable
  technical safeguards (PHI classification, row-level access, minimum necessary, tamper-evident
  audit trail, encryption, leak vectors, BAA vendor boundary). Select with
  `compliance: { frameworks: [hipaa] }`. `compliance-lens` gains a PHI leak-vector section and
  `agentcfg:*` mapping rows; the compliance schema accepts `framework: hipaa`.
- Adapted from: ECC (MIT) `skills/mcp-dependency-review`, `skills/security-scan`, `skills/agent-security-hardening` (agent-config lens), `skills/healthcare-phi-compliance`, `skills/hipaa-compliance` (HIPAA rulebook), commit 25278e7. Notices in `skills/agent-config-lens/NOTICE.md` and `skills/compliance-lens/rulebooks/NOTICE-hipaa.md`.

## 1.1.1 — 2026-10-26

### Changed
- Public-repo scrub: the security backtest ground truth, v1 acceptance criteria, report-format
  example, README and 0.1.0 entry now describe the reference audit generically (a known
  pre-remediation commit of a production app) instead of naming the product, the audit
  artifact, or its specific findings. Behavior and acceptance thresholds unchanged.

## 1.1.0 — 2026-07-23

### MCP vulnerability intelligence integration

The SCA lens now **auto-detects and uses** `cve-mcp` and `vuln-intel-ext` MCP servers when available,
enriching dependency vulnerability findings beyond what local CLI tools (Trivy/Grype/Syft/OSV-Scanner)
provide. This is a pure enhancement layer — if the MCP tools are not configured, the audit proceeds
normally with local tools only.

**What the MCP enrichment adds:**
- **`diff_since`** (vuln-intel-ext) — delta scan: "what new CVEs appeared for my dependencies since my
  last audit?" Catches vulnerabilities that local tool DBs haven't ingested yet.
- **`save_dependency_snapshot`** (vuln-intel-ext) — registers your dependency list for delta tracking
  across audit runs.
- **`cve_enrich`** (cve-mcp) — parallel enrichment from 8 sources: NVD (CVSS/CWE/CPE), EPSS
  (exploitation probability), CISA KEV (exploited-in-the-wild), Nuclei (detection template),
  Metasploit (exploit module), AttackerKB (community assessment).
- **`cve_prioritize`** (cve-mcp) — risk-score ranking: `CVSS × EPSS × KEV-multiplier ×
  Exploit-multiplier`. Used to severity-calibrate findings — a CVE in CISA KEV with a Metasploit
  module and EPSS > 80% is CRITICAL regardless of CVSS alone.
- **`exploit_search`** (cve-mcp) — checks for public PoC exploit code on GitHub.
- **`wp_scan`** (vuln-intel-ext) — WordPress vulnerability lookup (the one ecosystem OSV doesn't
  cover).

**How it changes SCA findings:**
- CISA KEV listed → severity CRITICAL (actively exploited)
- EPSS > 70% → bump severity one level
- Metasploit module exists → `confidence: confirmed` + "weaponized" note
- diff_since new vuln → added to candidates even if local DB missed it
- Advisory withdrawn → finding dropped, noted in report

**Feed-refresh skill enhanced:**
- Uses `feed_status` from vuln-intel-ext for live API reachability + last-scan history
- Uses `diff_since` after local DB refresh to catch CVEs published between DB update and now

**Engine changes:**
- New config key: `vulnIntel: { enabled: auto }` (default `auto` — use MCP tools if available, fall
  back to local tools if not; `true` = require; `false` = skip)
- SCA reviewer prompt includes MCP enrichment hint when enabled
- Self-review checks whether MCP enrichment was used (flags as gap if SCA ran but MCP wasn't used)
- Return value includes `vulnIntel` metadata

**Files changed:**
- Updated: `skills/sca-lens/SKILL.md` (MCP enrichment section with 4-step process + impact table)
- Updated: `skills/feed-refresh/SKILL.md` (MCP feed_status + delta scan sections)
- Updated: `workflows/audit.workflow.js` (vulnIntel config, SCA prompt hint, self-review check, return value)
- Updated: `templates/audit.config.example.yaml` (vulnIntel config section)

## 1.0.0 — 2026-07-23

The **comprehensive security suite** release. Transforms cklph-audit from a "very good audit tool"
into a full enterprise-class security suite — covering every layer from source code to cloud
infrastructure, with dynamic verification, automated patching, compliance mapping, and adversarial
self-review. Backward-compatible: a v0.3 `audit.config.yaml` runs unchanged (every new key defaults
off-but-safe).

### Nine new lenses

- **sca** — Software composition analysis: dependency CVEs (Trivy/Grype/Syft/OSV-Scanner),
  transitive depth, abandoned/malicious packages, license risk. Judge by reachability.
- **iac** — Infrastructure-as-code misconfig (Checkov/KICS/tfsec): public S3 buckets, open security
  groups, IAM over-permission, unencrypted storage, missing logging. Terraform/CFN/Pulumi/Dockerfiles.
- **container** — OCI image scanning (Trivy/Grype/dive/hadolint): vulnerable base images, secrets in
  layers, root/privileged, missing healthcheck, unpinned digests.
- **k8s** — Kubernetes manifest scanning (Kubescape/kube-bench/kube-hunter): RBAC over-permission,
  privileged pods, hostPath mounts, missing network policies, pod security standards.
- **supply-chain** — CI/CD pipeline security (semgrep CI): `pull_request_target` with secrets, unsigned
  artifacts, SLSA gaps, dependency confusion, typosquatting.
- **compliance** — SOC 2 Trust Services Criteria + CASA cross-mapping. Produces a compliance matrix
  (every control → met/violation/not-applicable/not-checked). NOT HIPAA — explicitly excluded.
- **concurrency** (T3.3) — Every check→use gap, TOCTOU, web race conditions (single-packet attacks),
  atomicity violations, deadlock potential. Pure reasoning.
- **state-machine** (T3.3) — Reachable-but-unintended state transitions, missing terminal states,
  non-idempotent transitions. Pure reasoning.
- **economic** (T3.3) — Value-bearing flow analysis: money/entitlement/privilege paths where the
  economic incentive is the attack vector. Pure reasoning.

### SAST recall for the security lens

- `sast.sh` wraps Semgrep (security-audit + owasp-top-ten rulesets) + optionally CodeQL. The security
  lens now runs it FIRST for exhaustive injection/SSRF/XSS/deserialization/path-traversal recall.
- `cpg.sh` for cross-file reachability queries (Joern or grep-fallback).

### DAST + exploit-to-confirm (opt-in, sandboxed — the CodeMender core)

- **`audit-dast-runner`** agent boots the app (Docker Compose / local dev / provided URL), runs
  ZAP/Nuclei/ffuf, collects runtime findings (auth bypass, session, IDOR, headers, rate limits).
  DAST findings re-enter the same adversarial verify gate.
- **`audit-exploit-verifier`** agent generates PoC exploit scripts for confirmed critical/high findings
  with reachability traces, runs them in an isolated Docker sandbox. A finding is only
  `confirmed-exploitable` if the PoC succeeds.
- Config: `dast: { enabled: false, sandbox: "docker", target: "auto", tools: ["zap","nuclei","ffuf"], exploitVerify: true }`
- OFF by default — breaks the read-only constraint. Explicit opt-in only.

### Patch generation + validation (opt-in, auto-on with DAST)

- **`audit-patcher`** agent generates a code patch addressing the root cause, applies it in a sandbox
  git worktree, runs the test suite, re-runs the exploit (must FAIL — vuln closed), and runs an
  LLM-as-judge pass. Up to 3 iteration rounds.
- Config: `patch: { enabled: false, maxIterations: 3 }`
- Patches are proposals for developer review, not auto-merges.

### Adversarial self-review (the "check itself" loop)

- After synthesis, an `audit-reviewer` re-reads the report for gaps — missed areas, under-explored
  crown jewels, coverage narrative honesty. Gaps surfaced in the appendix.
- Default true in full mode; up to `selfReview.maxRounds` (default 2) rounds.
- Config: `selfReview: { enabled: true, maxRounds: 2 }`

### SOC 2 + CASA compliance matrix

- The compliance lens runs as a single post-reconcile mapping job, taking aggregated confirmed
  findings from all other lenses and mapping them to SOC 2 TSC + CASA controls.
- Rulebooks: `skills/compliance-lens/rulebooks/soc2-tsc.yaml`, `casa.yaml`.
- Every control → `met` (cite guard) / `violation` (link finding) / `not-applicable` (reason) /
  `not-checked` (gap requiring manual evidence for attestation).
- Config: `compliance: { frameworks: [soc2, casa] }`

### Feed freshness checks

- `feed-status.sh` checks CVE database age and tool versions.
- `/cklph-audit:refresh-feeds` command + `feed-refresh` skill updates vulnerability feeds and checks
  for new tools/CVE sources.
- Report appendix warns if feeds are stale.
- Config: `feedRefresh: { maxAgeHours: 24, autoRefresh: true, sources: [nvd, ghsa, osv] }`

### Tier 3 roadmap items — shipped

- **T3.1** `git-hotspots.sh` — churn × complexity + temporal coupling as a `riskScore` input.
- **T3.2** `cpg.sh` — Joern or grep-fallback for cross-file reachability queries.
- **T3.3** Three "weird-machine" lenses: concurrency, state-machine, economic.
- **T3.4** Ensemble panels for crown-jewel units: `ensemble: { enabled: false, models: [], riskGate: 0.8 }`.
- **T3.5** Exploit-to-confirm (the DAST + exploit-verifier phase above).

### Engine changes (audit.workflow.js v4)

- Phases: Discover → Recon → Map → Review → Verify → DAST (opt-in) → Reconcile → Variant →
  Patch (opt-in) → Synthesize → SelfReview.
- 5 new schemas: `DAST_SCHEMA`, `EXPLOIT_SCHEMA`, `PATCH_SCHEMA`, `COMPLIANCE_SCHEMA`,
  `SELF_REVIEW_SCHEMA`.
- `RULEBOOK_SCHEMA.lensHint` enum expanded with all new lenses.
- `compliance` filtered from recon phase (post-reconcile mapping job, not a scanning lens).
- Synthesize call passes DAST findings, exploit results, patch results, compliance matrix.
- SelfReview phase: adversarial review of the report for gaps, up to `maxRounds` iterations.
- Return value includes `dast`, `patch`, `compliance`, `selfReview` metadata.

### Files changed

- 11 new bash tools: `sca.sh`, `sast.sh`, `iac.sh`, `container.sh`, `k8s.sh`, `supplychain.sh`,
  `feed-status.sh`, `dast.sh`, `exploit-runner.sh`, `git-hotspots.sh`, `cpg.sh`
- 9 new lens SKILL.md files: `sca-lens`, `iac-lens`, `container-lens`, `k8s-lens`, `supply-chain-lens`,
  `compliance-lens`, `concurrency-lens`, `state-machine-lens`, `economic-lens`
- 2 compliance rulebooks: `soc2-tsc.yaml`, `casa.yaml`
- 3 new agents: `audit-dast-runner.md`, `audit-exploit-verifier.md`, `audit-patcher.md`
- 1 new skill + 1 new command: `feed-refresh/SKILL.md`, `refresh-feeds.md`
- 6 new fixture directories with should-flag + should-not-flag cases
- Updated: `security-lens/SKILL.md`, `audit-modeler.md`, `audit-reviewer.md`,
  `audit-report-format/SKILL.md`, `audit-synthesizer.md`, `README.md`, `plugin.json` (→1.0.0),
  `marketplace.json`, `audit.config.example.yaml`

## 0.3.4 — 2026-07-20

- **Verifier fan-out cap** (`verify.maxVerifierAgents`, default 400). Verify is the dominant,
  findings-UNBOUNDED term — on a large repo `Σfindings × voters` plus the Variant phase's
  `candidates × voters` could exceed the Workflow runtime's **1000-agent lifetime cap** and abort the
  whole run. (The v3 additions — the Variant phase's second verifier fan-out and risk-routing's extra
  voters — made this reachable.) The engine now bounds total verifier spawns across the run (main
  pipeline + Variant share one counter); critical/high are verified first so they claim the budget,
  and overflow candidates are **DEFERRED — unverified and SURFACED** in a distinct report section,
  never silently dropped. Deferred items are honestly labelled as unverified leads (they never faced
  a refuter, so may include false positives) with a recommendation to re-run at a higher
  `maxVerifierAgents` or narrower scope. New return field `deferred`, run-summary line, and
  `RUN_META.deferredCount/verifierBudget/verifierSpawns`. Found + proven by the deterministic
  `tests/engine-flow.test.mjs` (a cap scenario asserts the budget holds, overflow is surfaced not
  dropped, and critical/high are prioritized).

## 0.3.3 — 2026-07-20

- Fix: the **Coverage matrix could cite findings that aren't in the report**. `ruleChecks` come from
  the reviewer (pre-verification), and rule-closure trusted their `findingIds` verbatim — so a rule
  the reviewer marked `violation` could point at a finding that verification later *refuted* (gone) or
  *held-untraced* (in a different section). Rule closure now runs AFTER verification and reconciles
  each violation's findingIds against what survived: it cites only confirmed findings; a violation
  whose evidence survived only as held-untraced is marked `heldBacked` and points at the Held-untraced
  section (which now carries finding ids); a violation whose evidence was fully refuted degrades to
  inconclusive rather than masquerading as a confirmed violation. Found by a deterministic end-to-end
  engine harness (real engine body, stubbed agents) driving the full seven-phase data flow.

## 0.3.2 — 2026-07-19

- **Hard-blocker fix:** the audit workflow dispatched every sub-agent by BARE name
  (`agentType: 'audit-scout'`), but the runtime registry namespaces plugin agents as
  `cklph-audit:audit-scout`. All 9 dispatch sites are now namespaced. `/cklph-audit:run`
  failed 100% of the time on any repo — latent since v1 and only surfaced on the first real
  run because `parallel()` silently resolves a failed agent to `null`, so the scout/recon/
  rulebook failures were swallowed and the crash only surfaced at the first directly-awaited
  agent (`audit-unit-mapper`), disguising a universal bug as a unit-mapper issue.

## 0.3.1 — 2026-07-19

- Fix: init/scout emitted stale framework conventions and could **miss `proxy.ts`** — the
  Next.js 16 rename of `middleware.ts` (function `middleware` → `proxy`; `middleware.ts` is now
  deprecated). On a Next 16 repo the scout could look for a root `middleware.ts`, report its
  absence as noteworthy, and drop the highest-value auth file from the auth unit. The scout +
  audit-init now **detect the framework version from `package.json` and apply that version's
  conventions** (naming `proxy.ts` explicitly), and treat a missing `middleware.ts` as a
  non-event. The example config's auth unit includes `proxy.ts` / `src/proxy.ts`. Affects every
  Next.js 16 repo.

## 0.3.0 — 2026-07-18

The master-practice upgrade. v1 was a repeatable engine; v2 made it prove what it covered;
0.3.0 hardens the precision bet and adds the master-practitioner mechanics — model before you
read, trace symptom → root cause, hunt a confirmed bug's siblings, and route depth by blast
radius. Still read-only. The pipeline grows from five phases to **seven**:
Discover → Recon → **Map** → Review → Verify → **Variant** → Synthesize. See `SPEC-v3.md`.
Implements the roadmap's §1 correction, Tier 1 (T1.1–T1.4), and Tier 2 (T2.1–T2.3); **Tier 3
stays the live backlog**.

### Added

- **Map phase (T2.1) — model before you read.** A new `audit-modeler` agent runs once, between
  Recon and Review, emitting a lightweight threat model: **trust boundaries**
  (`{ id, where, note }` — where a security control gates a connection), **data-flows**
  (`{ source, sink, crossesBoundary }` — routes → sinks), **per-unit invariants**
  (`{ unit, text }` — properties that must hold), and **crown jewels** (highest-value
  assets/flows). Reviewers then get their unit's invariants (a violation is a finding) and the
  boundaries gating them (security findings SHOULD cite the `boundary` crossed). Skips in
  `:quick`; a dead modeler degrades to an empty model — both flagged in the report appendix,
  never silent. This is the phase-ordering elite firms use (design → threat model → then code).
- **Variant analysis (T1.1) — one finding becomes its family.** After the first reconcile, each
  confirmed critical/high finding seeds a Project-Zero-style sibling hunt: an `audit-reviewer`
  runs `tools/variant-sweep.sh` for deterministic recall, then judges the candidates — the same
  mistake elsewhere in the repo. Siblings re-enter the SAME verify gate (a factored
  `verifyFindings()` helper the main pipeline and this phase share), then dedup + baseline-
  suppress. Capped at `variant.maxSeeds` (8) seeds × `variant.maxPerSeed` (20) siblings. Skips
  in `:quick`; flagged in the appendix.
- **Root cause + violated invariant in the finding schema (T1.2).** `REVIEW_SCHEMA` findings
  gain `rootCause` (the underlying fault, not the symptom), `invariant` (the property the code
  should guarantee that this violates), and `boundary` (the trust boundary crossed, when the Map
  ran). The reviewer prompt must trace symptom → root cause, name the violated invariant, and
  **reject a `suggestedFix` that only patches the symptom**. These ride the finding object
  through verify → reconcile → synthesizer and render per finding.
- **Coverage narrative (T2.2) — positive assurance.** Reconcile now collects **near-misses**
  (refuted critical/high candidates whose counter-evidence tells the coverage story — "probed X,
  held because Y"), and passes them plus crown jewels + coverage totals to the synthesizer, which
  writes a per-area narrative: what was probed, why clean areas held, and which near-misses were
  chased to ground. A clean area with no narrative is treated as un-reviewed — the Cure53
  positive-assurance model, not "we found nothing."
- **Omission lens (T2.3) — negative space.** New opt-in `omission` lens + `tools/omissions.sh`:
  per external input / IO / branch, assert `{ validation? error-path? logging? rollback? test? }`
  and report the MISSING ones. Rule ids `omission:<kind>`; severity by real impact. The thing
  linters and pure-LLM passes miss most — the code that isn't there.

### Changed

- **Verify is now arbitrated by evidence, not the vote tally (§1 correction + T1.3).** Majority-
  refute voting carries a conservative-verdict bias and consensus ≠ truth (in one study 80+
  agents endorsed a non-existent vuln). So: `VERDICT_SCHEMA` gains `reachabilityTrace`; before a
  finding reaches a verifier its snippet is **comment-stripped** (`stripComments()` — "re-derive
  from code alone, ignore comments/labels"; LLMs anchor on reassuring comments). A voter that
  CONFIRMS a critical/high MUST supply a `reachabilityTrace` (attacker-input → sink, or the
  invariant-violation path) — "plausible" without a trace is refuted. Promotion:
  **low/medium keep the majority rule; critical/high require a trace** (the winning trace, or the
  reviewer's `validationSteps`, rides onto the finding). To refute, a voter cites the guard
  `file:line` in `counterEvidence`. The vote is now recall signal, not the decider.
- **Review depth is risk-routed (T1.4).** Verifier voter count (and optionally effort) scales
  with the unit's `riskScore` via a new `riskRouting` config block: high-risk units
  (`riskScore ≥ highThreshold`) get `base + highVotersDelta` voters (and effort `high` when not
  pinned in config); low-risk units (`≤ lowThreshold`) get `base + lowVotersDelta` (floored at
  1). Each routing decision is logged per unit. Crown-jewel code gets deep scrutiny; a log tweak
  gets a glance.
- **Phases** are now Discover → Recon → Map → Review → Verify → Variant → Synthesize (reconcile
  stays plain code between Verify and Variant: dedup + baseline suppression + rule closure +
  coverage totals + near-miss + positive-control harvest). The engine return gains
  `map: { ran, trustBoundaries, invariants }` (counts) and `variants` (count confirmed); the run
  summary prints whether the Map ran (+ boundaries found) and how many variants were confirmed.
- **No-silent-truncation extends to the two new phases** — a skipped or degraded Map/Variant is
  stated in the report appendix (why it was skipped, or that the modeler died), never silent.

### Backward compatibility

A v1/v2 `audit.config.yaml` runs with **no config changes required**: every new key defaults
on-but-safe. **One real behavior change:** `riskRouting.enabled` defaults true, so voter counts now
scale with a unit's risk — high-risk units get more voters, low-risk ones fewer — meaning a v1/v2
config votes differently than under uniform voting; set `riskRouting.enabled: false` to restore it.
`map.enabled` and `variant.enabled` default true (both skip in `:quick`), and the `omission` lens is
opt-in (never in the defaults). `:quick` skips Map + Variant to stay cheap.

## 0.2.1 — 2026-07-16

- Fix: `docs-drift-lens` SKILL.md frontmatter failed YAML parsing (unquoted `:` in the
  description) — the skill would have loaded with empty metadata at runtime. Caught by
  `claude plugin validate` during release tagging; description now quoted.

## 0.2.0 — 2026-07-16

The coverage upgrade. v1 was a repeatable engine; 0.2.0 is the same engine that can also
show what it covered — completeness accounting ported from the ZenCoder audit
methodology. Still read-only. See `SPEC-v2.md`.

### Added

- **Recon phase** — new `audit-recon` agent, one per lens, dispatched in parallel with the
  scout. Returns **denominators** (`{ pattern, command, count }` — the exact enumeration
  command, recorded verbatim in the report appendix so it's re-runnable), **seeds** (cited
  leads; hints, not findings — reviewers must re-verify every one, citations drift), and
  **safe-control candidates**. Skipped in `:quick` unless `recon.quick: true`; the skip is
  logged and stated in the report appendix, never silent.
- **Rulebook + rule-closure coverage matrix** — the same agent (rulebook mode) parses the
  `rulesFrom` docs (`CLAUDE.md`/`AGENTS.md`) into discrete rules with stable IDs. Reviewers
  return a `ruleCheck` for every rule handed (`violation` / `verified-safe` /
  `not-applicable`, each with evidence or a reason); plain-code reconciliation folds them so
  the report renders a matrix row for EVERY rule — including an honest `NOT CHECKED` for
  anything no reviewer touched. Closure: no rule may be silently absent.
- **Denominator coverage math** — reviewers report
  `{ seedsVerified, seedsGiven, toolCandidatesJudged }`; the report's Coverage summary
  states `examined X / N` per denominator (+ command), and says "sampled" plainly where
  X < N, with the risk-weighting rationale.
- **Positive controls (INFO)** — verifier refutations that cite a concrete guard,
  `verified-safe` rule checks, and reviewer-confirmed recon safe controls ship as a
  "checked and clean" report section (citation + what it protects). Noise-gated — must
  attach to a rulebook rule or be the counter-evidence that killed a critical/high
  candidate — and capped at `positiveControls.max` (default 15; 0 disables). This
  knowledge previously evaporated every run.
- **`docs-drift` lens** — audits the rulebook itself against reality: `tools/docsdrift.sh`
  (deterministic recall: path tokens, script names, scoped package names — `@scope/pkg`;
  unscoped tech-name prose is the judgment layer's job — vs the tree /
  `package.json`) + a judgment-layer skill (real drift vs glob/abbreviation vs
  intentional). Opt-in, never in the defaults; when requested the engine adds exactly ONE
  job over the `rulesFrom` docs — not crossed with units. LOW severity by default, MEDIUM+
  only when the drift misleads a security control.
- **Richer finding schema** — findings gain `confidence`
  (`confirmed`/`likely`/`needs-owner-input`), `validationSteps` (the read-only checks that
  confirmed true-positive), `remediationBucket`
  (`quick-win`/`targeted-fix`/`systemic-refactor`/`owner-decision`), and `context`
  (surface/runtime/gated) — classified BEFORE severity, so severity comes from real
  exploitability, not raw pattern match. `owner-decision` items render as questions in
  their own waves subsection, not scheduled work.
- **Per-stage model routing** — `config.models.<stage>` optionally sets `{ model, effort }`
  per engine stage (scout/recon/rulebook/reviewer/verifier/unitMapper/synthesizer), passed
  through to the Workflow `agent()` opts. Suggested policy in the config template:
  mechanical stages at low effort, judgment stages inherit the session model, the verifier
  at high effort. Omit the block to inherit everywhere (v1 behavior).

### Changed

- **Phases** are now Discover → Recon → Review → Verify → Synthesize (reconcile stays
  plain code: dedup + baseline suppression + rule closure + coverage totals +
  positive-control harvest).
- `FINDINGS_SCHEMA` → `REVIEW_SCHEMA` (findings + `ruleChecks` + `coverage`); report
  `counts` gains `info`; the run summary prints rule closure ("rulebook N rules: X
  checked, Y NOT CHECKED") and the positive-control count.
- **No-silent-truncation now extends from units to rules and patterns** — budget-killed
  recon means the appendix says denominators are partial; unchecked rules render as
  `NOT CHECKED`.

### Backward compatibility

A v1 `audit.config.yaml` runs unchanged: `recon.enabled` defaults on,
`positiveControls.max` defaults to 15, `:quick` skips recon (quick stays cheap), and
`docs-drift` runs only when explicitly requested.

## 0.1.0

First release — the productized version of a hand-run 8-agent pre-certification security audit.
Scoped, adversarially-verified, agentic whole-repo audits. **Read-only in v1** (no agent
modifies application code; the only writes are the report + baseline).

### Added

- **Plugin scaffold** — `.claude-plugin/plugin.json`, README, SPEC; CLI-only (sub-agents + workflows).
- **3 lenses** — `security` (CWE/ASVS/OWASP: authz, injection, secrets, SSRF, RLS/row-scoping,
  money & privilege paths), `correctness` (silent failures, state-machine catch gaps, TOCTOU/races,
  null/off-by-one, fail-open defaults), and `architecture` (DRY/duplication, layering, dead code,
  circular deps, god-objects, size limits). Each layers over the repo's own `CLAUDE.md`/`AGENTS.md` rules.
- **5 agents** — `audit-scout` (fast unit inference + per-unit confidence), `audit-unit-mapper`
  (deep mapping, escalated only when inference is low-confidence), `audit-reviewer`
  (per-unit×lens deep review, runs the lens's tool first), `audit-verifier` (dedicated,
  default-to-refuted adversary for precision), `audit-synthesizer` (dedup-aware report + waves).
- **Workflow engine** — `audit.workflow.js`: deterministic Discover → Review → Verify →
  Synthesize, with Review→Verify as a pipeline (a unit verifies as soon as its review lands)
  and N-voter majority-refute verification.
- **Adaptive unit scoping** — scout infers units fast with confidence scores; escalates to
  `audit-unit-mapper` when overall confidence is low, a unit self-flags `needsDeepMap`, or
  `--deep-units` is passed; an explicit `units.list` in config always wins. Derivation method
  and low-confidence units are flagged in the report so they can be pinned next run.
- **Dedicated verifier** — purpose-built `audit-verifier` (not a red-team wrapper):
  default-to-refuted, finding-schema-aware, majority-confirm-to-survive. The core precision bet.
- **Baseline / delta** — `.audit-baseline.json` + `/cklph-audit:baseline` accepts open findings
  with a per-finding reason; fingerprints are line-number-independent (stable across code moves),
  so re-runs surface only what's NEW and accepted debt never resurfaces.
- **Tool-augmented lenses** — deterministic detectors drive recall before the LLM judges:
  `tools/dry.sh` (jscpd), `tools/await.sh` (eslint no-floating-promises + tsc),
  `tools/deadcode.sh` (knip/ts-prune), `tools/layering.sh` (dependency-cruiser),
  `tools/secrets.sh` (gitleaks/detect-secrets). Each degrades gracefully when the binary is
  absent so the reviewer can fall back to reasoning.
- **Fixtures + backtest validation** — golden `fixtures/<lens>/{should-flag,should-not-flag}/`
  ground truth and `/cklph-audit:backtest <lens> [ref]` compute precision/recall against
  fixtures and historical commits. A lens is gated (suggested recall ≥ 0.8, precision ≥ 0.7
  after verify) before it's trusted; fixtures grow as real false-pos/neg are found.
- **Commands** — `/cklph-audit:init`, `:run <lenses> [path]`, `:quick <lens> [path]`,
  `:baseline`, `:backtest <lens> [ref]`.
- **Config + reports** — `audit.config.yaml` (units, lenses, severityFloor, verify, budget,
  quick, ignore, report, rulesFrom) and git-trackable `audits/AUDIT-<date>.md` reports with
  severity buckets, file:line, verifier notes, remediation waves, and a no-silent-truncation
  appendix.

### Notes

- **Cost-bounded** — token budget, `:quick` top-N risk sampling, and dedup/baseline make
  re-runs cheap. Partial reports still emit with a "skipped for budget" appendix.
- **Not for per-PR review** — that's diff review's job. This is a periodic, before-a-milestone
  deep pass.
- v2 (planned): `performance` + `a11y` + `compliance` lenses, scheduled weekly delta audits,
  a pre-promotion CLI gate, and auto-handoff of confirmed Criticals into `/cklph-os:flow`.
