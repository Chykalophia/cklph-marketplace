#!/usr/bin/env bats
# A comment inside $( ) may hold an unpaired quote. The commands after the ) still run.
# Run:  bats test/

HOOKS="${BATS_TEST_DIRNAME}/../plugins/cklph-os/hooks"

setup() { command -v jq >/dev/null || skip "jq required"; }
gate() {  # gate <script> <command>
  run bash "$HOOKS/$1" < <(jq -cn --arg c "$2" --arg d "$BATS_TEST_TMPDIR" '{tool_input:{command:$c},cwd:$d}')
}

@test "an apostrophe in a comment inside \$( ) does not hide the next command" {
  local c
  for c in 'git reset --hard' 'rm -rf ~' 'git push --force' 'git clean -fd' 'git commit --no-verify -m x'; do
    gate destructive-command-gate.sh $'files=$(\n  # skip what we don\'t need\n  git ls-files\n)\n'"$c"
    [ "$status" -eq 2 ] || { echo "gate let $c through (exit $status)"; false; }
    [[ "$output" != *"open quote"* ]]
    gate destructive-command-gate.sh $'out=$(ls # don\'t list\n)\n'"$c"
    [ "$status" -eq 2 ]
  done
}

@test "an ANSI-C string with an escaped quote does not hide the next command" {
  gate destructive-command-gate.sh $'echo $\'don\\\'t\'\ngit reset --hard'
  [ "$status" -eq 2 ]
  [[ "$output" == *"git reset --hard"* ]]
}

@test "a backtick command over several lines does not hide the rest of its last line" {
  gate destructive-command-gate.sh $'x=`\nls\n`; git reset --hard'
  [ "$status" -eq 2 ]
}

@test "a call that ends inside an open quote or \$( ) is blocked, whatever is in it" {
  local g c
  for g in destructive-command-gate.sh pre-commit-gate.sh; do
    for c in $'git status \'\ngit commit -m x' $'git status "\ngit commit -m x' $'x=$(git status\ngit commit -m x'; do
      gate "$g" "$c"
      [ "$status" -eq 2 ] || { echo "$g allowed: $c"; false; }
      [[ "$output" == *"open quote"* ]]
    done
  done
}

@test "a gate whose awk fails blocks instead of passing" {
  local g
  mkdir "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nexit 2\n' > "$BATS_TEST_TMPDIR/bin/awk"; chmod +x "$BATS_TEST_TMPDIR/bin/awk"
  for g in destructive-command-gate.sh pre-commit-gate.sh; do
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" gate "$g" 'git commit -m x'
    [ "$status" -eq 2 ] || { echo "$g passed without awk"; false; }
    [[ "$output" == *"awk failed"* ]]
  done
}
