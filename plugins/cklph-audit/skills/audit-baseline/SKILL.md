---
name: audit-baseline
description: Use when the user wants to accept or defer open audit findings, or runs /cklph-audit:baseline. Writes them to .audit-baseline.json with a reason each, so later runs show only new findings.
---

# audit-baseline

Make accepting tech debt a **deliberate, annotated act**. This skill turns the findings currently open in the repo (from the latest `AUDIT-<date>.md`) into entries in `.audit-baseline.json`, each carrying a human reason — the equivalent of the CASA "deferred to H-8 (tracked)" notes.

## Inputs

- The latest report under `<report.dir>/AUDIT-<date>.md` (default `audits/`), OR the confirmed-fresh findings from a just-completed `:run`. "Latest" means the most recently modified `AUDIT-*.md` whose front-matter `result` is not `clean`, `partial` or `incomplete`: those records (`AUDIT-<date>-clean.md`, `-partial.md`, `-incomplete.md`) have no findings to baseline, and same-day reruns are written as `-2`, `-3`, so never pick by file name alone.
- The existing `.audit-baseline.json` (created empty by `:init`).

## Procedure

1. **Load** the open confirmed findings. Skip anything already baselined (fingerprint match) — only un-accepted findings are offered.
2. **Walk each finding interactively.** Show `severity`, `title`, `file:line`, the snippet, and the one-line rationale. For each, prompt:
   - **accept** → ask for a free-text `reason` (required; "why is this OK to defer / why is it a known exception"). Capture the author (`by`).
   - **skip** → leave it open (it will re-surface next run).
   - **accept-all** → apply one shared reason to the remaining findings (use sparingly; per-finding reasons are better).
3. **Compute the fingerprint** the way the engine does, as text and not as a hash: `<rule>::<file>::<snippet>`, where `<snippet>` is `normalizedSnippet` (or `snippet`) with runs of whitespace collapsed to one space, trimmed and lower-cased, and the whole string is cut to 400 characters. **The line number is not in it**, so it survives code moving up or down. **Never offer or write a finding whose snippet holds a redaction marker without a tag** (`[REDACTED]`, `<redacted>`, `[REDACTED_KEY]`; anything but `[REDACTED:` and 8 hex digits): it could stand for any secret, so the engine ignores such an entry. Say that it cannot be accepted and that the secret should be rotated. Copy a `[REDACTED:...]` tag as it is (lower-cased) and never put a raw secret in the file. The tag depends on a key that stays on this machine (`tools/lib/redact.mjs`), so a teammate sees an accepted finding that quotes a secret as new. Rotating the secret is the better fix.
4. **Write** the merged set back to `.audit-baseline.json`:

```json
{
  "version": 1,
  "acceptedAt": "<ISO date>",
  "findings": [
    {
      "fingerprint": "ASVS-4.2.2::lib/hooks/use-dashboard-data.ts::supabase.from('orders').select()",
      "rule": "ASVS-4.2.2",
      "file": "lib/hooks/use-dashboard-data.ts",
      "title": "Direct Supabase reads bypass lib/data",
      "reason": "Deferred to H-8 (tracked)",
      "by": "peter"
    }
  ]
}
```

5. **Report** how many findings were accepted, how many were skipped (still open), and the file path written. Commit `.audit-baseline.json` so the next `:run` is delta-only.

## The tested-clean ledger, its counterpart

The baseline records findings you **accepted**. `.audit-ledger.json`, written by `:run` through `tools/ledger.mjs`, records what was **reviewed and found clean**: one entry per (lens, file) with the file's blob hash, the commit and the date. A file stays covered only while its content is unchanged. `ledger.mjs status --repo .` reports covered, changed and never-reviewed files per lens; `/cklph-audit:run --skip-covered` hands the covered ones to the reviewers to skip. A baselined finding keeps its file off the clean list: accepted debt is not clean ground. The ledger is capped (`ledger.maxBytes`, default 1 MB) and rotates its oldest entries into `.audit-ledger.1.json`, held to the same cap. Commit both files with the baseline.

## Guarantees

- **Read-only on application code.** The only write is `.audit-baseline.json`.
- **No silent acceptance.** Every accepted finding has a `reason` and a `by`.
- **Idempotent.** Re-running offers only findings not already in the baseline.
- A subsequent `:run` suppresses any fresh finding whose fingerprint is baselined and notes the suppressed count in the report.
