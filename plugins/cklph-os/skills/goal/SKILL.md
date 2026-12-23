---
name: goal
description: Use when told to keep going, or not to stop, until tests, tsc, lint or a build pass, when the user won't babysit a chore with such a check, or when a chore is called a goal. Runs it in a Ralph loop with no check-ins, until the check passes or the round cap is hit.
---

# goal — run a chore until its check passes

Wraps the official `ralph-loop` plugin with fixed defaults: the completion phrase is always `DONE`
and the cap is 20 rounds. Ralph's Stop hook feeds the same prompt back every time you try to stop,
until you print the phrase or the cap is reached, so the loop can end with the check still failing.
The only thing worth thinking about is the check.

Needs `ralph-loop@claude-plugins-official` installed and enabled. The start script says so if not.

## 1. Pin the check
A goal is a task plus a command whose exit code says "done": `npx tsc --noEmit`, `npm test`,
`npm run lint`, `npm run build`, `pytest`.
- The user named one: use it.
- They didn't: look in `package.json` scripts, a `Makefile` or `pyproject.toml`, and propose the one
  that matches the task with `AskUserQuestion`, recommended first.
- Nothing runnable fits: do not start. Without a check only the cap ends the loop. Offer `refine`
  or `spec` to turn the task into something checkable.

Run the check once before starting: it must run at all, and its failure count is the baseline.

## 2. Write the loop prompt
The same text comes back every round without this conversation, so it must stand alone:
- the task in a sentence or two, with file paths;
- "Done means `<check>` exits 0. Run it every round and fix what it reports.";
- limits the user gave: files not to touch, no new dependencies, commit style.

## 3. Start
From the session's working directory, never after a `cd` (Ralph's state file lives there). Pass
the prompt on stdin through a quoted heredoc, never inside double quotes: the shell would run a
backticked check and expand `$` before Ralph saw the text. The closing line must not appear on a
line of its own in the prompt, or the shell ends the prompt there and runs the rest as commands;
keep this delimiter, or pick another if the prompt contains it.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/goal-start.sh" [--max-iterations N] <<'CKLPH_GOAL_PROMPT_END'
<loop prompt>
CKLPH_GOAL_PROMPT_END
```

Use the user's number if they gave one; otherwise leave the default 20 (ask for 40 to 50 on a large
migration). Exit 1 means the loop cannot start: relay the script's message, which names the cause
and the fix (Ralph missing or disabled, `jq` missing, another loop or start in this directory).
Exit 2 means bad arguments: fix them.

## 4. Work, and finish honestly
- Each round: run the check, fix what it reports, run it again. Run a check that needs another
  directory in a subshell, `(cd dir && npm test)`: a bare `cd` moves the session's directory away
  from Ralph's state file.
- Print `<promise>DONE</promise>` only in a round where the check just exited 0, with its output
  shown. Never print it to escape the loop, and never run the check again after printing it.
- Print it twice. After the passing check, put it in a short line, make one tool call that does not
  run the check (`git status --short`), then end your final message with it. Ralph's Stop hook can
  read the transcript before the final message is written, and then it sees only the text before
  your last tool call.
- Blocked on something only the user can give (a credential, a product decision): say so plainly
  in each reply and tell them `/cancel-ralph` stops the loop. Don't fake progress.
- At the end: what changed, the check's final output, and how many rounds it took.
- At the cap Ralph stops on its own. Report the goal as not done, with the check's last output and
  what is still failing; never call a capped run finished.
