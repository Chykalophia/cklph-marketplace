---
name: refine
description: The REFINE phase (optional front-door) of the cklph-os flow — sharpen a vague idea into a crisp problem and direction before spec. Use when the goal is fuzzy, or when the user says "grill me" or asks to be interviewed one question at a time before a spec (grill mode, a recommended answer for each). Skip when it's already clear.
---

# refine — sharpen the idea

Use when the ask is vague. Divergent, then convergent — don't jump to a plan. If the *task itself* may
be wrong or missing context (not just fuzzy), run `challenge` first.

1. Restate the ask as a crisp **"How Might We"** problem statement.
2. Ask **3–5 sharpening questions** (who is it for, what does success look like, real constraints).
   In **grill mode**, replace this step with the interview below.
3. Explore a few genuinely different directions; pick one with the user.
4. Surface **key assumptions as a stop-gate** — *"ASSUMPTIONS I'M MAKING: … — correct me now or I proceed"* — plus an explicit **"not doing"** list.

To converge, use the rubric in `@criteria.md` (painkiller-vs-vitamin, value × feasibility, assumption tiers).

## Grill mode
Turn it on when the user says "grill me", "interview me" or "one question at a time", or passes
`--grill`. It needs a person answering, so `flow` in full-agentic mode never turns it on.

- **One question per turn.** Ask it with `AskUserQuestion`: one question, 2 to 4 options, your pick
  first and labelled `(Recommended)`, each option's description naming its trade-off. Where the tool
  is missing, write the same thing in plain text (the question, then the same options in the same
  order with their trade-offs, recommended first) and wait.
- **Biggest fork first.** Ask what would kill the idea or split it into different builds before
  details. Ask nothing whose answer would not change the direction.
- **Look before you ask.** If the repo, the docs or a quick check answers it, find the answer and
  state it as a decision. Never ask the user a fact you can read.
- **Each answer moves the next question.** Follow up on a surprising answer; drop questions it settled.
- **Keep a decision log** and show it every few questions: decision, why, what it rules out.
- **Stop** when nothing open would change the direction, or when the user says "enough" or "go".
  Unasked questions become entries in the assumptions stop-gate (step 4).

Then finish steps 3 and 4 as normal.

## Mid-flight change (impact cascade)
When a requirement changes *during* spec/plan/build, don't just patch the one spot — **cascade**:
identify which **spec sections, plan tasks, and already-built slices** the change invalidates, mark them
**stale**, and route the stale tasks back through `plan` / `build`. An unflagged downstream artifact is
a silent-drift bug.

**Output:** a one-paragraph problem statement + recommended direction (plus the decision log in grill mode). Hands off to `spec`.

Be a sharp thinking partner, not a yes-machine — push back on weak ideas with specifics.
