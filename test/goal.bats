#!/usr/bin/env bats
# Tests for plugins/cklph-os/scripts/goal-start.sh, which starts a Ralph loop for the goal skill.
# A fake ralph-loop install records the arguments its setup script receives.
# Run:  bats test/

G="${BATS_TEST_DIRNAME}/../plugins/cklph-os/scripts/goal-start.sh"

has() { [[ "$output" == *"$1"* ]] || { echo "expected output to contain: $1" >&2; return 1; }; }

setup() {
  command -v jq >/dev/null || skip "jq required"
  T="$(mktemp -d)"
  export CLAUDE_CONFIG_DIR="$T/config"
  export CLAUDE_CODE_SESSION_ID="sess-me"
  RALPH="$T/ralph/1.0.1"
  mkdir -p "$CLAUDE_CONFIG_DIR/plugins" "$RALPH/scripts" "$T/proj"
  # Writes one argument per line, so tests can check exactly what Ralph was given.
  printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s"\necho started\n' "$T/args" > "$RALPH/scripts/setup-ralph-loop.sh"
  chmod +x "$RALPH/scripts/setup-ralph-loop.sh"
  registry "$RALPH"
  cd "$T/proj"
}

teardown() { cd "$BATS_TEST_DIRNAME"; rm -rf "$T"; }

registry() {
  jq -n --arg p "$1" '{version: 2, plugins: {
    "other@x": [{scope: "user", installPath: "/nowhere"}],
    "ralph-loop@claude-plugins-official": [{scope: "user", installPath: $p}]}}' \
    > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
}

args() { cat "$T/args"; }

@test "goal: passes the task with DONE and 20 iterations to Ralph's setup (exit 0)" {
  run bash "$G" "Fix all tsc errors. Done means npx tsc --noEmit exits 0."
  [ "$status" -eq 0 ]
  has "started"
  [ "$(args)" = "$(printf '%s\n' 'Fix all tsc errors. Done means npx tsc --noEmit exits 0.' --completion-promise DONE --max-iterations 20)" ]
}

@test "goal: --max-iterations overrides the cap and is not passed through as task text" {
  run bash "$G" --max-iterations 5 "Make the tests pass."
  [ "$status" -eq 0 ]
  [ "$(args)" = "$(printf '%s\n' 'Make the tests pass.' --completion-promise DONE --max-iterations 5)" ]
}

@test "goal: a task that mentions --max-iterations inside one argument stays task text" {
  run bash "$G" "Document the --max-iterations flag."
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$T/args")" = "Document the --max-iterations flag." ]
  [ "$(sed -n 5p "$T/args")" = "20" ]
}

@test "goal: a bad or missing cap is a usage error and Ralph never starts (exit 2)" {
  for bad in 0 -3 abc 2.5 ""; do
    run bash "$G" --max-iterations "$bad" "task"
    [ "$status" -eq 2 ]
  done
  run bash "$G" "task" --max-iterations
  [ "$status" -eq 2 ]
  [ ! -f "$T/args" ]
}

@test "goal: no task is a usage error (exit 2)" {
  run bash "$G"
  [ "$status" -eq 2 ]
  run bash "$G" "   "
  [ "$status" -eq 2 ]
  [ ! -f "$T/args" ]
}

@test "goal: Ralph not in the registry fails with the install command (exit 1)" {
  jq -n '{version: 2, plugins: {"other@x": [{installPath: "/nowhere"}]}}' \
    > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "claude plugin install ralph-loop@claude-plugins-official"
}

@test "goal: a registry entry whose folder lacks the setup script counts as not installed (exit 1)" {
  registry "$T/gone"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "not installed"
}

@test "goal: a stale ralph entry is skipped for the next one that has the setup script (exit 0)" {
  jq -n --arg p "$RALPH" '{version: 2, plugins: {
    "ralph-loop@old-marketplace": [{installPath: "/nowhere/ralph/0.9"}],
    "ralph-loop@claude-plugins-official": [{installPath: $p}]}}' \
    > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
  run bash "$G" "task"
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$T/args")" = "task" ]
}

@test "goal: no registry file fails cleanly (exit 1)" {
  rm "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "no plugin registry"
}

@test "goal: Ralph disabled in settings fails, since its Stop hook would never run (exit 1)" {
  echo '{"enabledPlugins": {"ralph-loop@claude-plugins-official": false}}' > "$CLAUDE_CONFIG_DIR/settings.json"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "claude plugin enable ralph-loop@claude-plugins-official"
  [ ! -f "$T/args" ]
}

@test "goal: Ralph enabled, or absent from enabledPlugins, starts (exit 0)" {
  echo '{"enabledPlugins": {"ralph-loop@claude-plugins-official": true}}' > "$CLAUDE_CONFIG_DIR/settings.json"
  run bash "$G" "task"
  [ "$status" -eq 0 ]
  echo '{"enabledPlugins": {}}' > "$CLAUDE_CONFIG_DIR/settings.json"
  run bash "$G" "task"
  [ "$status" -eq 0 ]
}

@test "goal: another session's live loop here is refused and its state file is untouched (exit 1)" {
  mkdir -p .claude
  printf -- '---\nactive: true\niteration: 3\nsession_id: sess-other\n---\n\nother task\n' > .claude/ralph-loop.local.md
  before="$(cat .claude/ralph-loop.local.md)"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "sess-other"
  [ "$(cat .claude/ralph-loop.local.md)" = "$before" ]
  [ ! -f "$T/args" ]
}

@test "goal: this session's own old state file, or one with no session id, does not block (exit 0)" {
  mkdir -p .claude
  printf -- '---\nactive: true\nsession_id: sess-me\n---\n\nold\n' > .claude/ralph-loop.local.md
  run bash "$G" "task"
  [ "$status" -eq 0 ]
  printf -- '---\nactive: true\niteration: 1\n---\n\nlegacy\n' > .claude/ralph-loop.local.md
  run bash "$G" "task"
  [ "$status" -eq 0 ]
}
