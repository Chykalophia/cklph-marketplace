<div align="center">

# 🧩 cklph-marketplace

### Peter's personal **Claude Code marketplace** — composable plugins for dev workflow, framework opinions, WordPress/design pipelines, auditing, and CRO.

[![Tests](https://github.com/Chykalophia/cklph-marketplace/actions/workflows/test.yml/badge.svg)](https://github.com/Chykalophia/cklph-marketplace/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](./LICENSE)
![Claude Code marketplace](https://img.shields.io/badge/Claude_Code-marketplace-d97757)

*Built by [Chykalophia](https://chykalophia.com) · maintained by [@PiotrKrzyzek](https://github.com/PiotrKrzyzek)*

</div>

---

> [!NOTE]
> **TL;DR** — One marketplace (`cklph`), thirteen plugins that layer on each other:
> a dev-workflow spine, Next.js + Supabase patterns, auditing and monitoring, a WordPress and
> design pipeline, diagrams, and CRO research. Install only what you need.

---

## 🧩 The plugins

**Core**

| Plugin | What it does | When you want it |
| --- | --- | --- |
| **`cklph-os`** | Dev-workflow spine — phase loop (`challenge → refine → spec → plan → build → review → verify → ship`, plus `survey` run by hand for scope gaps), three adversarial agents (`cklph-implementer` / `cklph-reviewer` / `red-team`), daily-rhythm primitives (`triage` · `decide` · `daily-frame` · `weekly-review`), self-improvement loop (`learn`), skill hygiene (`stocktake` + a local usage log), and quality-gate hooks, including a destructive-command gate and an opt-in fact-forcing gate (`gateguard`). | **Always.** This is the core. |
| **`cklph-nextjs`** | Opinionated Next.js + Supabase patterns layered on top of the official `vercel:*` skills — feature-module architecture (layered inside, enforced by dependency-cruiser), mutation security checklist, RLS + app policies, data-layer abstraction rules, 15 review pitfalls, full stack coverage. | If you work in Next.js + Supabase repos. |

**Auditing and monitoring**

| Plugin | What it does | Pairs with |
| --- | --- | --- |
| **`cklph-audit`** | Whole-repo security and correctness audit: scanner-backed lenses, adversarial verification of every finding, optional DAST (the app booted via Docker Compose, or its local dev server) with exploit checks in an isolated Docker sandbox, and a report with fix waves. | `cve-mcp` + `vuln-intel-ext` (optional enrichment) |
| **`vuln-intel-ext`** | MCP sidecar: what new advisories hit my dependencies since the last scan, dependency snapshots, feed status, WordPress vulnerability lookup. Extends `cve-mcp`. | `cklph-audit` |
| **`cklph-regression-watch`** | Baseline a live or staging site, re-check it, and report only confirmed regressions (availability, SEO, tracking, visual; user journeys are scaffolded for a staging pilot). | — |

**WordPress and design pipeline** (each works alone; together they take a Figma design to a verified Elementor page)

| Plugin | What it does | Pairs with |
| --- | --- | --- |
| **`cklph-wp`** | wp-cli over SSH (`cwp`): managed-host connections, posts/meta/options/media, hosting gotchas. | foundation for the rest |
| **`cklph-elementor`** | Read and write Elementor data programmatically: the `_elementor_data` model, CSS/responsive gotchas, templates and conditions, the Kit. | `cklph-wp`, `cklph-visual-qa` |
| **`cklph-figma`** | Read designs and tokens from the Figma MCP, audit a file for dev hand-off into a ClickUp fix list, and preflight and verify Figma writes. | — |
| **`cklph-visual-qa`** | Headless-Chrome screenshots, crop/compare, overflow probes, an adversarial visual-reviewer agent with a page-shape review, type, layout and page-shape lints (impeccable, Hallmark) and a copy lint, all respecting a site's design exceptions. | `cklph-figma` |
| **`cklph-figma-to-wp`** | Orchestrates design → tokens → Elementor JSON → draft → visual check. | all four above |

**Strategy and research**

| Plugin | What it does | Pairs with |
| --- | --- | --- |
| **`cro-research-reporting`** | Evidence-tagged conversion audits, voice-of-customer research, A/B test sizing and readouts, deep sourced research, conversion copy, and render-safe reports. | — |
| **`cklph-youtube`** | A YouTube video's transcript through a fallback chain that survives cloud-IP blocks; dependencies stay in a private venv. | `cro-research-reporting` |

**Diagrams**

| Plugin | What it does | Pairs with |
| --- | --- | --- |
| **`cklph-diagram`** | Accessible, brand-correct diagrams in 46 types as HTML with inline SVG, exported to SVG, PNG, GIF and MP4. Refuses to render a client whose brand is not onboarded. Client brands stay in `~/.config/cklph-diagram/brands/`. | — |

Each plugin's `README.md` has the details; `.claude-plugin/marketplace.json` is the catalog.

---

## 🚀 Quick start

**Add the marketplace once:**

```bash
/plugin marketplace add Chykalophia/cklph-marketplace
```

**Install only what you want:**

```bash
/plugin install cklph-os@cklph            # the dev spine — always
/plugin install cklph-nextjs@cklph        # only if you work in Next.js + Supabase
/plugin install <name>@cklph              # any other plugin from the tables above
```

Restart your CLI after install so the skills load.

> [!TIP]
> **Claude Desktop** — add the marketplace under **Settings → Plugins**, point at this repo, then install. Skills, commands, and agents load there. **Hooks are CLI-only.**

---

## 🧠 Where to begin — the `start-here` skill

`cklph-os` ships a **`start-here`** skill that runs at the start of every task. It sets instruction priority, routes you to the right skill before you act, and applies context-discipline rules (trust tiers · A/B/C confusion stop-templates · marker hygiene). **If you read one skill before using anything else, read this one.**

---

## 🔧 The build flow (`cklph-os`)

Eight composable phases — run one standalone, or chain them with the orchestrator.

| Phase | Command | Does |
| --- | --- | --- |
| challenge | `/cklph-os:challenge` | check the incoming task is right and has what it needs |
| refine | `/cklph-os:refine` | sharpen a vague idea *(optional)* |
| spec | `/cklph-os:spec` | requirements + acceptance criteria |
| plan | `/cklph-os:plan` | decompose into a wave task-graph |
| build | `/cklph-os:build` | execute via sub-agent waves |
| review | `/cklph-os:review` | adversarial review (standard or red-team intensity) |
| verify | `/cklph-os:verify` | run checks + walk acceptance criteria |
| ship | `/cklph-os:ship` | open a PR |

> [!TIP]
> **`/cklph-os:flow <goal>`** runs the whole loop and asks your mode first:
> **full-agentic** · **partial** · **interactive**.

**`/cklph-os:goal <chore>`** runs a small, checkable chore in a loop until it is done, outside the eight phases.

`survey` (gap-fill across users / devices / edges / cross-cutting concerns) is not a `flow` phase:
invoke the `cklph-os:survey` skill yourself between `refine` and `spec` when the scope has gaps.

---

## 🛡️ Quality-gate hooks (CLI only)

- **`pre-commit-gate`** — TypeScript + ESLint + Semgrep on every `git commit`, including `git add … && git commit` and `git commit -a` in one call (when it cannot tell what a call will stage, it asks for two). It runs the project's own `tsc` and ESLint. Skips merge commits and bulk stages (>500 files). Lints `SKILL.md` descriptions for the YAML colon-space trap. Configurable warning budget via `CKLPH_ESLINT_MAX_WARNINGS`.
- **`nextjs-quality-check`** — App Router patterns and `'use client'` discipline on Next.js file edits.
- **`security-check`** — advisory secret scanning on every edit (gitleaks + bandit if installed).
- **`gateguard`** (opt-in, off by default) — denies the first Write/Edit to each file in a session and asks the agent to state what the edit depends on (importers, affected exports, the data's real shape, your instruction quoted verbatim); the retry goes through regardless, so it prompts the investigation rather than checking it. `CKLPH_GATEGUARD=sensitive` (money, auth, migrations, secrets, CI) or `all`, set per project under `env` in `.claude/settings.local.json`.
- **`destructive-command-gate`** — blocks Bash calls that destroy work or data (`rm -rf` on a root, force push, `git reset --hard`, DROP/TRUNCATE through a SQL client, `docker system prune` and more) and names the safer form. User-approved bypass: the `CKLPH_ALLOW_DESTRUCTIVE=1 ` prefix, which exempts the whole Bash call and makes Claude Code ask you first. It guards against mistakes; it does not contain a hostile agent.
- **`skill-usage-log`** — logs skill invocations locally to `~/.claude/cklph-usage/skills.jsonl` for `stocktake`. Nothing leaves the machine.
- **`reply-shape-context`** — at session start, adds the `reply-shape` rules (answer first, short steps, one next action) to the context. `CKLPH_REPLY_SHAPE=off` disables it.

---

## 🖥️ Surface support (honest)

| Layer  | CLI | Desktop / Cowork           | Web                   |
| ------ | :-: | -------------------------- | --------------------- |
| Skills | ✅  | ✅ *(via marketplace UI)*  | repo-committed only   |
| Hooks  | ✅  | ❌ *(CLI-only)*            | ❌                    |
| MCP    | ✅  | ✅ *(claude_desktop_config)* | connectors          |

> [!TIP]
> **Using another AI tool?** Cursor, Warp, VS Code/Copilot, Windsurf, Cline/Roo, and even chat-only AIs can run cklph — host the `claude` CLI in their terminal, or port the skills into their native rules/commands. Step-by-step per tool → **[Using cklph outside Claude Code](./docs/using-with-other-tools.md)**.

---

## 🗂️ Repository layout

```text
cklph-marketplace/
├── .claude-plugin/marketplace.json   # registers every plugin
├── plugins/
│   ├── cklph-os/                     # dev workflow spine
│   │   ├── .claude-plugin/plugin.json
│   │   ├── skills/                   # start-here + flow + phases + support + daily-rhythm + learn
│   │   ├── agents/                   # cklph-implementer · cklph-reviewer · red-team
│   │   ├── commands/                 # /cklph-os:flow + per-phase commands
│   │   ├── CHANGELOG.md              # cklph-os version history
│   │   └── hooks/                    # pre-commit-gate · nextjs-quality-check · security-check · destructive-command-gate · gateguard · skill-usage-log · reply-shape-context
│   ├── cklph-nextjs/                 # Next.js + Supabase house style (17 skills)
│   └── …                             # one directory per plugin in marketplace.json
├── scripts/scan_identifiers.py       # client-name guard (the git hooks run it)
├── scripts/check_catalog.py          # manifests, versions and frontmatter (CI runs it)
├── .githooks/                        # pre-commit · commit-msg · pre-push, opt-in: git config core.hooksPath .githooks
├── templates/                        # AGENTS.md · CLAUDE.md · STATE.md starters
├── test/                             # bats tests for the hooks
├── STANDARD.md                       # the spec everything follows
└── CHANGELOG.md                      # marketplace-level events only (each plugin has plugins/<name>/CHANGELOG.md)
```

Each plugin has its own `plugin.json`, `README.md`, and `CHANGELOG.md` inside its `plugins/<name>/` directory.

---

## 🎯 Principles

1. **Lean** — thin spine, depth in lazy refs.
2. **Boring wins** — pick the obvious, transparent option.
3. **DRY** — extract at 3+ duplicates.
4. **Spine, not walled garden** — compose with installed specialists.
5. **Evidence over vibes** — verify > looks-right.

📖 Full design → **[STANDARD.md](./STANDARD.md)**

---

## 🔒 Client-name guard

Client names must never land in this public repo. `scripts/scan_identifiers.py` hashes every run of one
to four words in a file (sha256, lowercased, joined without spaces) and fails when a hash is on the
client denylist. The denylist is not here: hashes of names can be guessed, so it lives in the private
marketplace. The scanner reads it from `$CKLPH_IDENTIFIER_DENYLIST`, or from a
`cklph-marketplace-private` checkout next to this one, and fails closed (exit 2) when it finds neither.

`scripts/scan-credentials.sh` refuses known key formats. CI runs it on every tracked file.

Three hooks run both scans: `pre-commit` on what you staged, `commit-msg` on the message, and `pre-push` on every
commit the remote does not have yet, so a name that a later commit removed is still caught. Turn them on once per
clone. They are a safety net: `--no-verify` skips them.

```bash
git config core.hooksPath .githooks
python3 scripts/scan_identifiers.py            # scan every tracked file by hand
```

The private marketplace's `scripts/check.sh` also scans this checkout when it sits beside it.

---

## 🧪 Testing

```bash
python3 scripts/check_catalog.py                        # manifests, versions, frontmatter (needs PyYAML)
python3 test/check_catalog_test.py
bats test/                                              # cklph-os hooks, incl. the destructive-command gate
bash plugins/cklph-wp/tests/cwp.test.sh                 # cwp, against a fake ssh
bash plugins/cklph-elementor/tests/el-tools.test.sh
bash plugins/cklph-youtube/tests/get_transcript.test.sh # offline, no network
(cd plugins/cro-research-reporting && python3 -m unittest discover -s tests)
node --test plugins/cklph-audit/tests/*.test.mjs        # scanner wrappers against fake scanners
node --test plugins/cklph-figma/tests/*.test.mjs
node --test plugins/cklph-visual-qa/tests/*.test.mjs
(cd plugins/vuln-intel-ext && npm ci && npm test)
(cd plugins/cklph-regression-watch && npm ci && npm test && npm run self-test)   # needs Chromium
bash plugins/cklph-diagram/scripts/verify.sh                               # needs Chrome and ffmpeg
```

CI runs all of these on every push (see the badge up top), plus the two Next.js proof suites in `docs/proof/`.

---

## 🤝 Contributing and security

[CONTRIBUTING.md](./CONTRIBUTING.md) says how a change reaches `main`. Report a vulnerability as
[SECURITY.md](./SECURITY.md) describes, never in a public issue.

---

## 📄 License

[MIT](./LICENSE) © 2026 [Chykalophia](https://chykalophia.com)
