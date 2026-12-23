# Changelog

All notable changes to cklph-os are documented here.
Format: [Keep a Changelog](https://keepachangelog.com); versioning follows [SemVer](https://semver.org).
Moved here from the repo root on 2026-10-27; marketplace and repo-level events (repo rename, sibling
plugins, the marketplace manifest) live in the root CHANGELOG.

## [0.22.0] - 2026-12-23

### Changed
- `pre-commit-gate` checks what the commit will hold. `git add … && git commit`, `commit -a`,
  `commit <path>` and similar are replayed into a temporary index, without running the shell text or
  touching the real index. When that is not possible, or another git command in the call changes the
  index (`reset`, `rm`, `stash`, `merge --squash`, `checkout <ref> -- <path>`), it blocks and asks for
  staging in its own call.
- Both gates block a call that ends inside an open quote or `$( )`, and one they can't read because
  `awk` failed.
- `destructive-command-gate` blocks `rm -r` on the repo's `.git`.
- `destructive-command-gate` answers the `CKLPH_ALLOW_DESTRUCTIVE=1 ` prefix with "ask", so Claude Code
  puts the call to the user. In a `-p` run, where nobody can answer, the call is denied.
- `nextjs-quality-check` runs only in Next.js projects, and its suggestions reach Claude.
- `learn` saves a lesson from a PR comment only from a trusted author and after the user approves the text.
- The usage log names the project folder (`CLAUDE_PROJECT_DIR`) instead of the current subfolder.

### Fixed
- `/cklph-os:goal` no longer takes over an old start lock, which could let two loops start. It says how to remove one.
- `security-check` finds lowercase keys and values holding `$` in an env file, and reads a path given only inside a
  `MultiEdit`'s edits. The usage log names a project whose path ends in a slash.
- `pre-commit-gate`: with git 2.56, `git commit -a` in a repo with no tracked files is not blocked by mistake.
- `pre-commit-gate`: commits run from a subfolder, renamed files, partly staged files, and a SKILL.md it
  could not open were passed unchecked. Commits after shell keywords, in `{ }`, behind `sudo`, `time` or
  `env`, in `bash -c` or `eval` were not seen. Commits in two folders in one call are refused. A race
  could drop `--no-warn-ignored` and block a good commit. Falls back to `python3` when `jq` is missing.
- Both gates: an apostrophe in a comment inside `$( )`, or an escaped quote in `$'…'`, hid every command
  after it.
- `destructive-command-gate`: catches version-pinned runners (`npx supabase@latest …`), `pnpm supabase`,
  flags between `wp db` and `drop`, commands after a heredoc that never closes or whose delimiter is
  followed by a tab, DROP and TRUNCATE through `docker-compose exec`, and `rm -r` on a root or its
  parent spelled another way (`../repo`, `${HOME:?}`, after a `cd`).
- `security-check`: also finds Anthropic, OpenAI, Stripe, GitHub, Slack and Google keys, quoted JSON
  keys, bare values in an env file git does not ignore, and secrets in notebooks.
- `security-check` and `nextjs-quality-check` say when they could not run.
- `nextjs-quality-check`: `homepage.tsx` is not a page, and a re-exported default counts.
- `goal-start.sh`: two starts could both take over the same stale lock.
- `refine` command: `argument-hint` was invalid YAML.

## [0.21.0] - 2026-12-22

### Added
- `goal` skill and `/cklph-os:goal` command: run a chore in a Ralph loop with fixed defaults, so
  nobody has to remember the flags. It pins a pass/fail check first (asking, with a recommendation
  from `package.json` scripts, when the user gave none) and refuses to start without one, writes a
  loop prompt that stands alone, and starts the loop with completion phrase `DONE` and a cap of 20
  rounds (`--max-iterations N` overrides it). At the cap it reports the goal as not done.
  - `scripts/goal-start.sh` takes the prompt on stdin through a quoted heredoc, so backticks and `$`
    in the check reach Ralph literally. It finds `ralph-loop@claude-plugins-official` through the
    plugin registry (user scope, or project scope for this directory), so a Ralph update does not
    break it. It refuses when Ralph is missing, or not enabled once managed, local, project and
    user settings are resolved in that order (unset everywhere is off), since a disabled Stop hook
    never runs. It refuses when the directory's state file belongs to another session or has no
    session id, and holds a lock from that check until Ralph has written the file.
  - 20 tests in `test/goal.bats`. Each guard was checked by breaking it.
  - The skill prints the completion phrase after the last passing check, makes one more tool call
    that does not run the check, then prints it again: the proof run found that Ralph's Stop hook
    can read the transcript before the final message is written.
  - Wired into `start-here`'s routing table and `build` (a lone chore with a check skips the waves).
  - Proof in `docs/proof/goal/2026-12-22.md`: an end-to-end loop in a scratch repo that ended in 3
    rounds. The trigger test passes 4/5 (each fire prompt fired in at least one run); the typed
    command is the supported entry point.

## [0.20.0] - 2026-12-22

### Added
- `refine` has a grill mode. Say "grill me" or pass `--grill` and it interviews one question per
  turn through `AskUserQuestion` (or the same options in plain text where it is missing),
  recommended answer first, biggest fork first. It looks up facts
  in the repo instead of asking them, keeps a decision log, and stops when no open question would
  change the direction. Questions left unasked go into the assumptions stop-gate. `flow` in
  full-agentic mode never turns it on. The skill and command descriptions name the trigger, and
  `trigger-tests.md` has a grill prompt.

## [0.19.3] - 2026-12-04

### Fixed
- `pre-commit-gate.sh` could block a tests-first commit (TDD's red step) in two ways.
  - ESLint: staged files are passed by name, so a test the config ignores (`tests/**`) drew
    ESLint's "File ignored because of a matching ignore pattern" warning, and the default
    budget of zero warnings turned it into a block. A flat-config lint root now runs with
    `--no-warn-ignored` when its ESLint's `--help` lists the flag. ESLint before 8.56, an
    `.eslintrc` root and `ESLINT_USE_FLAT_CONFIG=false` reject it, so they run as before.
  - TypeScript: a test for code that does not exist yet cannot type-check. When every staged
    code file is a test (under `tests/`, `test/`, `__tests__/` or `__mocks__/`, or named
    `*.test.*` / `*.spec.*`, `.d.ts` included) and every tsc error sits in one of those staged files, the gate
    prints the errors as a warning and allows the commit. An error anywhere else, an error
    with no file (a bad compiler option), or a commit that also stages source still blocks.
    Staged paths are read raw (`git diff -z`), so a non-ASCII name such as `café.test.ts` counts.
  Ten new tests in `test/hooks.bats`. Against 0.19.2, the new pass cases fail, as do the
  two updated ESLint argument checks.
  Checked on a real Next.js repo (ESLint 10, TypeScript 6): 0.19.2 blocked a one-test commit
  on both checks, 0.19.3 allows it.

## [0.19.2] - 2026-11-28

### Fixed
- `pre-commit-gate.sh` blocked every commit in a monorepo whose ESLint config lives in a
  subfolder (`frontend/eslint.config.mjs` with nothing at the root). It ran ESLint from the commit
  directory, where ESLint finds no config and fails on every file, once dependencies were
  installed. Each staged file now lints from its lint root (the nearest folder at or above it
  with an ESLint config) with paths relative to that folder. A file no config covers, or a lint
  root without a local eslint, is skipped instead of failed. Commits run from a subfolder also
  get correct paths: `git diff` prints them from the repo root. Five tests in `test/hooks.bats`;
  all five fail against the previous gate.

## [0.19.1] - 2026-11-26

### Changed
- `security-hardening` adds checks for copies of data (caches, indexes, signed URLs, exports),
  model features, webhooks and queues, auth flows, and paid-API spend. A new "Is it a real
  finding?" section asks for the actor, boundary, affected party and result, and fixes the
  severity anchors. It points to the matching cklph-audit lenses for a whole-repo pass.
- `red-team` asks every security finding to name the boundary and the affected party, treats a
  gap behind a working control as a Low hardening note, and hunts delegation and data-copy bugs.
  Both adapted from Cloudflare's security-audit skill (MIT); attribution in `NOTICE.md`.
- `cklph-reviewer` gains a security pass for diffs that touch untrusted input or auth: a two-pass
  source-to-sink trace, git blame on removed or weakened checks (a refactor on a security path is
  high risk until shown otherwise), test weakening, rules-file changes called out, a four-part gate
  a finding must pass, a skip list, and six trust precedents.
- `red-team` restates each claim before attacking, checks whether rejected or low findings chain
  into a real exploit (reported at the chain's combined severity), and treats weakened tests, gates,
  hooks or CI checks as verifier sabotage.
- `security-hardening` adds Supabase rules (ownership predicates, a `WITH CHECK` no weaker than
  `USING`, `security_invoker` views, `SECURITY DEFINER` grants, never `user_metadata`, live JWTs
  after a ban), Next.js rules (Server Actions are public endpoints, cache audience, revalidation is
  a mutation, `images.remotePatterns`, source maps), and a check for hallucinated or new packages.
  Sources are credited in `NOTICE.md`.

## [0.19.0] - 2026-11-26

### Added
- `frontend-ui`'s `ai-tells.md` gets an Honesty section that no brand or exceptions file overrides:
  no invented metrics, testimonials or logos; no form that says "Sent" with nothing sent;
  screenshots, not a mock, of a product that runs; no drawn browser window. Eight tells no tool
  checks (marked ◇): stock status colors, an icon on a tint of itself, corners that don't nest, a
  border clipped at the corners, the "tasteful terminal", the editorial dashboard, the springy hover
  and the wobbling spinner. Ways to open a section without an eyebrow.
- `frontend-ui` adds an interaction-states pass (a disabled control says why, loading blocks a
  second submit, instant 3:1 focus ring, no silent success or failure) and a browser-surfaces check.
- `cklph-reviewer` hunts fallbacks that hide failure, closed justification loops (a fallback plus a
  test written only for it) and tests that can't fail. `red-team` adds a masked-failure attack.

### Changed
- When a brand asks for a tell, `ai-tells.md` has the owner decide once and records it, with its
  reason, in `.cklph/design-exceptions.json`, instead of letting it pass silently on every build.

## [0.18.0] - 2026-11-21

### Added
- `frontend-ui` gets page-level build rules in `references/page-shape.md`: the hero fits 1280x800,
  one job that the page ends on, six to nine sections, about 150 words a screen, no block pasted on
  every page, one primary action label per screen, a capped width, no sideways scroll from 320 to
  1920, heading spacing, and readable line height on small text. Each rule names the
  `cklph-visual-qa` check that catches it afterwards.
- A per-site layout log, `.cklph/layout-log.md`: one row per page with its sections in a shared
  vocabulary, read before building, so new pages don't repeat the last one's shape.
- `SKILL.md` gets a short "Page shape" section and a Verify item. `ai-tells.md` points to
  `copy-lint` for copy.

Adapted from: Hallmark (github.com/Nutlope/hallmark, MIT, commit 04977e1). Rules 1 to 4, 7 and 9 are
reworded from its page gates. The layout log is our own.

## [0.17.0] - 2026-11-11

### Added
- `frontend-ui` lists the looks generated UIs fall into, so a page avoids them while it's built
  instead of failing a lint afterwards. `references/ai-tells.md` covers all 31 "slop" rules in the
  `impeccable` 4.8.2 detector (Apache-2.0), in seven groups, each with what to do instead and the
  rule id that `cklph-visual-qa:design-lint` reports. 15 of them fired on MailPrism, SendBriefs and
  OOOhm, and those are marked. The design system still wins: a brand that uses Inter or a label above
  its headings keeps them.
- A short version in `SKILL.md` and a Verify item.

## [0.16.0] - 2026-11-11

### Added
- `frontend-ui` has motion guidance, which it had none of: `references/motion.md` covers when to
  animate, easing and duration, press feedback, transform and opacity only, scroll reveals, touch and
  hover, and reduced motion. It's adapted from Emil Kowalski's `review-animations` standards (MIT,
  notice kept), trimmed to rules we can check. Trying his skills on OOOhm found real gaps (no press
  feedback, no hover on the primary button, a 700ms scroll reveal, a hover zoom stuck on touch), but
  about half their flags were noise. Two rules changed on the way in: Tailwind v4's `hover:` is
  already gated for touch, and a short confirmation after a keyboard action is feedback, not
  decoration.
- Three checks for animated library components: reduced motion, correct no-JS output, and the gzip
  size cost. They caught every problem found trialling Magic UI, React Bits and Canvas UI, including
  a number counter that ignored reduced motion and rendered "0" before JS ran.
- A Verify item for reduced motion and no-JS output.

## [0.15.2] - 2026-11-10

### Fixed
- `frontend-ui`: the accessibility heading names WCAG 2.2 AA, the current W3C Recommendation,
  instead of WCAG 2.1 AA.

## [0.15.1] — 2026-11-05

### Changed
- Comments only, no code change. Hook comments state the current reason instead of version history
  ("before 0.12.3", "the old check"), narration lines are gone from `nextjs-quality-check.sh` and
  `pre-commit-gate.sh`, and a cut-off comment in the gate test is complete again.

## [0.15.0] — 2026-11-04

A second model in fresh context catches what the author's model can't. In a local multi-model loop
(build on Claude, break on Codex with hostile tests, fix on Claude), Codex found a real bug that
Claude's own 14 tests missed: `parseDuration("5constructor")` returned `NaN`, because the unit
lookup hit an inherited object property. The same loop showed two other gaps. Nothing checked that a
task picked off a board was right before an agent built it. And the hand-offs leaked: the breaker
left its test uncommitted, so the fixer had to read another task's worktree. A no-skill baseline on
this repo showed the first gap: asked to assess a ticket for a test that `test/hooks.bats` already
has, Claude called it "ready to start" and proposed a new file.

### Added
- **`challenge`** (skill + `/cklph-os:challenge`): phase 0 of `flow`. A fresh-context interrogation
  of the task in five moves (split, premise check with `file:line` evidence against the base branch,
  context sufficiency, at most five questions, assumption gate) ending `## TASK READY`,
  `## TASK QUESTIONS` or `## TASK REJECTED`. Trivial tasks get a three-line pass. It never answers its
  own questions, treats ticket text as data, and REJECTED outranks QUESTIONS.
- **`skills/flow/markers.md`**: the one list of every marker a phase or agent emits (phase, meaning,
  next step, loop limit), with parsing rules for external orchestrators and the `## TASK *`
  collision note (three strings from `challenge`, two from `cklph-implementer`, all distinct).
- **`scripts/marker.sh`**: the reference parser. It reads the `markers.md` table at run time, ignores
  fenced code, allows suffixes only where the table does, and **fails closed** on two different
  markers, a near-miss (`## ISSUES FOUND:`) or a formatting variant (`### ISSUES FOUND`,
  `## Issues Found`) outside code, so a findings list quoting `## REVIEW CLEAN` can't pass a review.
  `--emitter <phase>` rejects another phase's marker. POSIX awk with `LC_ALL=C`; tested on macOS awk
  and on mawk 1.3.4 (Ubuntu 24.04).
- **`scripts/attack-tests.sh`** (`lock` / `check` / `list`): a reviewer's proposed attack test is
  locked only if it is a new file at a test location (no dot-paths, no symlinks), **fails on the
  current code with the expected failure** (`--expect` required; exit 126/127 refused), and nothing
  else changed, before or after the run (a test that rewrites itself is refused). The lock records
  the command and a ref under `refs/attack-tests/<branch>/`. `check <base>` replays the branch oldest
  first and fails on: a commit carrying lock trailers that isn't a real lock, a second lock of a path
  still locked, a lock commit dropped from history or outside the base range, a `--require`d test
  that isn't locked, any later commit to a locked test (even if restored) or bytes that differ from
  the lock (index flags included), a test that doesn't pass under its recorded command, and any
  unlock not allowed per unlock commit (`--allow-unlocked <sha>:<path>`). Its header states the
  threat model: it catches shortcuts and mistakes, not a hostile agent with a shell; enforce in CI.
  `lock --manifest` commits the locked paths to `docs/flow/<task-slug>/attack-tests.txt`, which
  `check --require-file` reads (`flow` commits it, one comment line, when a task starts; a failed
  manifest commit exits 3, since the tests are already locked); `check --clean` runs the tests in a fresh checkout of HEAD, so a fix
  that lives only in a gitignored file fails; each test run stops after `CKLPH_ATTACK_TIMEOUT`
  seconds (default 600), children included; NOTE lines cover the test's directory, any test location
  and test-runner config; `prune` clears lock refs after a merge.
- **`skills/review/cross-model.md`**: run the reviewer on a different model from the builder when
  one is available; same prompt, same markers, fresh context, read-only. Includes the Codex CLI
  invocation and a consent check before code goes to a second vendor.
- Tests: `test/marker.bats` (20), `test/attack-tests.bats` (55), `test/attack-tests-forgery.bats` (the
  round 4 red-team's own attack test, locked with the script before the fix and passing after it),
  and a hooks.bats case that fails when a skill, reference file or agent emits a marker (backticked
  or bare) with no row. `test/mutate-scripts.py` reinjects 83 bug shapes into throwaway copies of the two
  scripts (4 at a time; `MUTATE_JOBS`), after checking the suites are green unmutated in parallel; each turns a test red. Trigger tests for `challenge` and `refine`
  (refine had none). Proof: `docs/proof/challenge/2026-11-04.md`.

### Changed
- **`flow`**: order is now `challenge` → `refine` → … → `ship`; `challenge` runs on every task unless
  the user says it was already challenged, and its committed record (`docs/flow/<task-slug>/challenge.md`)
  stops a resumed flow from re-running it. `## TASK QUESTIONS` is a hard gate in every mode,
  full-agentic included; `## TASK REJECTED` stops the flow. Hand-offs: commit artifacts before
  emitting the marker, so the next step reads only git; phase outputs live in `docs/flow/<task-slug>/`.
- **Review rounds run on progress, not a fixed count** (`two-reviewer-gate.md`, Rounds): keep fixing
  and re-reviewing with fresh reviewers while each round finds real new issues; stop and escalate on
  churn (a fixed finding returns, or a fix redoes an earlier fix) or after 5 rounds. Replaces the
  2-round cap everywhere it appeared (`review`, `ship`, `flow`, the verify gaps loop).
- **`review`**, **`build`**, **`verify`**: attack tests only for Critical/High findings, in a fixed
  format (`**Attack test:** <path>`, `Expect: <ERE>`, one fenced block), locked and checked by the script above. The
  two-reviewer gate prefers two different models.
- **`red-team`**, **`cklph-reviewer`**: runnable by any agent that can read files and run a shell;
  the plan-check pointer no longer depends on `${CLAUDE_PLUGIN_ROOT}` resolving. Both stay read-only,
  emit one verdict marker, and mention other markers only inline.
- **`start-here`** routes "a task arrives and nobody has checked it's workable" to `challenge`;
  `refine`, `survey` and `survey/brownfield.md` point to it; `ship` notes a skipped challenge in the
  PR body. STANDARD.md §5 gains "Phase hand-offs". `docs/using-with-other-tools.md` no longer says
  the review agents can't run outside Claude Code.

### How this change was reviewed
Two-reviewer gate, Claude `red-team` + Codex, per `cross-model.md`. Round 1 found that the first
draft's reviewer-commits-its-own-tests design had guards that checked nothing (`git diff --stat`
after a commit is empty) and a last-line marker rule that contradicted four existing "marker + the
list" instructions. Round 2 found the round 1 fix still locked tests nobody had run, and that
"last marker wins" failed open. Both became the two scripts above, with tests, instead of more prose.
Round 3 broke the first version of those scripts (a bad base, a self-written unlock, a rebase or an
edit-then-restore all passed `check`; `lock` accepted a CI workflow file) and the hardening above
followed. Round 4 found a forged lock trailer and a base of `HEAD` passing `check`, among others; its
red-team proposed an attack test for both, which went through the new lock process (failed on the
code, was locked, passes after the fix). Round 4 also re-raised round 3's "only a human may unlock"
in a new form (any caller can pass the flag). That is the churn signal for that class, so instead of
a fifth patch the script's header now states the threat model. Each round otherwise found new
defects, so the gate kept going under the new Rounds rule.

Round 5, the cap, still failed both reviewers. The certain bugs it found were fixed afterwards, each
with a test and a mutation: a round 4 regression that let a
payload line (`### Critical`) become the verdict, `--emitter` matching substrings, a multi-line
`--run` running only its first line at check time, `check` passing an uncommitted fix, side-branch
edit-then-restore, a failed lock commit leaving the test staged, and `--no-verify` (removed: the
repo's hooks now run, and a hook that rewrites the test undoes the lock). Peter asked for one more
round on just that commit. Round 6: Codex was clear; the red-team found that the round 5
`--full-history` fix blamed every merge of main into the branch as an edit of the locked test (fixed:
merges are judged by the bytes they record), that running hooks let a hook add files, leave the
tree dirty or strip the trailers while `lock` still reported success (now each undoes the lock), that
a test-running pre-commit hook makes `lock` impossible (opt-in `--no-verify`, human-approved), and that
`check` passed a fix left as an untracked file (now any uncommitted change fails). Round 7, on just
those fixes: Codex's one finding didn't reproduce (`check` already fails that case); the red-team
found that git's default message cleanup made `lock` refuse a `--run`/`--expect` ending in a space
(now committed verbatim), that `status.showUntrackedFiles=no` hid untracked files from `check` (now
explicit), and that `review` still said lock commits skip hooks. All fixed (the script changes with
tests). Round 8, on those fixes: Codex was clear; the red-team's one Medium was `verify` wording
that could lead an agent to delete a user's untracked file (now: undo only what the checks created,
stash the rest).

The seven gaps the gate left open were then closed at Peter's request, each with a test and a
mutation: a committed manifest for `--require` (`--manifest` / `--require-file`), `prune` for lock
refs, a time limit on every test run, wider NOTE lines, `--run` trimmed and an `--expect` with an
edge space refused up front (a trailer-rewriting hook such as Gerrit's Change-Id would trim it), the
trailers required to be the message's last lines, and `check --clean` for fixes hidden in ignored
files. Round 9 reviewed just those: Codex was clear; the red-team found that `verify` pointed `check` at
a manifest that only existed once a test was locked, so a task with no attack tests failed verify;
that a human-approved unlock still failed through the manifest, and that Ctrl-C left the
test and its watchdog running (now trapped). Its Lows and Nits were fixed too: a manifest without a
final newline, exit 3 for a failed manifest commit, `--clean` worktree hooks and cleanup, honest
`prune --branch` wording, other locked tests and paths with spaces in NOTE lines, more runner config,
and the time-limit setting checked only where it is used. Round 10, on those fixes: the red-team
showed that round 9's answer (a missing manifest passes while nothing looks locked) passed on the
wrong checkout or a rebuilt branch, so `flow` now creates the manifest when a task starts and a
missing one fails again; both reviewers found that a signal arriving just before the trap was set,
or a test that ignores TERM, could outlive `check` (now trapped first, with a KILL follow-up and the
usual 130/143/129 exit codes); the exit 3 message now says the manifest is already staged; NOTE
lines read NUL-separated names. Round 11: Codex was clear; the red-team found that reading the
manifest before the repo-root check blamed a wrong slug when the real problem was the folder, and
that `verify` still offered a way to drop `--require-file`; both are fixed, `flow` creates the
manifest even when challenge is skipped, and its path no longer follows an `AGENTS.md` override.

## [0.14.0] — 2026-11-02

### Changed
Text and contracts that read two ways. Two misses prompted this, both caught by an outside reviewer and not by us: a checklist told the
reviewer to emit severity `info` into a field whose schema allows only critical/high/medium/low, so
those findings were silently dropped; and a SECURITY.md scope clause ("findings that need access an
admin already has") that a reporter could read as excluding admin-only findings or as excluding
findings that grant admin access.
- **`cklph-reviewer`**: the Spec axis names both readings when the spec or an AC reads two ways,
  and says which one it reviewed against. The Omissions axis gains an Ambiguity sub-bullet: cite
  both readings and who acts on the text, drop it if no one would act differently, a lone "should"
  is not a finding, and a prescribed value the receiving schema rejects is a blocking High contract
  violation. Still three axes.
- **`review`**: omissions covers text and contracts that read two ways; a whole-repo sweep is
  `/cklph-audit:run ambiguity`. The two-reviewer gate rubric extends Consistent (no prescribed value
  its own schema/type rejects) and adds an Unambiguous row.
- **`spec`**: new rule "One reading per normative sentence" (units, one sense per term, scope
  clauses name their subject) and four quality-gate items.
- **`plan`**: plan-check confirms every quantity has a unit and every value the brief prescribes is
  accepted by the schema, enum or type that receives it.

Ships in the same PR as cklph-audit 1.3.0, which adds the `ambiguity` lens the review pointer names.

## [0.13.0] — 2026-10-29

### Added — GateGuard, an opt-in fact-forcing gate
- **`hooks/gateguard.sh`** (PreToolUse on `Write|Edit|MultiEdit|NotebookEdit`). Denies the first
  write to each file in a session with a list of facts to gather first, chosen by the file's class
  (code, test, instruction, prose, config) and always ending in "quote the user's instruction
  verbatim". The retry goes through. **Off by default**: `CKLPH_GATEGUARD=sensitive` gates money,
  auth, migration, secret and CI paths only; `all` gates every file in the project. Files outside
  the project, exempt globs (`CKLPH_GATEGUARD_EXEMPT`) and subagent calls on ordinary files pass.
  Claude's settings files are never gated. Paths are compared by real location (`pwd -P` on the
  root and the target's nearest existing directory), so `/tmp` vs `/private/tmp`, symlinked dirs and
  `..` don't hide a file. Fails open with no JSON parser, no session id or unwritable state; the
  prune touches only its own top-level state files. ~9 ms off, ~50 ms for an allowed call, ~85 ms for a denial.
- Denials log to `~/.claude/cklph-usage/gateguard.jsonl` (no paths); `stocktake` reads it, so the
  weekly review can judge whether the gate earns its friction.
- 55-case suite (`hooks/tests/gateguard.test.sh`, wired into `test/hooks.bats`); sixteen injected
  bug shapes each fail it. Two-reviewer gate: see the proof. Proof: `docs/proof/gateguard/2026-10-29.md`.
- `harness-limits` Layer C says how to answer a denial; `start-here` routes to it; both READMEs
  show how to turn it on.

### Changed
- **`review`**: when this session wrote the change, run the tests and the build before dispatching
  the reviewer and hand it the output, and give each bug found a regression test. Points to
  `cklph-nextjs:testing` (`ai-regression.md`) for the Next.js + Supabase patterns.

Adapted from: ECC `skills/gateguard` + `scripts/hooks/gateguard-fact-force.js` (MIT), commit 25278e7 → `hooks/gateguard.sh` (core only; see `hooks/NOTICE-gateguard.md` for what was left out).

## [0.12.3] — 2026-10-27

Fixes from a quality survey of the plugin.

### Fixed — hooks
- `nextjs-quality-check` never ran in a real session: it waited for `tool_response.success == true`,
  and Write/Edit results have no `success` field. The gate is gone (PostToolUse only fires after a
  successful call). The App Router rules now need an `app/` path segment, so `webapp/src/x.ts` no
  longer gets them, and the external-link check no longer prints matched lines.
- `security-check` warnings went to stderr with exit 0, which Claude never sees on PostToolUse. They
  now come back as `hookSpecificOutput.additionalContext` (exit 0, nothing blocked). Without jq the
  payload's `file_path` is read with python3 (as `destructive-command-gate` does) and the report
  goes to stderr with exit 2, which PostToolUse also shows to Claude.
- `pre-commit-gate`: a quoted `description:` containing `: ` (valid YAML) no longer blocks the
  commit; the quote must close on that line, so an unterminated one is still checked. Reports go
  to a per-run temp file, not fixed `/tmp/*-gate.txt` names shared across sessions.
- Tests: the bats payloads are real Write/Edit shapes (no fake `"success":true`); new cases for each
  fix fail on the 0.12.2 hooks. The warning-count assertion keeps optional scanners off PATH, and the
  command/skill sync test fails on a command with no same-named skill instead of skipping it.

### Changed — commands and skills
- The eight commands share names with the phase skills, which hides each skill's description. Each
  command now carries its skill's description verbatim and loads the skill's `SKILL.md`; a test
  keeps them in sync. Names are unchanged.
- `start-here` no longer lists `survey` as a `flow` phase; it is run by hand between `refine` and `spec`.
- `plan/plan-check.md` is the one plan-check checklist; `cklph-reviewer` Mode B reads it instead of
  carrying a copy that had dropped the explicit-decision-logic item, and `plan` points at it for the
  loop limit.
- `weekly-review` defers to `learn` (memory prune) and `stocktake` / STANDARD §10 (prune rules)
  instead of restating them; stocktake's report is reviewed with Peter, who decides what to act on.
- Call sites for skills only `start-here` routed to: `debugging` and `browser-debug` from `verify`,
  `simplify` from `review`, `frontend-ui` and `performance` from `build`, `writing` from `ship`,
  `harness-limits` from `flow`.

## [0.12.2] — 2026-10-27

Review follow-ups to 0.12.1 (PR #33's open review threads).

### Fixed — destructive-command gate
- `xargs GIT commit --no-verify` (any capitalisation of the git word) was allowed by 0.12.1 and
  blocked by 0.12.0. Blocked again.
- Shell options before `-c` inside `docker`/`podman`/`kubectl exec` (`bash -x -c "…"`,
  `sh -euxo pipefail -c "…"`, `bash -xO extglob -c`, `bash --rcfile f -c`) now get the nested check.
  Each word is scanned once: a draft that rescanned from every shell-named option value took 47 s
  on `docker exec db bash -o bash -o …`; that shape is now a timing case (0.5 s).
- docker's own `-c <number>` (CPU shares) no longer ends the scan before the real shell's `-c`
  (`docker run --name bash -c 256 img bash -c "…"`, `docker run -c 256 --entrypoint sh img -c "…"`).
  Still one tokenizer run per segment: checking every `-c` instead took 76 s on a 2000-repeat call.
- `script_after` reads the word array in place instead of copying it per call (a copy per `-c`
  was quadratic).
- New cases for a SQL client alone inside a nested string (`echo 'DROP TABLE t' | bash -c 'psql db'`),
  which a draft of this release let through.
- `--entrypoint sh img -c -c … -c 1` re-read the run of options once per `-c` (82 s for 2000);
  the scan now resumes where the last one stopped (0.3 s).
- Each new block case and timing shape failed on the 0.12.1 gate or on a draft first; the new allow
  cases guard against false positives. Suite: 384 → 413 cases.
- The suite's timing limits scale with `GATE_TIME_SCALE` (whole number, default 1) for slower runners.

### Changed — written rules and skills
- `security-hardening` and the `AGENTS.md` template list `rm -r` as well as `rm -rf`, plus the
  `$HOME`, `..` and `/*` targets the gate already blocked; the mirror test checks for them. The
  template names each `… publish` command in full.
- `survey` (brownfield): installs and repo scripts run only in a disposable sandbox with a sanitized copy (no `.env*` or credential files, no host mounts), otherwise those checks
  are recorded as not run; adds `composer install --no-plugins --no-scripts`; the completion
  marker needs only the go-aheads the register actually requires.
- `review` two-reviewer gate: input validation and authorization are separate checks, each with an
  objective surface test and its own N/A; the reviewer prompt allows N/A.
- `verify`: observed behavior is required for any criterion no executable check exercises.
- `spec`: the example verify step uses the repo's own test script, not `npx vitest`.
- `click-path-audit`: separates overlapping mutations from read-after-write lag, with a fix for each.

## [0.12.1] — 2026-10-26

### Fixed — destructive-command gate (follow-up to the PR #24 review)
On the 0.12.0 gate, 134 of the 384 cases in the new suite fail: 115 destructive commands let
through, 18 ordinary commands blocked, and one timing case over its limit. Each fix below was a failing test first. Suite: 124 → 384 cases, passing on
bash 3.2.57 and 5.2.26; `test/hooks.bats` passes except its pre-existing NUL-byte case on Alpine/BusyBox.
- **Hidden behind shell syntax:** commands inside `for`/`while`/`until` … `do`, `if` … `then`/`else`,
  `{ …; }` and after `!`; behind leading or glued redirections (`>/dev/null git …`, `2>&1 git …`,
  `<<< x git …`, `git reset --hard>/dev/null`); split by line continuations; uppercase (`GIT`,
  macOS file systems are case-insensitive); and after `$((1<<2))`, `$[1<<2]` or `${x:-<<EOF}`, which
  are not heredocs. A heredoc inside `$( )` (the `git commit -m "$(cat <<'EOF' …)"` idiom) is still
  tracked, also when closed by `EOF)`, and a quoted `}` in `${BODY:-'{}'}` no longer ends the expansion.
- **Wrappers and command strings:** `env -iS`/`-vS`/`-P`, options between `-c` and the script
  (`bash -c -- '…'`, `-co pipefail`, `-Ec`), `eval --`, `su -c`/`-lc`, `watch`, `bun exec`, `npm exec`,
  `stdbuf`, `ionice`, `chrt`, `setsid`, `caffeinate`, `builtin`, GNU long-option prefixes
  (`sudo --us`), `x+=1` assignments, shells inside `docker`/`podman`/`kubectl exec` and behind
  `docker run --entrypoint sh`.
- **git:** the shortest prefixes git accepts (`reset --h`, `clean --f`, `push --m`, `restore --w`,
  `am --no-v`), short clusters (`commit -nm`, `clean -fdx -e.env`), `push --prune`, `+ref` after `--`,
  `checkout -p .` (piping `yes` defeats the prompt), `--config-env`/`--attr-source` before the
  subcommand, and `--no-verify` on git run through `xargs` or `find -exec`.
- **rm, chmod, SQL:** `~/.*`, `/.*`, `.?*`, `{.,}*`, `*/`, `**`, `--recur`; any world-writable chmod
  (`666`, `1777`, `2`, `o+w`, `o-x+w`; net effect, so `a+rwx,o-w` passes); quote-split SQL piped
  into a client, `DROP/**/TABLE`, clients run by path inside `docker exec|run`;
  `supabase db reset --linked=true`.
- **No longer blocked:** `rg -- "--no-verify"` and `git grep`/`git log` searching for it (checked on
  git options only), `git commit -m "- fix"` / `-uno` / `-S<key>` (option values are skipped),
  `npm run publish` / `npm run -w pkg publish`, `chmod 644 2`, `docker run -d mysql` and
  `docker logs mysql` (an image or container name is not a SQL client), MySQL `TRUNCATE(` .
- **Speed:** a 58 KB command checks in ~0.4 s and 2000 chained commands in ~3-5 s; timing tests cover
  a long command, many SQL clients and many capitalised words. The header gives the shapes that are
  still slow, and the remaining known gaps are listed under DOES NOT CATCH.

### Changed
- The `security-hardening` table and the `AGENTS.md` template mirror the gate's full list, and the
  suite fails if either drops a listed rule (STANDARD.md names this as the one-owner exception).
- `verify`, `ship` and `spec` point to one evidence rule (`verify/rationalization-patterns.md`);
  `ship` re-runs `verify` after a two-reviewer fix round; brownfield `survey` covers pnpm/Yarn 2+
  install flags and `pre`/`post` scripts, and ends with the SURVEY markers.

## [0.12.0] — 2026-10-26

### Added
- **`reply-shape` skill**: a reply contract. Answer or next action first, state restated each turn,
  numbered steps, real-unit time estimates, visible wins, side issues once at the end, a pre-send
  first/last-line check. Scoped to replies *to the user*; never reshapes emails or docs written for
  others. Adapted from `ayghri/i-have-adhd` (MIT, `NOTICE.md`) rather than installing it, so no
  third-party hooks run.
- **`hooks/reply-shape-context.sh`**: SessionStart hook (`startup|resume|clear|compact|fork`) that prints
  the skill body into context, so the contract is always on in the CLI and survives `/compact`.
  Read-only, no network, fails open. **Opt out with `CKLPH_REPLY_SHAPE=off`**, since this plugin is
  public and the hook shapes every installer's sessions.

### Changed
- `start-here` gains a routing row and a "Reply shape" section, including the Desktop/Cowork fallback.

## [0.11.1] — 2026-10-26

### Fixed
- **`pre-commit-gate.sh` was skipped for `cd repo && git commit` and `git -C repo commit`.** The
  matcher now finds `git commit` after any separator, behind `VAR=value` prefixes, an absolute git
  path and git's global options, quoted values included (`-C "dir with spaces"`, `-c k="a b"`,
  `--git-dir /p`). The checks run inside the repo being committed: the payload's `cwd`, then each
  `cd <dir>` before the commit, then `-C` (so `cd a && git -C b commit` checks `a/b`); `~`, `$HOME`
  and `${HOME}` are expanded. When the dir can't be worked out (`$VAR`, `$(…)`, `--git-dir`, a cd
  next to a subshell, a missing dir) the gate blocks and asks for a plain `cd <repo> && git commit`
  instead of checking the session's repo.
- **`security-check.sh` missed single-quoted secrets.** `["\x27]` is not a quote class to BSD or
  GNU grep; patterns now use a real `'` via `$'…'` and `[[:space:]]`. Warnings report line numbers
  instead of echoing the secret, bandit reports line and test id only, and gitleaks runs with
  `--redact`. `grep -a` keeps line numbers for files with a NUL byte; only the API key, password and
  secret/token checks are case-insensitive, so "a private key" in prose is no longer a hit.
- **`test/hooks.bats` assertions were toothless on macOS.** Under bash 3.2 a false `[[ … ]]` doesn't
  trip `set -e`, so output checks always passed locally. All output assertions now go through
  `has`/`hasnt` helpers that `return 1`. New tests cover both bugs above; they fail on 0.11.0.
- **`run-trigger-tests.sh` counted a crashed session as a miss**, so every near-miss case passed on
  a broken run. A missing result line, `"is_error":true` or a non-`success` subtype now reports
  `got=error` and fails. A tests file with no cases, or any `- ` line that isn't `- fire: ` /
  `- miss: `, exits 2 before running anything.
- **`stocktake`**: skills installed or updated less than 60 days ago are reported as "not judged
  yet" instead of joining the prune list; a failing `claude plugin list` puts an "Inventory
  incomplete" note with the reason in the report itself.
- **`skill-usage-log.sh`**: a `\"` in a payload value cut the field short and wrote an invalid line.
  Fields are now read as whole JSON strings and written back still escaped. It no longer logs a
  phantom skill when a prompt starts with a file path.
- **`browser-debug`** recommended `@anthropic/chrome-devtools-mcp@latest`, which doesn't exist on
  npm. It now pins the real package, `chrome-devtools-mcp@1.12.0`.
- **`destructive-command-gate.sh`** (reviews of #24 and #31): blocks `rm -rf .*` and other
  dot-globs (they delete `.git`); parses wrapper option values so `sudo -u root rm -rf /`,
  `env -u HOME …` and `nice -n 10 git reset --hard` reach the real command; checks `npx -c` /
  `env -S` command strings, attached forms too (`env -S'…'`, `--split-string=…`, `npx --call=…`);
  `chmod 00777`; SQL checked on de-quoted words too (`psql -c 'DR'"OP TABLE x"`); nesting deeper
  than 3 levels now blocks instead of allowing; skips WP-CLI global flags and `@alias` targets, so
  `wp --allow-root db reset` and `wp @prod db drop` are blocked; treats `timeout` as a wrapper (its
  duration is not the command). 124/124 cases pass.
- Skill docs (cubic review of #24): two-reviewer gate ends with the agents' real markers and an
  objective "fits the audience" check; `ship` accepts observed browser behavior as evidence and links
  `../review/two-reviewer-gate.md`; "pre-existing failure" is proven at the base revision in a clean
  worktree, not via `git stash`; brownfield runs an inherited repo's scripts only after inspection,
  with approval, isolated; `click-path-audit` no longer presents eager updaters as reliable and uses
  the v5 `invalidateQueries({ queryKey })` form; `spec` Must-not gate aligned with its rule.
- `security-hardening` states the gate needs `jq` or `python3` and fails open without both.
- `click-path-audit` also triggers on a `useEffect` that copies fetched data into local state.
- Docs: the two-strike prune rule applies only to a 60-day log and recommends, never deletes;
  `start-here` gains rows for `spec`, `plan`, `build`, `review` and `ship`; STANDARD §10 states the
  slash-command log records built-ins too.

## [0.11.0] — 2026-10-26

### Added — ECC ports, phase 1
- **`destructive-command-gate.sh` hook** (PreToolUse on `Bash`). Blocks, with a safer alternative in
  the message: recursive `rm` of `/`, `~`, `.`, `*` or the repo root; `git push --force`/`-f`/`+ref`
  (`--force-with-lease` passes); `git reset --hard`; `git checkout .` / `git restore .`; forced
  `git clean` without `-n`; `--no-verify` and `git commit -n`; `DROP TABLE`/`DATABASE`/`SCHEMA` and
  `TRUNCATE` through a SQL client; `wp db drop|reset`; `docker system|volume prune`; `chmod 777`;
  `npm|pnpm|yarn|bun publish` without `--dry-run`; `supabase db reset` with `--linked`, `--db-url` or
  `--project-ref`. Quote-aware tokenizer, so text in `echo`, `grep` or a commit message passes. JSON via
  jq, else python3, else fail open with a warning. ~26 ms per call, bash 3.2 compatible. Escape hatch:
  the literal prefix `CKLPH_ALLOW_DESTRUCTIVE=1 ` on that one command; an exported variable does
  nothing. 90-case test suite (`hooks/tests/`), wired into `test/hooks.bats`.
- **`click-path-audit` skill.** Map every store action's sets and out-of-scope resets, then trace each
  touchpoint's writes in order: does a later call undo an earlier one? Six patterns written for
  Zustand, TanStack Query (optimistic updates, `cancelQueries`, rollback, key mismatch) and React state.
- **`decide` → Council** (`decide/council.md`). Architect, Skeptic, Pragmatist, Critic, for one-way
  doors with real stakes only. The three outside voices are fresh subagents that see the extracted
  question and minimum context, never the conversation.
- **`review` → two-reviewer gate** (`review/two-reviewer-gate.md`). Two fresh reviewers, one written
  rubric, both must pass, at most 2 fix rounds, then escalate to Peter. Only for client-facing
  deliverables, security-sensitive diffs and anything published publicly.
- **`verify` → evidence check** (`verify/rationalization-patterns.md`). "Should work now", "I believe
  this fixes", "likely resolved" with no output from this session fail verify.
- **`survey` → brownfield mode** (`survey/brownfield.md`). For an inherited client site or repo: slice,
  audit with evidence, work backward through git, four-axis gap register (thinking, coding practice,
  missing features, technology).

### Changed
- `debugging` names `click-path-audit` as the move when the UI is wrong but every function works.
- `review` runs `click-path-audit` on diffs that touch shared client state, and gains the gate mode.
- `ship` blocks on `## GAPS FOUND` or an unevidenced "done", and runs the two-reviewer gate for the
  three categories above.
- `security-hardening` and `templates/AGENTS.md` carry the destructive-command rule as prose (hooks
  are CLI-only).
- `spec-authoring-rules.md`: numbered acceptance criteria with a **Must not** clause; business rules
  are confirmed or listed as assumptions, never inferred from code; unmet criteria are marked
  `[revised]`, not dropped.
- `templates/STATE.md` gains a "Removed on purpose" list; STANDARD.md §5 states one owner per fact.
- `survey` description now also triggers on an inherited client site or codebase.
- `start-here` routing table: rows for `click-path-audit`, brownfield `survey`, the council, the
  two-reviewer gate, the verify evidence check and destructive commands.

### Deferred
- delivery-gate's optional **Stop hook** was not built. The rationalization check lives in `verify`
  as prose; revisit a Stop hook (disabled by default) only if unevidenced "done" claims keep slipping
  through.

Adapted from: ECC `skills/council` (MIT), commit 25278e7 → `decide/council.md`.
Adapted from: ECC `skills/click-path-audit` (MIT), commit 25278e7 → `click-path-audit`.
Adapted from: ECC `skills/safety-guard` (MIT), commit 25278e7 → `hooks/destructive-command-gate.sh` + `security-hardening`.
Adapted from: ECC `skills/delivery-gate` (MIT), commit 25278e7 → `verify/rationalization-patterns.md`.
Adapted from: ECC `skills/santa-method` (MIT), commit 25278e7 → `review/two-reviewer-gate.md`.
Adapted from: ECC `skills/brownfield-retrospective` (MIT), commit 25278e7 → `survey/brownfield.md`.
Adapted from: ECC `skills/intent-driven-development` (MIT), commit 25278e7 → `spec/spec-authoring-rules.md` (three techniques only).
Adapted from: ECC `skills/living-docs-governance` (MIT), commit 25278e7 → `templates/STATE.md` "Removed on purpose" only.

## [0.10.0] — 2026-10-26

### Added — skill lifecycle and adoption loop
- **STANDARD.md §10 "Skill lifecycle"**: Intake → Port/Write → Wire → Prove → Measure → Prune, with a
  gate per stage and a definition of a useful skill. Applies to every skill, written or ported.
- **`skill-usage-log.sh` hook** (PostToolUse on `Skill`, plus UserPromptSubmit for typed
  `/plugin:skill` commands, which bypass the Skill tool). Appends one line per invocation to
  `~/.claude/cklph-usage/skills.jsonl`: timestamp, skill, via, repo directory name, session id. No
  paths or prompt text; never blocks; pure bash, ~15 ms.
- **`stocktake` skill** + stdlib `stocktake.py`: usage per skill over 7/30/60 days, a per-plugin prune
  list (provisional until the log covers 60 days), and trigger collisions (seeded known duplicates,
  same-named skills across plugins, description overlap). At most 3 recommendations.
- **`authoring/trigger-tests.md` + `run-trigger-tests.sh`**: the Stage 4 trigger test. Each prompt
  runs in a fresh `claude -p` session with only the plugin under test loaded.
- **`start-here` routing table**: one row per cklph-os skill, the Wire stage's first requirement.

### Changed
- `weekly-review` gains a fixed "Skill hygiene (5 min)" step that runs `stocktake`.
- `authoring` links the lifecycle and the trigger-test method, and adds both to its final checklist.
- `templates/AGENTS.md` states that skill usage is logged locally.

Adapted from: ECC `skills/skill-stocktake` + `skills/skill-comply` (MIT), commit 25278e7 → `stocktake`.

## [0.9.0] — 2026-06-01

### Changed (breaking)
- **`using-cklph` skill renamed to `start-here`** — old name was opaque to a fresh user scanning
  their skill list ("how do I use cklph?"). New name is unambiguous — "this is where you start
  every task." Behavior unchanged; only the trigger name, frontmatter `name:`, and body header
  changed. Cross-references in `learn`, `handoff`, `survey`, and `STANDARD.md` updated.

## [0.8.6] — 2026-05-31

### Added
- **`pre-commit-gate.sh` now lints `SKILL.md` descriptions for colon-space.** A `word: word` inside a
  frontmatter description value re-parses as a nested YAML key, breaking plugin loading. Real
  previously-hit bug; the gate now catches any regression at commit time.

### Fixed
- **`harness-limits` rewritten to distinguish hard classifier blocks from soft care rules.** Previous
  version conflated the two and would have caused Claude to wait for explicit user authorization on
  locally-reversible actions because the skill lumped "irreversible ops" with "classifier denies":
  - **Layer A — hard blocks** (push outside trusted org, disable safety gate, route around denied
    action). Route: hand back to user with exact terminal commands. Alternative tools also denied.
  - **Layer B — care rules** (force-push, hard reset, `rm -rf`, delete prod data, mass external
    messages). Route: ASK the user with specific action + blast radius; do not pre-emptively hand to
    terminal.
- **`using-cklph` now directs Claude to `harness-limits` on tool denial.** New "When a tool call is
  denied" section closes the "Claude reflects, doesn't immediately route" gap that meant
  `harness-limits` only fired by luck.
- **`learn` documents how to FETCH PR review comments.** Trigger said "PR comments are pre-distilled
  lessons" — useful framing, useless instruction. Now includes the `gh pr view <PR#> --comments` (and
  `gh api .../comments` for inline) commands so the trigger is actionable.
- **Memory pruning is now part of the loop.** `learn` gains a "Prune stale memory" section
  (update / delete / promote). `weekly-review` gains a "Prune stale memory (60 seconds)" step.
  Active pruning beats `MEMORY.md` silently truncating at line 200.
- **`nextjs-quality-check.sh` word-boundary bugs.** Old regexes flagged `useStateOf` /
  `useEffect comment` / `"onClick handler"` as interactive features (substring match). Now uses
  `\b...\b`. Page default-export check also now handles arrow functions (`export default async () => …`)
  which the old check missed.

### Token cost note
- Always-on description load ~2,000 tokens (across ~28 cklph-os skills + 3 agents). Up from ~1,445 at
  v0.5; reflects the ~12 new skills added since. Per-skill descriptions land in the 70-120 token band.
  Not at concern threshold — flagging for future reference.

## [0.8.5] — 2026-05-31

### Added
- **`harness-limits` skill** — catalogs what the Claude Code auto-mode safety classifier blocks
  (push outside trusted source-control orgs, disabling safety gates, routing around denied actions,
  wide-blast / irreversible ops) and the right route in each case — hand back to the user with exact
  terminal commands rather than burning turns on alternative tools that will also be blocked. Closes
  the "rediscover the ceiling every session" gap surfaced by a parallel session's debugging note.

### Fixed
- **`learn` skill now explicitly persists.** Previous version said "writes to the auto-memory
  feedback type" but never told the model **how** — relied on the harness's memory instructions being
  loaded and parsed. Added an explicit "Persist the lesson" section with slug-naming, file path,
  frontmatter format, body fields, and `MEMORY.md` indexing step. Lessons now actually reach the
  next session.
- **`pre-commit-gate.sh --max-warnings` is now configurable.** Was hardcoded to `28` (a
  repo-specific budget that other repos shouldn't inherit). Now defaults to `0`; per-repo
  override via the `CKLPH_ESLINT_MAX_WARNINGS` env var.
- **`handoff` filename collision** — `handoff-<repo>-<date>.md` overwrote silently when two sessions
  ran on the same repo on the same day. Now `handoff-<repo>-<date>T<HHMMSS>.md` so concurrent or
  same-day sessions don't clobber each other.
- **Marker hygiene note** added to `flow`, `cklph-implementer`, `cklph-reviewer`, and `red-team` —
  markers (`## TASK COMPLETE`, `## REVIEW CLEAN`, `## RED-TEAM CLEAR`, etc.) must emit only at the
  very end of an agent's output, never inside quoted code blocks (prevents false routing on examples
  that echo the marker text).

## [0.8.4] — 2026-05-31

### Fixed
- **`pre-commit-gate.sh` no longer chokes on release merges or bulk reformats.** Real-world bug
  surfaced when a `dev → staging` release merge with **~2,400 staged files** (a tree-wide Prettier
  reformat) was blocked in-session — `git commit --no-verify` doesn't bypass Claude harness hooks,
  and the auto-mode safety classifier prevented routing around the gate. The fix scopes the gate
  to its intended use (incremental dev commits) and lets release merges flow:
  - **Merge commits skipped automatically** — `git rev-parse --verify MERGE_HEAD` detects an
    in-progress merge; CI is the right enforcement layer for release merges, not this hook.
  - **Stages over 500 files skipped** with an explanatory message — bulk reformats and mass
    refactors aren't what this gate is for, and **passing thousands of files explicitly to eslint
    bypasses `.eslintignore`** (eslint's ignore rules only apply when eslint discovers files
    itself, not when we hand it a file list). Trust CI for bulk changes.

## [0.8.3] — 2026-05-30

### Added
- **`survey` skill** — gap-filling design partner sitting between `refine` and `spec`. Wears the
  BA / CTO / engineer / PM hats together and drills the "but what about…" questions across users /
  contexts, states, devices (including **in-between sizes** and dark mode), cross-cutting SaaS
  defaults (auth, billing-tier, observability, a11y/WCAG, performance, compliance), edge cases,
  alternatives with tradeoffs, cascading impacts, and failure modes. Conversational by design —
  3–5 dimensions at a time, not a 30-question dump. End markers `## SURVEY COMPLETE` or
  `## SURVEY OPEN`. Pairs with `decide` for the chosen-alternative's reversal signal, and
  complements `cklph-reviewer`'s Omissions axis (which catches gaps *after* the fact in code review).
- **`learn` skill** — the self-improvement loop. Captures lessons into the auto-memory `feedback`
  type on **five triggers**: user corrections, self-detected fixes mid-task, console / build / test
  signals that reveal wrong mental models, **code-review feedback** (human or AI — CodeRabbit /
  `cklph-reviewer` / `red-team`), and end-of-task retrospectives. Captures rule + why + how-to-apply +
  scope (project-local vs cross-project). Skips one-off typos and anything already authoritative in
  `AGENTS.md` / `CLAUDE.md`. `using-cklph` updated to scan recent `feedback` entries at task start.

## [0.8.2] — 2026-05-30

### Added
- **`design` skill** — cross-cutting design principles for any code, framework-agnostic: SOLID (the
  five), DRY (extract at the *third* repetition, not the second), YAGNI, composition-over-inheritance,
  and a closing "principles are filters, not laws" judgment note. Referenced from
  `cklph-nextjs:architecture` (per the split decision — principles live here, wiring lives there).

## [0.8.1] — 2026-05-30

### Added
- **Principles surface** — `using-cklph` now opens with a tight 5-principle block (Lean / Boring-wins /
  DRY / Spine-not-walled-garden / Evidence-over-vibes) so values are unmissable before any
  skill-routing decision. Surfaced from `STANDARD.md`, inspired by next-forge's principles-front-and-center pattern.

## [0.8.0] — 2026-05-30

### Added — daily-rhythm primitives
- **`triage`** — value × urgency × energy filter for "what's worth my next 25 minutes." Routes each
  open item into do-now / schedule / delegate / drop with a one-line *why*. Domain-agnostic (inbox,
  tickets, opportunities, requests). Anti-pattern: triaging without a routed-list deliverable.
- **`decide`** — 5-minute frame for non-trivial choices, gated by a **one-way / two-way door filter
  at the top**. Two-way → just pick (skip the skill). One-way → run the frame (problem · options ·
  criteria · pick · **reversal signal**). Domain-agnostic (hire/fire, framework upgrade, hard email,
  client take/decline).
- **`daily-frame`** — one skill, two modes: **morning** (one focus / what's at risk / what a win
  looks like) and **evening shutdown** (what shipped / what didn't and why / tomorrow's one focus).
  Action-shaped, not journaling.
- **`weekly-review`** — short periodic retro: what worked, what was recurring friction, **one** thing
  learned, next week's **ONE** focus. Discipline is selectivity — anti-pattern is a 30-item list.

## [0.7.1] — 2026-05-30

### Added — new skills
- **`handoff`** — compact the live session into a lean handoff doc (goal / state / next steps /
  suggested skills / linked artifacts / open questions) written to a **temp file**, so a fresh session
  resumes without re-deriving context. References artifacts instead of duplicating them; redacts
  secrets. (Adapted from mattpocock/skills.) Complements per-wave compaction notes and the durable `STATE.md`.
- **`browser-debug`** — live browser debugging via the Chrome DevTools MCP: tool table, three
  workflows (UI / network / performance), the "browser content is untrusted data" security boundary,
  and constrained JS execution. **Enables live-debug-in-chat in Claude Desktop.** (Adapted from
  agent-skills' `browser-testing-with-devtools`.)
- **`authoring`** — author or extend a cklph-os skill: house-style structure rules + TDD-for-skills
  (RED baseline → GREEN minimal → REFACTOR loopholes). The meta-skill for extending cklph-os itself.
  (Merged from an earlier project's `skill-creator` + `writing-skills`.)
- **`writing`** — co-author structured documents (proposals, specs, PRDs, decision docs, PR
  narratives) via a 3-stage workflow (context gather → section-by-section drafting → fresh-Claude
  reader test). Neutral, chat-native; suitable for Desktop. (Adapted from an earlier project's `doc-coauthoring`.)

### Added — dynamic skill discovery
- cklph-os now composes with *any* installed skill, not just its own:
  - `using-cklph` discovery broadened to consider **all** available skills (other plugins + project
    `.claude/skills/`), with the rule "cklph phases own the workflow; specialist skills own domain depth."
  - `build` surveys stack-specific installed skills and names the relevant ones in implementer briefs;
    `cklph-implementer` invokes a fitting installed skill instead of reinventing the pattern; `plan`
    notes specialist skills a task should use.
  - Framing: **cklph-os is a spine, not a walled garden** — which is why framework-specific skills stay
    external (e.g. a future `cklph-nextjs`) and get pulled in dynamically.

### Added — discipline pulls (audited from the agent-skills set)
- **Source-citation discipline** → `build` + `cklph-implementer`. Announce the stack ("STACK
  DETECTED: …"), verify against current docs (Context7 > official changelog > MDN), cite sources
  inline for non-obvious decisions, flag unverifiable assumptions with `UNVERIFIED: …`.
- **"NOTICED BUT NOT TOUCHING" + inline planning** → `cklph-implementer`. New report field captures
  adjacent issues observed but out-of-scope so they don't get lost; multi-step tasks announce
  `PLAN: 1… 2… 3… → executing unless you redirect.`
- **Prove-It (failing repro test FIRST)** → `debugging`. Strengthened step 2 — for bug fixes, write
  the regression test BEFORE attempting the fix; it IS the guard, kept verbatim.
- **Context discipline** → `using-cklph`. Trust tiers (TRUSTED / VERIFY / UNTRUSTED) and an
  A/B/C confusion-stop template ("pick one rather than guess").
- **Posture frame** → `red-team`. "Always do / Ask first / Never do" envelope stated before reporting.
- **Change-sizing lens** → `review`. ~100 / ~300 / ~1000+ LOC review ladder; oversize is a finding.
- **CI feedback loop + commit-message types** → `ship`. CI fails → repro locally → push, never guess;
  conventional types (`feat` / `fix` / `refactor` / `test` / `docs` / `chore`) referenced.

### Notes
- No always-on cost change — discovery uses the skill list already in context; `claude plugin list`
  enumerates plugins on demand.

## [0.6.0] — 2026-05-29

### Added
- **`performance` skill** — measure-first optimization loop (measure → identify → fix → verify → guard),
  Core Web Vitals targets, a symptom→bottleneck map, and the top anti-pattern fixes (N+1, unbounded
  fetch, image/CLS, React re-renders, bundle splitting, caching).
- **`frontend-ui` skill** — production-quality UI: composition over configuration, data/presentation
  split, a state-selection ladder, anti-"AI-aesthetic" design-system adherence, WCAG 2.1 AA
  (keyboard / ARIA / focus / contrast), dark-mode pairing, and required loading/error/empty states.
- **Red-team adversarial layer:**
  - `cklph-reviewer` gains a third review axis — **Omissions** (what wasn't asked: unstated
    requirements, uncovered edge cases / failure modes, missing acceptance criteria, unscoped
    error/security paths).
  - New **`red-team` agent** — maximum-intensity escalation for high-stakes changes (security / auth /
    money / data integrity / irreversible / pre-release): assumes the change is broken until proven,
    burden-of-proof on every reliant claim, an enumerate-then-disprove protocol, and a
    failure-injection attack checklist.
  - `review` gains a **standard | red-team** intensity; `flow` **auto-escalates** to red-team at hard
    gates. New markers `## RED-TEAM CLEAR` / `## RED-TEAM FINDINGS`.
- **Build-loop hardening (audited from the SaaS Product Architect instruction set):**
  - **Compaction notes per wave** — `build` + `cklph-implementer` emit a handoff (what shipped /
    deviations / state + files the next wave loads), so waves and resumed sessions continue without
    re-deriving context.
  - **Executable acceptance commands** — `plan` tasks carry a runnable pass/fail command (not prose);
    `verify` runs them. "If you can't write the command, the task isn't understood."
  - **Out-of-scope field** + **anti-pattern pairing** in the task brief — fights implementer scope-creep
    and teaches from negative examples (`build`, `plan`, `cklph-implementer`, `spec-authoring-rules`).
  - **Review-leverage gradient** rationale in `plan` (an error costs ~100× / 10× / 1× to fix at
    research / plan / code).
  - **Refinement impact-cascade** mode in `refine` — a mid-flight requirement change marks stale
    spec/plan/built slices and routes re-work instead of drifting silently.
  - New **`build/failure-modes.md`** lazy ref — named wave failures (off-script, invented API,
    scope-creep, same-file clobber, rubber-stamp) + fixes.

### Fixed
- **`pre-commit-gate.sh`** no longer blocks commits in repos that lack a local `tsc`/`eslint` — a
  missing tool now **skips** that check instead of being misreported as "errors found" (the false
  positive that blocked `git commit` when `npx` couldn't resolve the compiler/linter).

### Why
- The two new skills close the only real gaps left when `agent-skills` was disabled for the
  cklph-os-only cutover: `performance-optimization` (no prior equivalent) and `frontend-ui-engineering`
  (high-value for the Next.js/React stack). Security was already covered by `security-hardening`.
- The red-team layer closes the third adversarial dimension — *what was missed / never asked* — that
  standards+spec review structurally can't catch. The `npx`-tool-missing false positive fixed above was
  exactly such an unspecced failure mode, which a spec-only review sails past.

## [0.5.1] — 2026-05-29

Repo-level only (privacy scrub, `private/` overlay); see the root `CHANGELOG.md`, 2026-05-29.

## [0.5.0] — 2026-05-29

### Added — leveraged from the SaaS Product Architect instruction set
- **Spec-authoring rules** (`spec/spec-authoring-rules.md`) — write specs Claude Code executes faithfully:
  decision logic as matrices (not prose), `[EXECUTABLE]`/`[VERIFICATION]`/`[REFERENCE]` section markers,
  explicit out-of-scope, a required-context file list, verification-first, + a spec quality gate.
- **Bias hunt** in `cklph-reviewer` — planning-fallacy (1.5×/2×/3× estimate multiplier), sunk-cost,
  confirmation, and optimism counter-prompts when reviewing plans/decisions.
- `plan-check`: decision logic in task briefs must be explicit (matrices/rules), not prose.
- Fresh-context review rationale cited (Huang et al., ICLR 2024 — "LLMs can't self-correct") in `cklph-reviewer`.

## [0.4.0] — 2026-05-29

### Added — agent-skills parity pass
- **4 pull-in skills:** `debugging` (root-cause: reproduce → localize → fix → guard),
  `security-hardening` (review checklist), `simplify` (behavior-preserving cleanup),
  `api-design` (contract-first interface design).
- **Core-phase depth:** `spec` gains **Boundaries** (autonomy envelope) + full `spec-template.md`;
  `plan` gains **risk-first** ordering + checkpoints + **contract-first** (Slice 0); `refine` gains a
  convergence rubric (`criteria.md`); `cklph-implementer` gains the **Keep-It-Compilable** per-increment gate.

### Notes
- Depth lives in lazy reference files + tight-description skills — closes the agent-skills gaps while
  keeping always-on token cost low (progressive disclosure).

## [0.3.0] — 2026-05-29

### Added — self-correcting loops (from GSD + agent-skills + mattpocock/skills)
- **Plan-check loop:** `plan` runs `cklph-reviewer` (Mode B + `plan-check.md`) and re-plans until
  `## PLAN VERIFIED` — max 3 cycles, stall-detected.
- **verify → gap → re-build loop:** `verify` emits a structured gap list (`gaps-format.md`) routed back
  into `build` as a gaps-only wave, then re-verifies — instead of dead-ending.
- **Marker contracts:** phases/agents end with machine-parseable markers so `flow` auto-routes instead
  of guessing from prose.
- **Two-axis review:** `cklph-reviewer` reviews **standards** and **spec** separately, reads tests first,
  and gained a **plan-check** mode.
- **Prove-It tests:** `cklph-implementer` writes a failing/repro test before bug fixes (RED→GREEN, one behavior at a time).

### Changed (content enrichments)
- `spec`: reframe fuzzy asks into measurable targets. `refine`: assumptions stop-gate.
  `plan`: vertical slices + bottom-up ordering. `build`: structured task briefs.
  `cklph-implementer`: Context7 source-driven (don't code framework APIs from memory).
- Depth moved to lazy-loaded supporting files (`plan/plan-check.md`, `verify/gaps-format.md`) — skills
  stay thin (progressive disclosure).

## [0.2.0] — 2026-05-29

### Added
- **Full phase model** — each a standalone skill + `/cklph-os:<phase>` command:
  `refine → spec → plan → build → review → verify → ship`.
- **`/cklph-os:flow`** orchestrator — runs the whole loop with a mode prompt
  (full-agentic / partial / interactive), auto-detects the next phase, executes via sub-agent waves.

### Changed
- Refactored `agentic-build` → the `build` phase (execution only). Planning, review, verify, and ship
  are now their own phases, sequenced by `flow`. Merges GSD's loop + wave execution with
  agent-skills' composable phases.

## [0.1.1] — 2026-05-29

### Changed
- Renamed the build command `cklph-build` → `build` (invoked as `/cklph-os:build`; the plugin
  namespace already conveys "cklph" — don't repeat it).

### Fixed
- `agentic-build` now detects the stack accurately: reads `package.json` + `AGENTS.md` and recognizes
  **Next.js** (not "pure React"), and handles monorepos per-package. `cklph-implementer` follows the
  detected framework.

## [0.1.0] — 2026-05-29

### Added
- **Agentic builds (sub-agent waves):**
  - `agentic-build` skill — orchestration playbook (decompose → dispatch fresh-context implementers in
    waves → atomic commit per task → review gate → lean main context).
  - `/cklph-build` command to launch a build.
  - `cklph-reviewer` sub-agent (adversarial, read-only review) and `cklph-implementer` sub-agent
    (focused single-task executor).

## [0.0.1] — 2026-05-29

### Added
- Initial plugin: `using-cklph` bootstrap / skill-discovery spine.
- Quality-gate hooks wired via `${CLAUDE_PLUGIN_ROOT}`:
  - `nextjs-quality-check.sh` (advisory; exit 2 surfaces findings to Claude)
  - `security-check.sh` (advisory secret scan; reads file path from stdin)
  - `pre-commit-gate.sh` (blocks `git commit` on tsc/ESLint/Semgrep errors)
- `STANDARD.md` (the spec), `AGENTS.md` / `CLAUDE.md` / `STATE.md` templates, and a `bats` hook test suite.

### Notes
- Hooks run on the Claude Code **CLI only**; Desktop/Cowork load skills via the marketplace UI, not hooks.
