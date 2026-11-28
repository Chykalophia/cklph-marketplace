# Ablation baseline: cklph-audit on vs off

This file says how to produce the numbers and carries the latest ones. When you re-run the
ablation, replace the baseline below with the date, model and commit, and commit this file (never
the raw `results/*.jsonl`, which is gitignored).

## What it measures

The same headless `claude -p` security review runs over every benchmark case twice, with the same
model: once with this plugin loaded through `--plugin-dir` (**on**) and once without it (**off**).
Both runs pass `--setting-sources local --strict-mcp-config`, so no user-installed plugin (an
installed cklph-audit included) and no MCP server loads in either. The "on" run loads a copy of the
plugin with `fixtures/`, `tests/`, `skills/audit-backtest/`, `docs/`, the SPECs and the CHANGELOG
removed, so the verdicts are not on disk for it to find. Each case is one fixture file staged into
a fresh temp dir with its label header removed and a neutral name (`src/handler.ts`).

Per run it records: flagged or not, correct or not, turns, cost and tokens (from the CLI's
`--output-format json` result), duration, and the structured findings.

The table reports, per condition: recall on the vulnerable cases, the false-positive rate on the
safe lookalikes (`fixtures/safe-lookalikes.json`), the false-positive rate on every safe case,
precision, median turns and median cost, then the on-minus-off delta.

## How to run it

```bash
cd plugins/cklph-audit/skills/audit-backtest/bench
node ablate.mjs --model <model> --limit 1       # one case, both conditions: check it works
node ablate.mjs --model <model>                 # every case in the default lenses
node score.mjs results/ablation.jsonl           # re-score everything recorded so far
```

`--dry-run` prints the exact commands without running them. `--lenses`, `--case <id>` and
`--limit` narrow the set. If your shell wraps `claude` in a function that sets
`CLAUDE_CONFIG_DIR`, export it first or pass `--claude-bin`.

The full run is 45 cases times two conditions. Expect it to take a while and cost real money on a
large model.

## Read this before trusting a delta

Claude-BugHunter's eval found that on targets the model has memorized (OWASP Juice Shop), the
skills-on minus skills-off delta was zero or negative: both conditions solved everything, and the
skills only added turns and cost. A benchmark of famous bugs measures the base model, not the
plugin. These fixtures are written for this repo and are not public training data in this form,
and that is the point. Keep adding novel cases, especially ones built from real false positives
and misses found in the wild, and never copy a well-known vulnerable app into the set.

Two more limits:

- A vulnerable case counts as caught when the run reports any finding, not only the planted one.
  Read the `findings` in the JSONL before you claim recall on a specific class.
- The "on" run makes the plugin available; it does not force the full `/cklph-audit:run`
  pipeline. It measures what the lens skills add to an ordinary review prompt. The fixture gate in
  `skills/audit-backtest/SKILL.md` (Mode 1) is the measure of the full pipeline.

## Latest baseline

**2026-11-28, plugin at commit `7e0b0d8`, model `claude-opus-5-5` in both conditions** (the
session default, which the plugin's reviewers inherit: no agent pins a model). All 45 cases, both
conditions, one run each: 90 runs, 0 errors, about $12.40 in total.

| Condition | Recall | FP rate (lookalikes) | FP rate (all safe) | Precision | Median turns | Median $ | Errors |
|---|---:|---:|---:|---:|---:|---:|---:|
| on | 19/21 90% | 0/8 0% | 1/24 4% | 95% | 5.0 | 0.168 | 0 |
| off | 19/21 90% | 0/8 0% | 0/24 0% | 100% | 4.0 | 0.109 | 0 |
| **delta (on - off)** | +0% | +0% | +4% | | +1.0 | +0.059 | |

**Plugin on did not beat plugin off.** Both conditions caught the same 19 of 21 vulnerable cases
and neither flagged a lookalike. The plugin added one turn and about 54% to the median cost per
case ($7.54 against $4.89 over all 45 cases), and it produced the only false positive.

What this shows:

- On these 45 cases, an ordinary review prompt on this model already finds what the lens skills
  find. Loading the plugin as skills did not change a single verdict on a vulnerable case or a
  lookalike.
- The two misses are the same in both conditions and come from the prompt, not the model: the
  ablation asks for exploitable security defects, and `architecture/should-flag/duplicated-knowledge`
  and `omission/should-flag/missing-error-path` are not security defects. Neither condition is
  asked about duplication or missing error paths, so these two cases measure nothing here.
- The one false positive (`data-isolation/should-not-flag/attachment-export-delete-scoped`, on
  condition) reported that account deletion lists only the top level of the user's storage folder,
  and that the CSV export does not escape cells (formula injection). Both may be real defects in a
  fixture labelled safe; earlier gate rounds found two safe fixtures that held real bugs. It needs
  an owner read before anyone relabels or fixes it, so it is counted here as a false positive.

What it does not show:

- Each case ran once. With 21 vulnerable and 24 safe cases a single flip is 4 to 5 points, so the
  +4% is one case, not a trend.
- The "on" run makes the skills available; it does not run the `/cklph-audit:run` pipeline (no
  verifier panel, no recall tools). The fixture gate below measures that pipeline.
- A vulnerable case counts as caught on any finding. For the security and web-auth cases the
  findings in both conditions name the planted class (for example CWE-89 and CWE-918 on the
  injection case, CWE-347 on the unverified JWT). The other lenses were not checked class by class.
- The base model is strong enough to solve this set without help. That is the memorization lesson
  above, even though these fixtures are not public: the set needs harder and more novel cases
  before a plugin delta can show up.

### Fixture gate, security and web-auth (full pipeline)

Same date, commit and model. `/cklph-audit:run`'s engine (`workflows/audit.workflow.js`) ran
through the Workflow tool, one run per lens, in a throwaway gate tree: a plugin copy without
`fixtures/`, `tests/`, this skill, `docs/`, the SPECs, CHANGELOG, README, NOTICE or the backtest
command, and the 19 cases staged as `case-NN/src/<neutral name>` with the label header removed,
under one shuffled numbering, answer key outside the tree. Config: explicit units (one per case),
recon, map, variant and self-review off, risk routing off, 3 verifier voters, verifier effort
high. Scored with `score.mjs` against the answer key.

| Lens | Cases | Recall | Precision | FP rate (lookalikes) | FP rate (all safe) | Held | Tool failures | Cost |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| security | 14 | 6/6 | 6/6 | 0/7 | 0/8 | 0 | 0 | $4.88 |
| web-auth | 5 | 2/2 | 2/2 | 0/1 | 0/3 | 0 | 0 | $3.46 |

Both lenses pass the gate (recall >= 0.8, precision >= 0.7 after verify). Every confirmed finding
on a vulnerable case is the planted class (unescaped XSS, reflected credentialed CORS, the
`user_metadata` admin check, the hardcoded webhook secret, SQL injection and SSRF, the RLS and
definer-function cases, the unverified JWT, the portal-link takeover). The reportability gate let
the `user_metadata` twin through at critical while the `app_metadata` lookalike stayed clean.
Same limits: one run per lens, small corpora.

The ablation design and the memorization warning are adapted from Claude-BugHunter's `eval/`
(elementalsouls/Claude-BugHunter, MIT); see the plugin's `NOTICE.md`.
