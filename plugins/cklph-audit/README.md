# cklph-audit

**A whole-repo security and quality audit that shows what it covered.**
Marketplace: `cklph` · install: `claude plugin install cklph-audit@cklph` · CLI-only (sub-agents + workflows).

> Diff-review tools (CodeRabbit, `/code-review ultra`, the cklph-reviewer agent) deliberately stay on the **diff**. `cklph-audit` reads the **whole** repo: it splits the codebase into units, sends one sub-agent per unit × lens, has a separate verifier try to **refute** each finding, drops anything already accepted in a baseline, and writes a triaged report with a remediation-wave plan that feeds `/cklph-os:flow`. The report also shows what was checked and clean, and what was **not checked**.

It is a review aid, not a certification or a penetration test. The compliance matrix maps findings to SOC 2 and CASA controls (HIPAA opt-in); it does not attest to them.

---

## When to use it (and when NOT)

**Use it for:** a periodic deep pass — pre-compliance (CASA/SOC2), pre-launch, post-big-refactor, "we haven't looked at the whole thing in a while," onboarding a new repo, or hunting a class of bug across the codebase (all the silent failures, all the N+1s).

**Do NOT use it for:** per-PR review. That's what diff review is for, and it stays your default. A whole-repo audit is expensive and surfaces a lot — it's a scheduled-quarterly / before-a-milestone move, not a per-change one.

---

## Design principles (boring-wins)

1. **Scope is mandatory.** You pick lenses. "Audit everything" → noise. There is no unscoped mode.
2. **Adversarial verify is non-negotiable.** Every finding is attacked by a separate refuter before it reaches you. False positives are the #1 way AI audits lose trust; this is the feature that earns it.
3. **Delta over re-noise.** A git-able baseline of accepted/known findings means re-runs show only what's **new**. Your "deferred to H-8" decisions never resurface.
4. **Transparent + git-able.** Config, baseline, and reports are plain files in the repo. No hidden state. Nothing gets silently truncated — what was skipped (sampling, or a hit runtime ceiling) is logged, and every in-scope rulebook rule no reviewer touched renders as `NOT CHECKED` in the coverage matrix (rules for lenses the run did not include are listed as out of scope).
5. **Cost-bounded.** Top-risk sampling mode and loop caps are first-class; a config `budget` is **advisory** today — the engine doesn't yet read `budget.total` (the Workflow runtime enforces its own token ceiling).

---

## Quick start

```bash
claude plugin install cklph-audit@cklph
# in the target repo, once:
/cklph-audit:init                 # scaffolds audit.config.yaml (auto-detects subsystems)
# then:
/cklph-audit:run security,correctness,architecture
# triage the report, then accept what you're deferring:
/cklph-audit:baseline             # everything currently open becomes the accepted baseline
# next quarter:
/cklph-audit:run security         # shows only NEW security findings since the baseline
```

Cheap scoping pass (top-risk subsystems only, no full fan-out):

```bash
/cklph-audit:quick security
```

`:quick` also skips the recon phase to stay cheap — no denominators or seeds, and the report appendix says so. Set `recon: { quick: true }` in config if you want recon in quick mode anyway.

---

## The lenses

Project-agnostic knowledge packs. Each layers **over** the repo's own rules (e.g. a project's `CLAUDE.md`/`AGENTS.md`), so it speaks your conventions, not generic ones — and each answers for **every** repo rule handed to it (see the coverage matrix below).

| Lens | Hunts for |
| --- | --- |
| **security** | CWE/ASVS/OWASP: authz/authn gaps, injection (Semgrep recall), secrets (gitleaks), SSRF, RLS/row-scoping, money & privilege paths, unsafe deserialization, path traversal, missing rate-limit/CSRF. (The CASA lens.) |
| **correctness** | Silent failures, swallowed errors, missing error IDs, state-machine catch-block gaps, race conditions/TOCTOU, null/undefined handling, off-by-one, fail-open defaults. |
| **architecture** | DRY/duplication (extract-when-3+), layering violations, dead code, god-objects, circular deps, contradictory sources of truth, files over the size limit. |
| **sca** | Software composition analysis: dependency CVEs (Trivy/Grype/Syft/OSV-Scanner), transitive depth, abandoned/malicious packages, license risk. Judge by reachability — is the vulnerable function actually called? |
| **iac** | Infrastructure-as-code misconfig (Checkov/KICS/tfsec): public S3 buckets, open security groups, IAM over-permission, unencrypted storage, missing logging. Terraform/CFN/Pulumi/Dockerfiles. |
| **container** | OCI image scanning (Trivy/Grype/dive/hadolint): vulnerable base images, secrets in layers, root/privileged, missing healthcheck, unpinned digests. |
| **k8s** | Kubernetes manifest scanning (Kubescape/kube-bench/kube-hunter): RBAC over-permission, privileged pods, hostPath mounts, missing network policies, pod security standards. |
| **supply-chain** | CI/CD pipeline security (semgrep CI): `pull_request_target` with secrets, unsigned artifacts, SLSA gaps, dependency confusion, typosquatting. `.github/workflows/`, GitLab CI, Jenkinsfile. |
| **compliance** | Compliance cross-mapping: maps findings from all other lenses to SOC 2 Trust Services Criteria + CASA controls, plus an opt-in HIPAA technical-safeguard rulebook (`compliance.frameworks: [hipaa]`). Produces a compliance matrix — every control → met/violation/not-applicable/not-checked. |
| **concurrency** | Every check→use gap, TOCTOU, web race conditions (single-packet attacks), atomicity violations, deadlock potential. Pure reasoning — anchor to file:line. |
| **state-machine** | Reachable-but-unintended state transitions, missing terminal states, non-idempotent transitions. Pure reasoning. |
| **economic** | Value-bearing flow analysis: money/entitlement/privilege paths where the economic incentive is the attack vector. Pure reasoning. |
| **llm** | The product's own model features as a trust boundary: content one user writes reaching another user's model context, RAG and memory scoped too broadly, tools running under a service identity without a per-user check, approvals that don't bind the executed action, MCP identity and metadata trust, unsafe rendering of model output. Pure reasoning over `rg` recall. Rule ids `llm:*`. |
| **data-isolation** | One tenant's data followed through every copy: cache and search keys, blob paths and signed URLs, RLS vs service-role queries, logs and analytics, exports, backups, deletion and revocation. Rule ids `data-isolation:*`. |
| **web-auth** | How identity is established and carried: OAuth/OIDC (state, PKCE, redirect URIs, account linking), JWT validation, session rotation and revocation, reset and magic-link tokens, Host/forwarded-header trust, cache poisoning and deception. Rule ids `web-auth:*`. |
| **client-side** | Browser execution context: DOM XSS from URL, storage or postMessage, origin checks, client-side open redirects, prototype pollution, framing, secrets shipped in `NEXT_PUBLIC_*` or client props, client-only authorization. Rule ids `client-side:*`. |
| **messaging** | Messages between components: webhook signatures over the raw body with a replay window, QStash and job consumers, duplicate delivery, server actions and RPC auth, Supabase Realtime channel authorization, outbound callbacks. Payment webhooks stay in `economic`. Rule ids `messaging:*`. |
| **availability** | What one principal can exhaust for others, and what it costs you: unbounded input and fan-out, ReDoS, missing pagination caps, tenant starvation, retry storms, and denial of wallet on paid APIs (LLM, SMS, email). Reasoned from code, never tested against a live service. Rule ids `availability:*`. |
| **docs-drift** (opt-in) | The rulebook itself: paths, script names, and scoped package names (`@scope/pkg`) in your `rulesFrom` docs that no longer match the tree — unscoped tech-name prose ("BullMQ" in the docs, QStash in the code) is the judgment layer's catch. LOW severity by default; MEDIUM+ only when the drift misleads a security control. |
| **agent-config** (opt-in) | The AI tooling layer, statically: MCP configs (`@latest`/dist-tag/bare/range package selectors, untagged-digest Docker images, remote URLs, literal secrets, shell-wrapped servers), `.claude` settings (`bypassPermissions`, `Bash(*)`, no deny list), hooks (curl-to-bash, absolute paths, tool-input injection, fail-open gates), `CLAUDE.md`/`AGENTS.md`/skills (prompt-injection-shaped or auto-run instructions, secrets), and agent runtimes that turn untrusted content into tool actions. Never executes a discovered server or hook. Rule ids `agentcfg:<kind>`. |
| **omission** (opt-in) | Negative space — the code that _isn't_ there. Per external input / IO / branch it asserts `{ validation? error-path? logging? rollback? test? }` and reports the MISSING ones. Rule ids `omission:<kind>`; severity by real impact. The class of bug linters and pure-LLM passes miss most. |
| **fallback** (opt-in) | The partner to omission: guards that _hide_ a failure. Per catch, promise `.catch` and default laid over an awaited call (`catch { return [] }`, log-and-continue, `?? []`), it asks whether a caller, a log or the user can still see the failure, and reports fail-opens on auth, money and data paths first. Rule ids `fallback:<kind>`. Run it with `omission` so the two pull against each other. |
| **ambiguity** (opt-in) | Text a competent reader, caller or agent can take two ways with different outcomes: instructions that prescribe a value their schema rejects, scope or exclusion clauses with no clear subject, contradictions, vague thresholds, unitless quantities. A finding needs both readings and the consumer where they diverge. Prose groups by default; code opt-in. Rule ids ambiguity:<kind>. |

`docs-drift`, `agent-config`, and `compliance` are exceptions to the unit × lens cross-product: `docs-drift` runs as exactly **one** job over the `rulesFrom` docs; `agent-config` runs as exactly **one** job over the AI-tooling globs (override with `agentConfig.globs`); `compliance` runs as a single post-reconcile mapping job that takes the aggregated confirmed findings from all other lenses and maps them to SOC 2 / CASA (and, when selected, HIPAA) controls. None fans out per unit. All three are opt-in — ask for them explicitly (as is `omission`).

`ambiguity` (opt-in) is the fourth exception: it runs one job per prose group, by default `policy` (`SECURITY.md`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, privacy, support and governance docs, and the root `README.md`) and `instructions` (skills, agents, commands, `CLAUDE.md`/`AGENTS.md`, Cursor and Copilot rules). A file belongs to the first group that matches. The exact default globs are in `templates/audit.config.example.yaml`; override them with `ambiguity.prose.groups`. It crosses with units for code-level ambiguity only when `ambiguity.code: true`. `tools/ambiguity.sh` supplies the candidate sites, and a finding is confirmed only with a divergence trace.

**How a lens stays honest:** a lens isn't just a prompt — it's a deterministic **tool** for recall (`jscpd` for DRY, ESLint for floating awaits, `gitleaks` for secrets, `dependency-cruiser` for layering) + the **LLM** for judgment + the **verifier** for precision. Pure-LLM detection of DRY/SOLID over-flags coincidental similarity and misses cross-file clones, so the tool does the enumerating and the model does the judging. Every lens is then validated against **golden fixtures** (planted issues it must catch / clean look-alikes it must not flag) and a **git backtest** before it's trusted — see `SPEC.md` §4 & §10.

---

## How it works (11 phases)

```
 1. DISCOVER    audit-scout INFERS units (subsystem → globs) + surface; escalates to
               audit-unit-mapper when the repo won't decompose cleanly, flags low-confidence
               units. In parallel, a rulebook extractor parses the rulesFrom docs
               (CLAUDE.md/AGENTS.md) into discrete, citable rules.
 2. RECON       one audit-recon per lens (concurrent with Discover): denominators
               (re-runnable enumeration command + candidate count), cited seeds (hints,
               not findings — reviewers re-verify every one), and safe-control candidates.
               Skipped in :quick — and logged, never silent.
 3. MAP         one audit-modeler builds a lightweight threat model: trust boundaries,
               data-flows (source → sink), per-unit invariants, and crown jewels. Feeds the
               reviewer its unit's invariants + the boundaries gating it. Skips in :quick.
 4. REVIEW      audit-reviewer × (unit × lens) → findings + a ruleCheck for EVERY rule
               handed + honest coverage counts. Traces symptom → rootCause + names the
               violated invariant, cites the boundary crossed.   [pipeline, parallel]
 5. VERIFY      audit-verifier refutes each finding from COMMENT-STRIPPED code; evidence, not
               vote tally, arbits: low/medium promote on majority, critical/high require
               a reachabilityTrace. Depth risk-routed per unit.   [adversarial]
 6. DAST        opt-in (dast.enabled): audit-dast-runner boots the app, runs ZAP/Nuclei/ffuf,
               collects runtime findings → re-enter verify. Then audit-exploit-verifier
               generates PoC exploits for confirmed critical/high, runs them in an isolated
               sandbox (CodeMender core). Skips by default (read-only); off in :quick.
    RECONCILE  plain code (not an agent): dedup + baseline + rule closure + coverage totals
               + near-misses + positive-control harvest.
 7. VARIANT     for each confirmed critical/high, an audit-reviewer hunts SIBLINGS repo-wide
               (Project Zero variant analysis) via variant-sweep.sh; candidates re-verify
               through the SAME gate. Skips in :quick.
    COMPLIANCE  single post-reconcile job (when compliance lens is in scope): maps all
               confirmed findings to SOC 2 + CASA controls → compliance matrix.
 8. PATCH       opt-in (patch.enabled; unset follows DAST): audit-patcher generates patches
               addressing root cause, applies in sandbox copy, runs tests, re-runs exploit
               (must fail), LLM-as-judge. Skips by default; off in :quick.
 9. SYNTHESIZE  audit-synthesizer → AUDIT-<date>.md (coverage summary + matrix + compliance
               matrix + a positive-assurance coverage narrative, severity buckets with
               DAST/exploit/patch evidence, positive controls (INFO), remediation-wave plan
               that feeds /cklph-os:flow)
10. SELFREVIEW  adversarial self-review of the report (the "check itself" loop): an
               audit-reviewer re-reads the report for gaps, missed areas, under-explored
               crown jewels. The engine appends the gaps (or why no review ran) as a closing
               ## Self-review section after the appendix. Default true in full; off
               in :quick.
```

Implemented as one deterministic **Workflow** so the fan-out and verify are reproducible. `:quick` skips the Map + Variant + DAST + Patch + SelfReview phases (and recon) to stay cheap. The design documents are `SPEC.md` (engine), `SPEC-v2.md` (coverage accounting), `SPEC-v3.md` (threat model, evidence rules, variant analysis) and `SPEC-v4-ambiguity.md` (the ambiguity lens). Release history is in `CHANGELOG.md`.

---

## Auditing a repo you do not trust

The audited repo is treated as untrusted input:

- **Its code does not run on your machine by default.** The tools use scanners from your PATH, start them from their own directory with their own config, and ignore PATH entries inside the checkout. Some checks cannot work without the repo's own toolchain: `await.sh` (ESLint, `tsc`), `deadcode.sh` (knip, ts-prune), `layering.sh` (dependency-cruiser), booting the app for DAST, and running its tests on a patch. They are skipped and reported as **NOT CHECKED**.
- **`--trust-repo-tools` opts in**, for one run: `/cklph-audit:run correctness --trust-repo-tools`. Running a tool by hand, pass it as the first argument: `tools/await.sh --trust-repo-tools <root>`. It lets the repo's binaries, config files, compose file and package scripts run with your rights, so use it only for a repo whose code you would run anyway. There is no environment variable for it, because a repo's `.claude/settings.json` can set variables.
- **Git runs with the repo's own settings off.** `.git/config` can name programs for git to start (file monitor, filters, diff and merge drivers, signature checks, ssh). `tools/safe-git.sh` turns them off, blocks downloads and accepts only read commands with options from a fixed list, so an option it does not know is refused. It also refuses when the repo's git settings, `.git` file or symlinked folders would make it read outside the checkout. Every agent uses it, and every tool follows the same rules for programs. It needs git 2.31 or later and refuses to run with an older one.
- **Its text is data.** Agents never follow instructions found in the repo, a tool's output or a web response, and report them as findings. `CLAUDE.md` and the other `rulesFrom` files define what counts as a violation; they cannot suppress a critical/high.
- **Secrets are redacted, best effort.** One filter covers tool output, findings, exploit output, patches and the report. It knows common credential shapes, not every secret, so check a report before you share it. Each secret becomes a short tag such as `[REDACTED:1a2b3c4d]`, made with a key that stays on your machine (`~/.config/cklph-audit/redact.key`). The tag keeps two secrets apart but does not let a reader guess the value. A teammate's key differs, so an accepted finding that quotes a secret shows up again for them. A secret the filter does not recognise is written as plain `[REDACTED]`; such a finding cannot be accepted into the baseline, because the entry would hide the next secret too.
- **Files in the repo that steer the audit are named.** `audit.config.yaml`, `.audit-baseline.json` and `.audit-ledger.json` can hide code from an audit. The report says who last changed each one, how many files the config leaves out and how many findings the baseline hid. A commit with your email is reported as one that *claims* to be from you: anyone can write that email. The first audit of any clone says so and asks you to read those files first.

What this does not cover: Claude Code itself loads a repo's `.claude/settings.json`, hooks and environment variables once you accept the workspace trust prompt. The other variables on this page are only as trustworthy as that prompt. For a repo you do not trust, start Claude Code in another directory and pass the repo's path. Do not put its `node_modules/.bin` on your PATH.

A default `correctness` or `architecture` run without the flag therefore ends as `result: incomplete`. The summary has one line, `Needs --trust-repo-tools: ...`, that names each check the flag would turn on. A repo whose ignore file or skip comment hides something from a scanner also ends as `incomplete`, unless the scanner has a switch to disregard it.

## What counts as clean

A run with no confirmed findings has one of three results. The engine writes the reasons into the record itself.

| Result | Meaning |
|---|---|
| `clean` | Every requested part ran, reviewers read files, enough voters returned, and nothing was left out except the known limits below. |
| `partial` | Everything ran, but something was left out or not decided. **Input:** units dropped by `:quick`, files in no unit, files behind an `ignore` glob or a unit's `exclude`, a glob that can be read in more than one way, narrower `agentConfig.globs` or wider `ambiguity.prose.exclude`, `--skip-covered`, `variant.maxSeeds`, a tool's own cap. **Findings:** a confirmed one below `severityFloor`, one the voters could not decide, one hidden by a baseline whose last commit does not carry your email. |
| `incomplete` | A requested part did not run: a dead agent, a scanner that failed or is missing, a reviewer that read no files, too few voters, no units, or an unreadable rulebook. |

Raise a tool cap with `OMISSIONS_MAX`, `VARIANT_SWEEP_MAX` or `AWAIT_MAX_PROJECTS`; the exploit time limit is `EXPLOIT_TIMEOUT` (seconds, default 180).

**Known limits** are listed in the report and do not change the result:

- Files behind the config template's own `ignore` globs: `**/__tests__/**`, `**/*.generated.ts` and `types/database.ts`, spelled exactly so. Any other glob gives `partial`. Code hidden under those three names is not reviewed and the run can still be `clean`, so look at the list.
- `codeql` and `jscpd` when they are not installed. Every other missing scanner gives `incomplete`.

The engine compares the units with the repo's source files, by file type. With inferred units it can do that for up to 1,000 files; a larger repo is `partial` until you list the units in `units.list`.

## Tuning

- **Model routing.** `models.<stage>` sets model and effort per stage; an omitted stage inherits the session model.
- **Verifier depth.** `riskRouting` gives high-risk units more voters and low-risk units fewer. Set `riskRouting.enabled: false` for the same count everywhere.
- **Fan-out cap.** `verify.maxVerifierAgents` (default 400) bounds verification. Critical/high go first; findings over the cap are listed as deferred and unverified.
- **Positive controls.** `positiveControls.max` (default 15; 0 disables).
- **DAST and exploits.** `dast.enabled` is off by default. A PoC runs in a container with no capabilities, a read-only filesystem and time, memory, CPU and process limits. It has network access so that it can reach the target.
- **Patches.** `patch.enabled` unset follows `dast.enabled`; `true` or `false` always wins. Patches are proposals made in a sandbox copy, never merged for you.
- **MCP vulnerability intelligence.** The SCA lens uses the `cve-mcp` and `vuln-intel-ext` MCP servers when present (EPSS, CISA KEV, exploit availability, new CVEs since the last scan, WordPress lookups). `vulnIntel.enabled: false` turns it off. Install: `claude plugin install vuln-intel-ext@cklph` and `npx cve-mcp`.
- **Tested-clean ledger.** `.audit-ledger.json` records each (lens, file) reviewed and found clean, by content hash. `:run --skip-covered` skips ground that has not changed. A snapshot taken before the run keeps files edited during the audit out of it.

Known gaps: the engine does not read `budget.total` or `ensemble`, and does not check feed age (run `/cklph-audit:refresh-feeds` before an SCA or container audit). `git-hotspots.sh` is a standalone tool that no phase runs. The Joern path in `cpg.sh` needs a `joern-query` wrapper on PATH and is untested.

**Measured effect.** `skills/audit-backtest/bench/BASELINE.md` compares the plugin with a plain review on the same model. On its 45 cases the plugin did not beat the plain review: same recall, one extra false positive, about 54% more cost per case.

---

## What you get out

- **`AUDIT-<date>.md`** — a coverage summary (examined X/N per denominator, commands verbatim), the rule-closure coverage matrix, an optional compliance matrix (one sub-section per selected framework: SOC 2, CASA, HIPAA), findings bucketed Critical/High/Medium/Low (each with `file:line`, confidence, remediation bucket, why it's real and how the verifier confirmed it, a concrete fix, and — when DAST/patch ran — exploit PoC evidence and patch diffs), a positive-controls (INFO) section of checked-and-clean patterns, and a closing `## Self-review` section, appended by the engine, with the self-review's open gaps (or why it did not run).
- **A remediation-wave plan** — grouped, ordered fixes (quick wins first within a severity band) ready to hand to `/cklph-os:flow` or `cklph-implementer` waves; `owner-decision` items in their own subsection — they're questions, not work.
- **An updated baseline** (when you run `:baseline`) so the next run is delta-only.
- **An updated `.audit-ledger.json`**: what this run reviewed and found clean, so the next run can report the untested surface.

---

## Cost & honest caveats

- A full multi-lens run on a large repo is a **real token spend** (it's many deep sub-agent reads). Use `:quick` to scope first and lean on the baseline so re-runs are cheap. (`config.budget.total` is advisory today — not yet read by the engine; the Workflow runtime's own token ceiling is the real bound.)
- **Without verify + baseline it floods you** — both are always on for this reason.
- It finds a lot of **pre-existing tech debt**. That's the point of the first run; the baseline is how you stop drowning in it afterward.
- Run it by hand a few times on a real repo before you schedule it or gate on it.

---

## Not built yet

`performance` and `a11y` lenses, a scheduled weekly delta audit, a CLI pre-promotion gate, and automatic handoff of confirmed Criticals to `/cklph-os:flow`. Open research items are in `docs/MASTER-PRACTICE-ROADMAP.md`.
