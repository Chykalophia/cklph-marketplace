---
name: audit-init
description: Use when a repo has no audit.config.yaml yet, or the user runs /cklph-audit:init. Detects subsystems once and writes audit.config.yaml plus an empty .audit-baseline.json.
---

# audit-init — scaffold audit.config.yaml + .audit-baseline.json

This skill is what `/cklph-audit:init` delegates to. It is a **one-time** scaffold: it inspects the target repo, writes a tailored config, and seeds an empty baseline. After this, the repo is ready for `/cklph-audit:run`.

## STRICT: writes exactly two files

You may write only:
1. `<repo>/audit.config.yaml`
2. `<repo>/.audit-baseline.json`

No application code. Read freely to detect structure.

## Steps

### 1. Refuse to clobber

If `audit.config.yaml` already exists in the repo root, stop and tell the user it's already initialized — point them at `/cklph-audit:run`. Don't overwrite a config the user may have hand-tuned (units, ignore globs, budget). Offer to show the existing file instead.

### 2. Detect subsystems

Map the repo's top-level structure so the config's example units actually match this codebase:

- List the top-level directories (`app/`, `lib/`, `components/`, `src/`, `packages/`, etc.) and any route tree (`app/api/**`, `pages/api/**`). **Detect the framework and its version from `package.json` and use THAT version's conventions** — don't assume from memory.
- Identify high-risk surfaces to seed as units: **auth** (`lib/auth`, `app/api/auth`, and the framework's middleware/edge entrypoint — Next.js ≤15 `middleware.ts` **or Next.js 16+ `proxy.ts`** at root or `src/`; check the installed version, and never report a missing `middleware.ts` as noteworthy — Next 16 renamed it), **billing/payments** (`app/api/billing`, `lib/stripe`), **data mutation / webhooks**, **external I/O / cron**.
- Identify service/repository layers: feature modules (`src/modules/*/application`, `src/modules/*/infrastructure`, the composition root `src/server/context.ts`, the service-role client in `src/server/admin/`) or the older layer-first `lib/services`, `lib/data`, repos.
- Read the repo's own rule files if present (`CLAUDE.md`, `AGENTS.md`, `.coderabbit.yaml`) so `rulesFrom` lists the ones that actually exist.
- Note conventional ignore targets: `**/__tests__/**`, generated files (`*.generated.ts`, `types/database.ts`, `database.types.ts`), build output, fixtures.

This is detection for tailoring — keep it fast. You are not auditing; the scout does deeper unit inference at run time. Explicit `units.list` here is optional (the scout infers when it's absent), but seeding a couple of obvious high-risk units helps quick mode rank well.

### 3. Write `audit.config.yaml`

Start from `${CLAUDE_PLUGIN_ROOT}/templates/audit.config.example.yaml` and tailor it to what you detected:

- Set `lenses: [security, correctness, architecture]` (add `docs-drift`, `omission` — the negative-space lens — and `fallback` with it (failures hidden behind a default), and/or `agent-config` when the repo ships MCP configs, hooks, or agent instructions). Suggest `ambiguity` when the repo ships policy docs (`SECURITY.md`, `CONTRIBUTING.md`, ...) or an instruction layer (skills, agents, commands, `CLAUDE.md`). Sizing rule: if `"${CLAUDE_PLUGIN_ROOT}/tools/safe-git.sh" . ls-files '*.md' | grep -cE '/(skills|agents|commands)/'` is above 40, write `ambiguity.prose.groups` split per top-level package or plugin dir (one review job per group) instead of the default `policy` + `instructions` pair. Leave `ambiguity.code` off.
- Suggest the depth lenses from what the tree shows. Run each probe read-only from the repo root and name the hit that triggered the suggestion; suggest, never add silently. These six lenses cleared the fixture gate once, on small fixture sets (see the CHANGELOG for 1.5.0); every finding is still a reasoning finding, so say it is a candidate for human review.
  - `llm` when `rg -l -t ts -t js -t py -e '@anthropic-ai/sdk' -e "from ['\"]ai['\"]" -e '@ai-sdk/' -e '\bopenai\b' -e 'langchain'` finds app code (not only dev tooling).
  - `data-isolation` when the app is multi-tenant or multi-user: `rg -l -e 'tenant_id' -e 'org_id' -e 'organization_id' -e 'workspace_id' -e 'SERVICE_ROLE'` or Supabase migrations with `create policy`.
  - `web-auth` when it runs its own sign-in: auth callback routes, `exchangeCodeForSession`, `next-auth`/`@auth/`, `jose`/`jsonwebtoken`, password reset or magic-link flows.
  - `client-side` for any browser app (`'use client'`, `postMessage`, `window.location`).
  - `messaging` when it receives webhooks or queue jobs or uses realtime: `rg -l -e 'webhook' -e '@upstash/qstash' -e 'bullmq' -e "['\"]use server['\"]" -e '\.channel\('`.
  - `availability` when it calls paid APIs or sends messages on request: `openai`, `@anthropic-ai/sdk`, `twilio`, `@sendgrid/`, `resend`, or file uploads.
- Seed `units.list` with the high-risk subsystems you found, with real `globs` for THIS repo (or leave `units.list` empty and `autoInfer: true` to let the scout infer — but always set the high-risk ones if obvious).
- Set `ignore` to the patterns that actually apply here. Keep the template's three globs exactly as written where they apply: any other glob that hides a file makes every run `partial`, so add one only when the user wants that, and say so.
- Set `rulesFrom` to the rule files that actually exist in the repo.
- Keep the template defaults for `verify.voters` (3), `verify.maxVerifierAgents` (400 — the fan-out cap; overflow findings are deferred+surfaced, so a huge repo can't blow the 1000-agent runtime cap), `severityFloor`, `budget`, `quick.topN`, `report.dir: audits`, `units.deepMapThreshold` (0.7), `recon.enabled` (true), `recon.quick` (false — quick mode skips recon), `positiveControls.max` (15; 0 disables), `map.enabled` (true — the Map/threat-model phase), `variant` (`enabled: true`, `maxSeeds: 8`, `maxPerSeed: 20` — the sibling-hunt phase), and `riskRouting` (`enabled: true`, `highThreshold: 0.7`, `lowThreshold: 0.4`, `highVotersDelta: 2`, `lowVotersDelta: -1` — verifier depth by unit risk). All are safe on-by-default; leave them unless the repo needs tuning, and note that `map` + `variant` skip in `:quick` mode.

Comment any unit/glob you inferred so the user can verify and pin it.

### 4. Write `.audit-baseline.json`

Write an empty, valid baseline:

```json
{ "version": 1, "findings": [] }
```

This is intentionally empty — the first `/cklph-audit:run` will surface existing tech debt, and `/cklph-audit:baseline` is how the user later accepts what they're deferring.

### 5. Report

Tell the user both files were created, list the units you seeded (so they can pin/adjust), and point them at:

> Next: `/cklph-audit:run security,correctness,architecture` — then `/cklph-audit:baseline` once you've triaged.

Remind them both files are meant to be **committed** (git-trackable audit state).
