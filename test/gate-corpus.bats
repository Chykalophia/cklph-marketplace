#!/usr/bin/env bats
# Ordinary commands an agent runs, with quotes, comments, heredocs and $( ) in every place they
# usually turn up. Neither gate may block one. The gates block a call they can't read to its end, so
# a tokenizer that loses track of a quote shows up here.  Run:  bats test/

HOOKS="${BATS_TEST_DIRNAME}/../plugins/cklph-os/hooks"
CORPUS="${BATS_TEST_DIRNAME}/fixtures/agent-commands.txt"

setup() {
  command -v jq >/dev/null || skip "jq required"
  TMP="$(mktemp -d)"; R="$TMP/repo"
  mkdir -p "$R/src" "$R/app/routes"; git -C "$R" init -q
  printf 'export const a = 1\n' | tee "$R/src/a.ts" > "$R/app/routes/\$id.tsx"
  printf '# Readme\n' > "$R/README.md"
}
teardown() { rm -rf "$TMP"; }

# Reads the commands, separated by lines of %%, into CMDS.
load_corpus() {
  local line cur=""
  CMDS=()
  while IFS= read -r line; do
    if [ "$line" = "%%" ]; then CMDS+=("${cur%$'\n'}"); cur=""; else cur="$cur$line"$'\n'; fi
  done < "$CORPUS"
  CMDS+=("${cur%$'\n'}")
}
all_pass() {  # all_pass <gate script>
  local c out bad=0
  load_corpus
  [ "${#CMDS[@]}" -ge 50 ]
  for c in "${CMDS[@]}"; do
    out=$(cd "$R" && jq -cn --arg c "$c" --arg d "$R" '{tool_input:{command:$c},cwd:$d}' | bash "$HOOKS/$1" 2>&1) && continue
    printf 'blocked: %s\n%s\n\n' "$c" "$out"; bad=$((bad + 1))
  done
  [ "$bad" -eq 0 ]
}

@test "corpus: every command is valid bash" {
  local c
  load_corpus
  for c in "${CMDS[@]}"; do bash -n -c "$c" || { echo "not valid: $c"; return 1; }; done
}

@test "corpus: destructive-command-gate allows all of it" { all_pass destructive-command-gate.sh; }

@test "corpus: pre-commit-gate allows all of it" { all_pass pre-commit-gate.sh; }
