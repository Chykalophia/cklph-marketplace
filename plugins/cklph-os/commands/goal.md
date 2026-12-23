---
# Mirrors skills/goal/SKILL.md's description (test/hooks.bats checks they match). This command
# shares the skill's name, so its description is the one Claude sees; keep the trigger text here.
description: Use when told to keep going, or not to stop, until tests, tsc, lint or a build pass, when the user won't babysit a chore with such a check, or when a chore is called a goal. Runs it in a Ralph loop with no check-ins, until the check passes or the round cap is hit.
argument-hint: <chore and how to check it> [--max-iterations N]
allowed-tools: ["Bash(${CLAUDE_PLUGIN_ROOT}/scripts/goal-start.sh:*)"]
---

Read `${CLAUDE_PLUGIN_ROOT}/skills/goal/SKILL.md` (the **goal** skill) and follow it for: $ARGUMENTS
