---
description: Run a scoped, adversarially-verified whole-repo audit (full mode) and write AUDIT-<date>.md
argument-hint: <lenses> [path] [--skip-covered]
---

Use the **audit-run** skill to run a full whole-repo audit. Parse `$ARGUMENTS` as `<lenses> [path]`, where `<lenses>` is a comma-separated list (e.g. `security,correctness,architecture`; add `docs-drift` to audit the `rulesFrom` docs themselves, `agent-config` for the AI tooling layer (MCP configs, settings, hooks, instruction docs), `omission` for the negative-space lens, `fallback` for failures hidden behind a default (run it with `omission`), or `ambiguity` for text a reader can take two ways (policy docs, instructions, doc-to-schema values)) and `[path]` optionally scopes the run to a subtree (e.g. `lib/`). Load `audit.config.yaml` + `.audit-baseline.json` from the target repo, run `audit.workflow.js` in `mode: "full"`, suppress baselined findings, and write the triaged report to `audits/AUDIT-<date>.md`. Then record what was reviewed clean in `.audit-ledger.json`. With `--skip-covered`, files the ledger shows unchanged since a clean review are handed to the reviewers to skip. $ARGUMENTS
