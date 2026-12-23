# cklph-os

The dev-workflow spine of the cklph marketplace: a phase loop, adversarial review agents,
daily-rhythm skills and quality-gate hooks. The marketplace [README](../../README.md) has the
overview, the phase table and the hook list; this file is the inventory.

## Install

```bash
/plugin marketplace add Chykalophia/cklph-marketplace
/plugin install cklph-os@cklph
```

Restart the CLI afterwards. Hooks are CLI-only. Skills, commands and agents are expected to load in
Claude Desktop through the marketplace too; STANDARD.md §3 tracks that as still to be verified.

## What's inside

| Kind | Contents |
|---|---|
| Phase loop | `challenge` → `refine` → `spec` → `plan` → `build` → `review` → `verify` → `ship`, chained by `flow` (`/cklph-os:flow <goal>`). `survey` fills scope gaps by hand between `refine` and `spec`. Every marker a phase or agent emits is listed in `skills/flow/markers.md`. |
| Agents | `cklph-implementer` (one task per dispatch), `cklph-reviewer` (code review and plan-check), `red-team` (high-stakes review) |
| Daily rhythm | `triage`, `decide`, `daily-frame`, `weekly-review`, `learn`, `stocktake` |
| Engineering | `goal` (`/cklph-os:goal <chore and its check>`: a Ralph loop until the check passes or the round cap is hit), `api-design`, `debugging`, `browser-debug`, `click-path-audit`, `design`, `frontend-ui`, `performance`, `security-hardening`, `simplify` |
| Working style | `start-here` (read first: instruction priority and routing), `reply-shape`, `writing`, `handoff`, `harness-limits`, `authoring` |
| Scripts | `scripts/marker.sh` (reference parser for the marker contract), `scripts/attack-tests.sh` (lock and check review attack tests), `scripts/goal-start.sh` (starts `goal`'s Ralph loop) |
| Hooks | `pre-commit-gate`, `nextjs-quality-check`, `security-check`, `destructive-command-gate`, `skill-usage-log`, `reply-shape-context`, `gateguard` (opt-in) |

## Challenge and cross-model review

`challenge` is phase 0 of `flow`: a fresh-context check that an incoming task is the right task,
split into atomic asks, with the context it needs. It runs on every task that enters `flow`; a
trivial one gets a three-line pass. It ends `## TASK READY`, `## TASK QUESTIONS` (a hard gate in
every mode, so an unattended agent never builds on an open question) or `## TASK REJECTED` (with
`file:line` evidence). Run it alone with `/cklph-os:challenge <the task>`.

Review runs on a different model from the builder whenever one is available, with the same prompt
and the same markers (`skills/review/cross-model.md`). The reviewer and red-team agent files are
written so any agent that can read files and run a shell can follow them, which lets an external
orchestrator hand those steps to another model.

## What the gates do and don't protect against

The hooks catch mistakes. They are not containment: an agent that means to get past one can, for
example through a script or by editing files the hook reads. Use Claude Code permissions, a sandbox,
branch protection and least-privilege credentials for anything that must hold.

- `destructive-command-gate` matches the command text. Its bypass prefix, `CKLPH_ALLOW_DESTRUCTIVE=1 `,
  is written by the agent, so the gate answers it by asking you to confirm. Some permission modes may
  skip that question.
- `pre-commit-gate` checks what the commit will hold, including `git add … && git commit` and
  `commit -a` in one call. When it can't work that out, for example after `git reset` or
  `git merge --squash` in the same call, it blocks and asks for staging in its own call.
- Both gates block a command that names something they guard and can't be read to its end: an open quote or `$( )`, or a broken `awk`.
- `pre-commit-gate` runs the project's own `tsc`, `eslint` and ESLint config, on purpose. In a repo
  you don't trust, that is the repo's code running as you: disable the plugin there.
- `security-check` and `nextjs-quality-check` (Next.js projects only) advise after the edit; they block
  nothing. `security-check` knows a few key formats, not every secret.
- They need `jq` or `python3`. With neither, the gates do nothing and say so.

## GateGuard (opt-in)

`hooks/gateguard.sh` denies the first Write/Edit to each file in a session and asks the agent to
state the facts the edit depends on (importers, affected exports, the data's real shape, your
instruction quoted verbatim). The retry goes through regardless: it prompts the investigation, it
does not check it. Off by default. Turn it on per project in
`.claude/settings.local.json`:

```json
{ "env": { "CKLPH_GATEGUARD": "sensitive" } }
```

`sensitive` gates only money, auth, migration, secret and CI paths; `all` gates every file in the
project. `CKLPH_GATEGUARD_EXEMPT="docs/*:*.lock"` skips paths. Denials are logged (no paths) to
`~/.claude/cklph-usage/gateguard.jsonl` (or `$CKLPH_USAGE_DIR`) for the weekly review. Full rules: the hook's header.

## Tests

```bash
bats test/                                                   # hook and script tests, from the repo root
python3 test/mutate-scripts.py .                             # reinjects 83 bug shapes into throwaway copies of the scripts; each must turn a test red
bash plugins/cklph-os/hooks/tests/destructive-command-gate.test.sh   # the gate's own suite
bash plugins/cklph-os/hooks/tests/gateguard.test.sh                  # GateGuard's suite
```

Set `GATE_TIME_SCALE=3` on a slow or loaded machine; the timing limits are tuned on an
Apple-silicon Mac.

## History

[CHANGELOG.md](./CHANGELOG.md). Adapted material is credited in a `NOTICE.md` beside it: in each
adapted skill's folder, `hooks/NOTICE-destructive-command-gate.md` and `hooks/NOTICE-gateguard.md`.
