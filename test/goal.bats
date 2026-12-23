#!/usr/bin/env bats
# Tests for plugins/cklph-os/scripts/goal-start.sh, which starts a Ralph loop for the goal skill.
# A fake ralph-loop install records the arguments its setup script receives.
# Run:  bats test/

G="${BATS_TEST_DIRNAME}/../plugins/cklph-os/scripts/goal-start.sh"
KEY="ralph-loop@claude-plugins-official"

has() { [[ "$output" == *"$1"* ]] || { echo "expected output to contain: $1" >&2; return 1; }; }

setup() {
  command -v jq >/dev/null || skip "jq required"
  T="$(mktemp -d)"
  export CLAUDE_CONFIG_DIR="$T/config"
  export CLAUDE_CODE_SESSION_ID="sess-me"
  export GOAL_MANAGED_SETTINGS="$T/managed-settings.json"
  RALPH="$T/ralph/1.0.1"
  mkdir -p "$CLAUDE_CONFIG_DIR/plugins" "$RALPH/scripts" "$T/proj/.claude"
  # Writes one argument per line, so tests can check exactly what Ralph was given.
  printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s"\necho started\n' "$T/args" > "$RALPH/scripts/setup-ralph-loop.sh"
  chmod +x "$RALPH/scripts/setup-ralph-loop.sh"
  registry "$(jq -n --arg p "$RALPH" '[{scope: "user", installPath: $p}]')"
  enable "$CLAUDE_CONFIG_DIR/settings.json" true
  cd "$T/proj"
}

teardown() { cd "$BATS_TEST_DIRNAME"; rm -rf "$T"; }

# registry <json array of installs for the official key> [extra plugins object]
registry() {
  local extra="${2:-}"
  [ -n "$extra" ] || extra='{}'
  jq -n --argjson v "$1" --argjson extra "$extra" --arg k "$KEY" \
    '{version: 2, plugins: ({"other@x": [{scope: "user", installPath: "/nowhere"}], ($k): $v} + $extra)}' \
    > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
}

# enable <settings file> <true|false>
enable() { jq -n --arg k "$KEY" --argjson b "$2" '{enabledPlugins: {($k): $b}}' > "$1"; }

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

@test "goal: a prompt on stdin through a quoted heredoc keeps backticks, \$ and quotes literal" {
  run bash -c "bash '$G' --max-iterations 3 <<'GOAL'
Done means \`npm test\` exits 0; leave \$HOME and \"quotes\" alone.
GOAL"
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$T/args")" = 'Done means `npm test` exits 0; leave $HOME and "quotes" alone.' ]
  [ "$(sed -n 5p "$T/args")" = "3" ]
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

@test "goal: no task, or only spaces, tabs and newlines, is a usage error (exit 2)" {
  run bash "$G" < /dev/null
  [ "$status" -eq 2 ]
  run bash "$G" "   "
  [ "$status" -eq 2 ]
  run bash "$G" $'\t\n'
  [ "$status" -eq 2 ]
  run bash -c "printf ' \n\t\n' | bash '$G'"
  [ "$status" -eq 2 ]
  [ ! -f "$T/args" ]
}

@test "goal: Ralph not in the registry fails with the install command (exit 1)" {
  jq -n '{version: 2, plugins: {"other@x": [{installPath: "/nowhere"}]}}' \
    > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "claude plugin install $KEY"
}

@test "goal: a ralph-loop from another marketplace is never used (exit 1)" {
  registry '[]' "$(jq -n --arg p "$RALPH" '{"ralph-loop@someone-else": [{scope: "user", installPath: $p}]}')"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "not installed"
  [ ! -f "$T/args" ]
}

@test "goal: a stale install is skipped for the next one that has the setup script (exit 0)" {
  registry "$(jq -n --arg p "$RALPH" '[{scope: "user", installPath: "/nowhere/ralph/0.9"}, {scope: "user", installPath: $p}]')"
  run bash "$G" "task"
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$T/args")" = "task" ]
}

@test "goal: a project-scoped install counts only in its own project" {
  registry "$(jq -n --arg p "$RALPH" '[{scope: "project", projectPath: "/some/other/repo", installPath: $p}]')"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "not installed"
  registry "$(jq -n --arg p "$RALPH" --arg here "$PWD" '[{scope: "local", projectPath: $here, installPath: $p}]')"
  run bash "$G" "task"
  [ "$status" -eq 0 ]
}

@test "goal: a setup script without the executable bit still runs" {
  chmod -x "$RALPH/scripts/setup-ralph-loop.sh"
  run bash "$G" "task"
  [ "$status" -eq 0 ]
  has "started"
}

@test "goal: no registry file fails cleanly (exit 1)" {
  rm "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "no plugin registry"
}

@test "goal: Ralph disabled in user settings fails, since its Stop hook would never run (exit 1)" {
  enable "$CLAUDE_CONFIG_DIR/settings.json" false
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "claude plugin enable $KEY"
  [ ! -f "$T/args" ]
}

@test "goal: Ralph set in no settings scope is off and fails (exit 1)" {
  rm "$CLAUDE_CONFIG_DIR/settings.json"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "not enabled in any settings scope"
  echo '{"enabledPlugins": {}}' > "$CLAUDE_CONFIG_DIR/settings.json"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  [ ! -f "$T/args" ]
}

@test "goal: local settings override project, project overrides user, managed overrides all" {
  enable .claude/settings.local.json false
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has ".claude/settings.local.json"
  rm .claude/settings.local.json
  enable "$CLAUDE_CONFIG_DIR/settings.json" false
  enable .claude/settings.json true
  run bash "$G" "task"
  [ "$status" -eq 0 ]
  enable .claude/settings.local.json true
  enable "$GOAL_MANAGED_SETTINGS" false
  rm "$T/args"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "$GOAL_MANAGED_SETTINGS"
  [ ! -f "$T/args" ]
}

@test "goal: another session's live loop here is refused and its state file is untouched (exit 1)" {
  printf -- '---\nactive: true\niteration: 3\nsession_id: sess-other\n---\n\nother task\n' > .claude/ralph-loop.local.md
  before="$(cat .claude/ralph-loop.local.md)"
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "sess-other"
  [ "$(cat .claude/ralph-loop.local.md)" = "$before" ]
  [ ! -f "$T/args" ]
}

@test "goal: a state file with no session id may be live, so it is refused (exit 1)" {
  printf -- '---\nactive: true\niteration: 1\nsession_id: \n---\n\nlegacy\n' > .claude/ralph-loop.local.md
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "no session id"
  printf -- '---\nactive: true\niteration: 1\n---\n\nlegacy\n' > .claude/ralph-loop.local.md
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  [ ! -f "$T/args" ]
}

@test "goal: this session's own old state file does not block (exit 0)" {
  printf -- '---\nactive: true\nsession_id: sess-me\n---\n\nold\n' > .claude/ralph-loop.local.md
  run bash "$G" "task"
  [ "$status" -eq 0 ]
}

@test "goal: a start already holding the lock is refused; the lock is released after a start" {
  mkdir .claude/ralph-loop.goal.lock
  run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "another goal is starting"
  [ ! -f "$T/args" ]
  rmdir .claude/ralph-loop.goal.lock
  run bash "$G" "task"
  [ "$status" -eq 0 ]
  [ ! -d .claude/ralph-loop.goal.lock ]
}

@test "goal: a lock left over from a crashed start (over a minute old) is taken over (exit 0)" {
  mkdir .claude/ralph-loop.goal.lock
  touch -t 202001010000 .claude/ralph-loop.goal.lock
  run bash "$G" "task"
  [ "$status" -eq 0 ]
  [ ! -d .claude/ralph-loop.goal.lock ]
}

@test "goal: a stale lock another start has just taken over is left to it (exit 1)" {
  mkdir .claude/ralph-loop.goal.lock "$T/slow"
  touch -t 202001010000 .claude/ralph-loop.goal.lock
  # The other start takes the lock between this one's age check and its takeover: the first find
  # answers "old", then the lock becomes new.
  printf '#!/bin/bash\n%s "$@"\n[ -e "%s/once" ] || { : > "%s/once"; touch .claude/ralph-loop.goal.lock; }\n' "$(command -v find)" "$T/slow" "$T/slow" > "$T/slow/find"
  chmod +x "$T/slow/find"
  PATH="$T/slow:$PATH" run bash "$G" "task"
  [ "$status" -eq 1 ]
  has "another goal is starting"
  [ -d .claude/ralph-loop.goal.lock ]
  [ ! -f "$T/args" ]
}
