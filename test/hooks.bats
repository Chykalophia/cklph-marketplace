#!/usr/bin/env bats
# Tests for cklph-os quality-gate hooks.  Run:  bats test/

HOOKS="${BATS_TEST_DIRNAME}/../plugins/cklph-os/hooks"

setup() {
  TMP="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMP"
}

# Output assertions. Never assert with a bare `[[ ... ]]`: on macOS's bash 3.2 a false `[[` does not
# trip `set -e`, so the test passes regardless. A function that returns 1 fails on every bash.
has()   { [[ "$output" == *"$1"* ]] || { echo "expected output to contain: $1" >&2; return 1; }; }
hasnt() { [[ "$output" != *"$1"* ]] || { echo "expected output NOT to contain: $1" >&2; return 1; }; }

# Real PostToolUse payloads. Write and Edit results carry NO `success` field (PostToolUse only fires
# after a successful call). Never fake "tool_response":{"success":true}: it hides a hook that
# waits for that field and so never runs on a real edit.
write_payload() {  # write_payload <file>
  printf '{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"%s","content":"x"},"tool_response":{"type":"create","filePath":"%s","content":"x","structuredPatch":[],"originalFile":null}}' "$1" "$1"
}
edit_payload() {  # edit_payload <file>
  printf '{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{"file_path":"%s","old_string":"a","new_string":"b"},"tool_response":{"filePath":"%s","oldString":"a","newString":"b","originalFile":"a","structuredPatch":[],"userModified":false,"replaceAll":false}}' "$1" "$1"
}

@test "nextjs-quality-check: clean non-app TS file passes (exit 0)" {
  : > "$TMP/next.config.js"
  printf 'export const x = 1;\n' > "$TMP/util.ts"
  run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/util.ts")"
  [ "$status" -eq 0 ]
  has "Passed"
}

@test "nextjs-quality-check: runs on a real Write payload; page missing default export fails (exit 2)" {
  : > "$TMP/next.config.js"
  mkdir -p "$TMP/app"
  printf 'export const config = {};\n' > "$TMP/app/page.tsx"
  run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/app/page.tsx")"
  [ "$status" -eq 2 ]
  has "Page must have a default export"
}

@test "nextjs-quality-check: runs on a real Edit payload (exit 2)" {
  : > "$TMP/next.config.js"
  mkdir -p "$TMP/app"
  printf 'export default function Layout() { return null }\n' > "$TMP/app/layout.tsx"
  run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(edit_payload "$TMP/app/layout.tsx")"
  [ "$status" -eq 2 ]
  has "Layout must accept children"
}

@test "nextjs-quality-check: a path merely containing 'app/' is not App Router (exit 0)" {
  : > "$TMP/next.config.js"
  mkdir -p "$TMP/webapp/src"
  printf 'const [a] = useState(0);\n' > "$TMP/webapp/src/x.ts"
  run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/webapp/src/x.ts")"
  [ "$status" -eq 0 ]
  hasnt "use client"
}

@test "nextjs-quality-check: skips non-JS/TS files (exit 0)" {
  printf '# readme\n' > "$TMP/readme.md"
  run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/readme.md")"
  [ "$status" -eq 0 ]
  hasnt "Next.js Quality Check"
}

@test "security-check: reads path from stdin and passes a clean file (exit 0)" {
  printf 'const x = 1;\n' > "$TMP/clean.ts"
  run bash "$HOOKS/security-check.sh" <<< "{\"tool_input\":{\"file_path\":\"$TMP/clean.ts\"}}"
  [ "$status" -eq 0 ]
  has "Security Check:"
}

@test "security-check: detects an AWS access key (exit 0, advisory)" {
  printf 'const k = "AKIAIOSFODNN7EXAMPLE";\n' > "$TMP/secret.ts"
  run bash "$HOOKS/security-check.sh" <<< "{\"tool_input\":{\"file_path\":\"$TMP/secret.ts\"}}"
  [ "$status" -eq 0 ]
  has "AKIA"
}

@test "security-check: a warning reaches Claude as PostToolUse additionalContext (exit 0)" {
  command -v jq >/dev/null || skip "jq required"
  printf 'const k = "AKIAIOSFODNN7EXAMPLE";\n' > "$TMP/secret.ts"
  # Optional scanners (gitleaks, bandit) add to the count; keep them off PATH so it is exact.
  mkdir -p "$TMP/bin"
  for b in cat grep cut tr jq; do ln -s "$(command -v "$b")" "$TMP/bin/$b"; done
  run env PATH="$TMP/bin" "$BASH" "$HOOKS/security-check.sh" <<< "$(write_payload "$TMP/secret.ts")"
  [ "$status" -eq 0 ]
  run jq -r 'select(.hookSpecificOutput.hookEventName == "PostToolUse") | .hookSpecificOutput.additionalContext' <<< "$output"
  [ "$status" -eq 0 ]
  has "AKIA...) detected (line 1)"
  has "Found 1 security warning"
  hasnt "AKIAIOSFODNN7EXAMPLE"
}

@test "security-check: without jq a warning goes to stderr with exit 2 (still shown to Claude)" {
  mkdir -p "$TMP/bin"
  for b in cat grep cut tr; do ln -s "$(command -v "$b")" "$TMP/bin/$b"; done
  printf 'const k = "AKIAIOSFODNN7EXAMPLE";\n' > "$TMP/secret.ts"
  run env PATH="$TMP/bin" "$BASH" "$HOOKS/security-check.sh" "$TMP/secret.ts" </dev/null
  [ "$status" -eq 2 ]
  has "AKIA...) detected (line 1)"
}

@test "security-check: without jq the path is read from the real stdin payload via python3 (exit 2)" {
  command -v python3 >/dev/null || skip "python3 required"
  mkdir -p "$TMP/bin"
  for b in cat grep cut tr python3; do ln -s "$(command -v "$b")" "$TMP/bin/$b"; done
  printf 'const k = "AKIAIOSFODNN7EXAMPLE";\n' > "$TMP/secret.ts"
  run env PATH="$TMP/bin" "$BASH" "$HOOKS/security-check.sh" <<< "$(write_payload "$TMP/secret.ts")"
  [ "$status" -eq 2 ]
  has "Security Check: $TMP/secret.ts"
  has "AKIA...) detected (line 1)"
}

@test "security-check: AKIA and private-key checks are case-sensitive" {
  printf 'Begin by generating a private key.\nconst id = "akiaiosfodnn7exampleab";\n' > "$TMP/prose.md"
  run bash "$HOOKS/security-check.sh" <<< "{\"tool_input\":{\"file_path\":\"$TMP/prose.md\"}}"
  [ "$status" -eq 0 ]
  hasnt "private key detected"
  hasnt "AKIA...) detected"
}

@test "security-check: reports a line number in a file with a NUL byte" {
  printf 'abc\000\nconst k = "AKIAIOSFODNN7EXAMPLE";\n' > "$TMP/bin.dat"
  run bash "$HOOKS/security-check.sh" <<< "{\"tool_input\":{\"file_path\":\"$TMP/bin.dat\"}}"
  [ "$status" -eq 0 ]
  has "AKIA...) detected (line 2)"
}

@test "security-check: detects a single-quoted API key without echoing it" {
  printf "const api_key = 'ABCDEFGHIJKLMNOPQRSTUVWX';\n" > "$TMP/sq.ts"
  run bash "$HOOKS/security-check.sh" <<< "{\"tool_input\":{\"file_path\":\"$TMP/sq.ts\"}}"
  [ "$status" -eq 0 ]
  has "API key detected (line 1)"
  hasnt "ABCDEFGHIJKLMNOPQRSTUVWX"
}

@test "security-check: detects double-quoted API key, single-quoted password and token" {
  printf 'const api_key = "ABCDEFGHIJKLMNOPQRSTUVWX";\n' > "$TMP/dq.ts"
  printf "x = 1\npassword = 'hunter2hunter2'\ntoken: 'abcdefghijklmnop1234'\n" >> "$TMP/dq.ts"
  run bash "$HOOKS/security-check.sh" <<< "{\"tool_input\":{\"file_path\":\"$TMP/dq.ts\"}}"
  has "API key detected (line 1)"
  has "password detected (line 3)"
  has "secret/token detected (line 4)"
  hasnt "hunter2hunter2"
}

@test "pre-commit-gate: skips non-commit Bash commands (exit 0)" {
  run bash "$HOOKS/pre-commit-gate.sh" <<< "{\"tool_input\":{\"command\":\"ls -la\"}}"
  [ "$status" -eq 0 ]
}

# A repo whose staged SKILL.md trips the gate's own description check, so the gate exits 2 if (and
# only if) it ran AND ran inside that repo. Runs from $TMP/elsewhere, mimicking a session whose cwd
# is not the repo being committed.
make_bad_repo() {
  REPO="$TMP/repo"; mkdir -p "$REPO/skills/x" "$TMP/elsewhere"
  git -C "$REPO" init -q
  printf -- '---\nname: x\ndescription: Use when: things break\n---\n' > "$REPO/skills/x/SKILL.md"
  git -C "$REPO" add skills/x/SKILL.md
}
gate() {  # gate <command> [payload cwd, default $TMP/elsewhere]
  # Without jq the gate fails open (exit 0), so every "allowed" assertion would pass vacuously.
  command -v jq >/dev/null || skip "jq required"
  local json; json=$(jq -cn --arg c "$1" --arg d "${2:-$TMP/elsewhere}" '{tool_input:{command:$c},cwd:$d}')
  run bash -c "cd '$TMP/elsewhere' && bash '$HOOKS/pre-commit-gate.sh'" <<< "$json"
}

@test "pre-commit-gate: gates 'git -C <repo> commit' inside that repo (exit 2)" {
  make_bad_repo
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
  has "colon-space"
}

@test "pre-commit-gate: gates 'cd <repo> && git commit' inside that repo (exit 2)" {
  make_bad_repo
  gate "cd $REPO && git commit -m x"
  [ "$status" -eq 2 ]
}

@test "pre-commit-gate: gates commits behind env prefixes and absolute git paths (exit 2)" {
  make_bad_repo
  gate "cd $REPO && GIT_AUTHOR_NAME=x /usr/bin/git -c core.editor=true commit -m x"
  [ "$status" -eq 2 ]
}

@test "pre-commit-gate: gates a commit after || (exit 2)" {
  make_bad_repo
  gate "false || git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
  has "colon-space"
}

@test "pre-commit-gate: gates quoted global options and a quoted -C dir (exit 2)" {
  make_bad_repo
  mkdir -p "$TMP/dir with spaces"; mv "$REPO" "$TMP/dir with spaces/repo"
  gate 'git -C "dir with spaces/repo" commit -m x' "$TMP"
  [ "$status" -eq 2 ]
  has "colon-space"
  gate "git -c user.name=\"A B\" -C '$TMP/dir with spaces/repo' commit -m x"
  [ "$status" -eq 2 ]
  has "colon-space"
}

@test "pre-commit-gate: resolves a relative -C against a preceding cd (exit 2)" {
  make_bad_repo
  gate "cd $TMP && git -C repo commit -m x"
  [ "$status" -eq 2 ]
  has "colon-space"
}

@test "pre-commit-gate: expands \$HOME, \${HOME} and ~ in the commit dir (exit 2)" {
  make_bad_repo
  HOME="$TMP" gate 'cd "$HOME/repo" && git commit -m x'
  [ "$status" -eq 2 ]
  has "colon-space"
  HOME="$TMP" gate 'git -C ~/repo commit -m x'
  [ "$status" -eq 2 ]
  has "colon-space"
}

@test "pre-commit-gate: fails closed when the commit dir can't be resolved (exit 2)" {
  make_bad_repo
  gate 'git -C "$REPO" commit -m x'
  [ "$status" -eq 2 ]
  has "can't tell which repo"
  gate 'cd "$(git rev-parse --show-toplevel)" && git commit -m x'
  [ "$status" -eq 2 ]
  has "can't tell which repo"
  gate 'git --git-dir /p commit -m x'
  [ "$status" -eq 2 ]
  has "can't tell which repo"
  gate "git -C $TMP/missing commit -m x"
  [ "$status" -eq 2 ]
  has "can't tell which repo"
}

@test "pre-commit-gate: a quoted description containing ': ' is valid YAML and passes (exit 0)" {
  REPO="$TMP/repo"; mkdir -p "$REPO/skills/q" "$REPO/skills/s" "$TMP/elsewhere"
  git -C "$REPO" init -q
  printf -- '---\nname: q\ndescription: "Checks docs against reality: moved paths"\n---\n' > "$REPO/skills/q/SKILL.md"
  printf -- "---\nname: s\ndescription: 'Use when: single-quoted'\n---\n" > "$REPO/skills/s/SKILL.md"
  git -C "$REPO" add skills
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 0 ]
  has "PASS: Skill descriptions clean"
}

@test "pre-commit-gate: an unterminated quoted description containing ': ' still fails (exit 2)" {
  REPO="$TMP/repo"; mkdir -p "$REPO/skills/u" "$TMP/elsewhere"
  git -C "$REPO" init -q
  printf -- '---\nname: u\ndescription: "Use when: the quote never closes\n---\n' > "$REPO/skills/u/SKILL.md"
  git -C "$REPO" add skills
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
  has "colon-space"
  printf -- "---\nname: u\ndescription: 'Use when: closed' # note\n---\n" > "$REPO/skills/u/SKILL.md"
  git -C "$REPO" add skills
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 0 ]
}

@test "pre-commit-gate: a plain commit in a clean dir still passes (exit 0)" {
  mkdir -p "$TMP/elsewhere"
  gate "git commit -m x"
  [ "$status" -eq 0 ]
  hasnt "can't tell which repo"
}

# A stand-in eslint: records "<dir it ran in>|<its args>" and fails when that dir holds .lint-fail.
# Its --help lists --no-warn-ignored, as flat-config ESLint 8.56+ does, unless that dir holds .legacy
# (an older ESLint, or ESLINT_USE_FLAT_CONFIG=false). --help calls are not recorded.
fake_eslint() {  # fake_eslint <dir that gets node_modules/.bin/eslint>
  mkdir -p "$1/node_modules/.bin"
  printf '#!/bin/bash\nif [ "$1" = --help ]; then echo "--max-warnings Int"; [ -f "$PWD/.legacy" ] || echo "--no-warn-ignored"; exit 0; fi\nprintf "%%s|%%s\\n" "$PWD" "$*" >> "%s/eslint.log"\n[ -f "$PWD/.lint-fail" ] && exit 1\nexit 0\n' \
    "$TMP" > "$1/node_modules/.bin/eslint"
  chmod +x "$1/node_modules/.bin/eslint"
}
make_ts_repo() {  # a repo with one staged file, frontend/src/a.ts
  REPO="$TMP/repo"; mkdir -p "$REPO/frontend/src" "$TMP/elsewhere"
  git -C "$REPO" init -q
  printf 'export const a = 1\n' > "$REPO/frontend/src/a.ts"
  git -C "$REPO" add frontend/src/a.ts
}

@test "pre-commit-gate: lints from the subfolder that holds the ESLint config, paths relative to it (exit 0)" {
  make_ts_repo
  printf 'export default []\n' > "$REPO/frontend/eslint.config.mjs"
  fake_eslint "$REPO/frontend"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 0 ]
  has "PASS: ESLint (frontend)"
  run cat "$TMP/eslint.log"
  has "/frontend|--max-warnings=0 --no-warn-ignored src/a.ts"
}

@test "pre-commit-gate: a subfolder ESLint failure still blocks (exit 2)" {
  make_ts_repo
  printf 'export default []\n' > "$REPO/frontend/eslint.config.mjs"
  fake_eslint "$REPO/frontend"
  touch "$REPO/frontend/.lint-fail"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
  has "FAIL: ESLint errors found (frontend)"
}

@test "pre-commit-gate: a staged file no ESLint config covers is skipped, not failed (exit 0)" {
  make_ts_repo
  fake_eslint "$REPO"            # eslint is installed at the root, but no config exists anywhere
  touch "$REPO/.lint-fail"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 0 ]
  has "SKIP: 1 staged file(s) outside any ESLint config"
  [ ! -f "$TMP/eslint.log" ]
}

@test "pre-commit-gate: each file lints under its own nearest config (repo root and frontend)" {
  make_ts_repo
  mkdir -p "$REPO/lib"; printf 'export const b = 2\n' > "$REPO/lib/b.ts"; git -C "$REPO" add lib/b.ts
  printf 'export default []\n' > "$REPO/eslint.config.js"
  printf 'export default []\n' > "$REPO/frontend/eslint.config.mjs"
  fake_eslint "$REPO"            # hoisted: frontend finds the root's eslint by searching upward
  gate "cd $REPO/frontend && git commit -m x"
  [ "$status" -eq 0 ]
  has "PASS: ESLint (repo root)"
  has "PASS: ESLint (frontend)"
  run cat "$TMP/eslint.log"
  has "/repo|--max-warnings=0 --no-warn-ignored lib/b.ts"
  has "/repo/frontend|--max-warnings=0 --no-warn-ignored src/a.ts"
}

@test "pre-commit-gate: a config with no local eslint skips that lint root (exit 0)" {
  make_ts_repo
  printf 'export default []\n' > "$REPO/frontend/eslint.config.mjs"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 0 ]
  has "SKIP: eslint not installed locally (frontend)"
}

@test "pre-commit-gate: an .eslintrc lint root gets no --no-warn-ignored (its ESLint rejects the flag)" {
  make_ts_repo
  printf '{}\n' > "$REPO/frontend/.eslintrc.json"
  fake_eslint "$REPO/frontend"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 0 ]
  run cat "$TMP/eslint.log"
  has "/frontend|--max-warnings=0 src/a.ts"
  hasnt "--no-warn-ignored"
}

@test "pre-commit-gate: a flat config whose ESLint has no --no-warn-ignored runs without it" {
  make_ts_repo
  printf 'export default []\n' > "$REPO/frontend/eslint.config.mjs"
  touch "$REPO/frontend/.legacy"    # ESLint before 8.56, or ESLINT_USE_FLAT_CONFIG=false
  fake_eslint "$REPO/frontend"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 0 ]
  run cat "$TMP/eslint.log"
  has "/frontend|--max-warnings=0 src/a.ts"
  hasnt "--no-warn-ignored"
}

# A stand-in tsc: prints <its dir>/.tsc-out and exits 1 when that file exists, else passes.
fake_tsc() {  # fake_tsc <dir that gets tsconfig.json and node_modules/.bin/tsc>
  mkdir -p "$1/node_modules/.bin"
  printf '{}\n' > "$1/tsconfig.json"
  printf '#!/bin/bash\n[ -f "$PWD/.tsc-out" ] || exit 0\ncat "$PWD/.tsc-out"\nexit 1\n' > "$1/node_modules/.bin/tsc"
  chmod +x "$1/node_modules/.bin/tsc"
}
make_test_repo() {  # a repo whose only staged file is tests/unit/a.test.ts, importing code not yet written
  REPO="$TMP/repo"; mkdir -p "$REPO/tests/unit" "$REPO/src" "$TMP/elsewhere"
  git -C "$REPO" init -q
  printf 'import { a } from "../../src/a"\n' > "$REPO/tests/unit/a.test.ts"
  git -C "$REPO" add tests/unit/a.test.ts
  fake_tsc "$REPO"
}
RED_ERR="tests/unit/a.test.ts(1,19): error TS2307: Cannot find module '../../src/a' or its corresponding type declarations."

@test "pre-commit-gate: a tests-first commit whose type errors are all in its staged tests passes (exit 0)" {
  make_test_repo
  printf '%s\n' "$RED_ERR" > "$REPO/.tsc-out"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 0 ]
  has "WARN: tests-first commit: 1 TypeScript error(s)"
  has "PASS: TypeScript (tests-only commit)"
}

@test "pre-commit-gate: a tests-only commit still blocks on a type error outside its staged tests (exit 2)" {
  make_test_repo
  printf '%s\nsrc/b.ts(3,1): error TS2322: Type string is not assignable to type number.\n' "$RED_ERR" > "$REPO/.tsc-out"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
  has "FAIL: TypeScript errors found"
}

@test "pre-commit-gate: a type error in an unstaged test file still blocks a tests-only commit (exit 2)" {
  make_test_repo
  printf 'tests/unit/old.test.ts(1,1): error TS2307: Cannot find module x.\n' > "$REPO/.tsc-out"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
}

@test "pre-commit-gate: a commit staging source as well as tests gets no tests-first allowance (exit 2)" {
  make_test_repo
  printf 'export const b = 1\n' > "$REPO/src/b.ts"; git -C "$REPO" add src/b.ts
  printf '%s\n' "$RED_ERR" > "$REPO/.tsc-out"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
  hasnt "tests-first"
}

@test "pre-commit-gate: a tsc failure with no file (bad compiler option) blocks a tests-only commit (exit 2)" {
  make_test_repo
  printf "error TS5023: Unknown compiler option 'nope'.\n" > "$REPO/.tsc-out"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
  printf 'Something crashed\n' > "$REPO/.tsc-out"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
}

@test "pre-commit-gate: a tests-first commit counts non-ASCII and .d.ts test names (exit 0)" {
  make_test_repo
  printf 'x\n' > "$REPO/src/café.test.ts"; printf 'x\n' > "$REPO/src/b.test.d.ts"
  git -C "$REPO" add src/café.test.ts src/b.test.d.ts
  printf '%s\nsrc/café.test.ts(1,1): error TS2307: x\nsrc/b.test.d.ts(1,1): error TS2307: y\n' "$RED_ERR" > "$REPO/.tsc-out"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 0 ]
  has "WARN: tests-first commit: 3 TypeScript error(s)"
}

@test "pre-commit-gate: a backslash in a tsc path is kept, so it cannot pass as a staged test (exit 2)" {
  make_test_repo
  printf 'tests/unit/a\\.test.ts(1,1): error TS2307: x\n' > "$REPO/.tsc-out"
  gate "git -C $REPO commit -m x"
  [ "$status" -eq 2 ]
}

@test "pre-commit-gate: tests-first paths resolve from a subfolder tsconfig, .. and all (exit 0)" {
  make_test_repo
  mkdir -p "$REPO/app/src/__tests__"
  printf 'x\n' > "$REPO/app/src/__tests__/b.spec.tsx"; git -C "$REPO" add app/src/__tests__/b.spec.tsx
  fake_tsc "$REPO/app"
  printf 'src/__tests__/b.spec.tsx(2,3): error TS2305: x\n../tests/unit/a.test.ts(1,19): error TS2307: y\n' > "$REPO/app/.tsc-out"
  gate "cd $REPO/app && git commit -m x"
  [ "$status" -eq 0 ]
  has "WARN: tests-first commit: 2 TypeScript error(s)"
}

@test "pre-commit-gate: ignores git log --grep commit and git commit-tree (exit 0)" {
  make_bad_repo
  gate "git -C $REPO log --grep commit"
  [ "$status" -eq 0 ]
  gate "git -C $REPO commit-tree HEAD^{tree}"
  [ "$status" -eq 0 ]
}

@test "skill-usage-log: quotes and backslashes in cwd/session still give valid JSON lines" {
  command -v python3 >/dev/null || skip "python3 required"
  export CKLPH_USAGE_DIR="$TMP/usage"
  printf '%s' '{"session_id":"s\"1\\x","cwd":"/a/we\"ird\\dir","hook_event_name":"PostToolUse","tool_name":"Skill","tool_input":{"skill":"cklph-os:plan"}}' \
    | bash "$HOOKS/skill-usage-log.sh"
  printf '%s' '{"session_id":"s2","cwd":"/a/b\\\\","hook_event_name":"UserPromptSubmit","prompt":"/cklph-os:flow go\n"}' \
    | bash "$HOOKS/skill-usage-log.sh"
  run python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
assert len(rows) == 2, rows
assert rows[0]["repo"] == "we\"ird\\dir" and rows[0]["session"] == "s\"1\\x", rows[0]
assert rows[0]["skill"] == "cklph-os:plan" and rows[0]["via"] == "tool", rows[0]
assert rows[1]["repo"] == "b\\\\" and rows[1]["skill"] == "cklph-os:flow", rows[1]
print("ok")' "$TMP/usage/skills.jsonl"
  [ "$status" -eq 0 ]
  has "ok"
}

@test "destructive-command-gate: blocks git reset --hard (exit 2)" {
  run bash "$HOOKS/destructive-command-gate.sh" <<< '{"tool_name":"Bash","tool_input":{"command":"git reset --hard"}}'
  [ "$status" -eq 2 ]
}

@test "destructive-command-gate: full case suite passes" {
  run bash "$HOOKS/tests/destructive-command-gate.test.sh"
  [ "$status" -eq 0 ]
}

@test "gateguard: off unless CKLPH_GATEGUARD is set (exit 0)" {
  run env -u CKLPH_GATEGUARD bash "$HOOKS/gateguard.sh" <<< '{"tool_name":"Edit","tool_input":{"file_path":"/p/a.ts"},"session_id":"s","cwd":"/p"}'
  [ "$status" -eq 0 ]
}

@test "gateguard: full case suite passes" {
  run bash "$HOOKS/tests/gateguard.test.sh"
  [ "$status" -eq 0 ]
}

# A command named like a skill hides the skill's description, so each command must carry its skill's
# trigger text verbatim and point at the skill file.
@test "commands: each shares its skill's description and loads that skill's SKILL.md" {
  command -v python3 >/dev/null || skip "python3 required"
  run python3 -c '
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
bad = []
for cmd in sorted((root / "commands").glob("*.md")):
    skill = root / "skills" / cmd.stem / "SKILL.md"
    if not skill.exists():
        bad.append(cmd.name + ": missing matching skill " + str(skill.relative_to(root)))
        continue
    d = lambda t: re.search(r"^description:[ ]*(.*)$", t, re.M).group(1)
    text = cmd.read_text()
    if d(text) != d(skill.read_text()):
        bad.append(cmd.name + ": description differs from " + str(skill.relative_to(root)))
    if "${CLAUDE_PLUGIN_ROOT}/skills/%s/SKILL.md" % cmd.stem not in text:
        bad.append(cmd.name + ": does not load its SKILL.md")
print("\n".join(bad) or "ok")' "$HOOKS/.."
  [ "$status" -eq 0 ]
  [ "$output" = "ok" ]
}

# External orchestrators route on markers, so markers.md must list every one a skill or agent emits.
# Markers are written in backticks (`## REVIEW CLEAN`); bare "## DRY"-style lines are headings.
@test "markers: every marker in skills/**/*.md and agents (backticked or bare) has a row in flow/markers.md" {
  command -v python3 >/dev/null || skip "python3 required"
  run python3 -c '
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
pat = re.compile(r"`## ([A-Z][A-Z-]*(?: [A-Z][A-Z-]+)*)")
files = [f for f in (root / "skills").rglob("*.md") if f.name != "markers.md"] + list((root / "agents").glob("*.md"))
emitted = {m for f in files for m in pat.findall(f.read_text())}
# Unbackticked line-start "## UPPER" lines must be markers too, unless they are known headings.
HEADINGS = {"CI", "DRY", "JS", "SOLID", "YAGNI"}
bare = re.compile(r"^## ([A-Z][A-Z-]*(?: [A-Z][A-Z-]+)*)[ \t]*$", re.M)
emitted |= {m for f in files for m in bare.findall(f.read_text()) if m not in HEADINGS}
table = set(re.findall(r"^\|[^|]+\| `## ([A-Z][A-Z-]*(?: [A-Z][A-Z-]+)*)", (root / "skills/flow/markers.md").read_text(), re.M))
missing = sorted(emitted - table)
if len(emitted) < 15: print("only %d markers found; the pattern has stopped matching" % len(emitted))
elif missing: print("missing from markers.md: " + ", ".join(missing))
else: print("ok %d" % len(emitted))' "$HOOKS/.."
  [ "$status" -eq 0 ]
  has "ok "
}

@test "reply-shape-context: prints the rules without frontmatter; CKLPH_REPLY_SHAPE=off disables it" {
  run env CLAUDE_PLUGIN_ROOT="$HOOKS/.." bash "$HOOKS/reply-shape-context.sh"
  [ "$status" -eq 0 ]
  has "First line = the answer"
  hasnt "description:"
  hasnt "name: reply-shape"
  [[ "${lines[0]}" != "---" ]] || return 1
  run env CKLPH_REPLY_SHAPE=off CLAUDE_PLUGIN_ROOT="$HOOKS/.." bash "$HOOKS/reply-shape-context.sh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- pre-commit-gate: what the commit will hold, not what the index holds now

make_clean_repo() {  # a repo with one commit, whose SKILL.md is then broken in the working tree only
  REPO="$TMP/repo"; mkdir -p "$REPO/skills/x" "$REPO/sub" "$TMP/elsewhere"
  git -C "$REPO" init -q
  git -C "$REPO" config user.email t@example.com; git -C "$REPO" config user.name t
  printf -- '---\nname: x\ndescription: Use when things break\n---\n' > "$REPO/skills/x/SKILL.md"
  git -C "$REPO" add . && git -C "$REPO" commit -qm base
  printf -- '---\nname: x\ndescription: Use when: things break\n---\n' > "$REPO/skills/x/SKILL.md"
}

@test "pre-commit-gate: checks what the same call stages: add, commit -a, -am, a path, -i (exit 2)" {
  make_clean_repo
  for c in 'git add -A && git commit -m x' 'git add skills && git commit -m x' 'git add . ; git commit -m x' \
           'git stage "skills/x/SKILL.md" && git commit -m x' 'git add skills/x/*.md && git commit -m x' \
           'git commit -a -m x' 'git commit -am x' 'git commit --all -m x' 'git commit -qam x' \
           'git commit -m x skills/x/SKILL.md' 'git commit -m x -- skills' 'git commit -i skills -m x' \
           'cd sub && git add ../skills && cd .. && git commit -m x' \
           'cd sub && git commit -am x' 'git add -u && git status && git commit -m x'; do
    gate "$c" "$REPO"
    [ "$status" -eq 2 ] || { echo "not blocked: $c" >&2; return 1; }
    has "colon-space"
  done
}

@test "pre-commit-gate: replaying the adds leaves the real index and object store alone" {
  make_clean_repo
  local before; before=$(git -C "$REPO" status --porcelain; find "$REPO/.git/objects" -type f | sort; cksum < "$REPO/.git/index")
  gate 'git add -A && git commit -m x' "$REPO"
  [ "$status" -eq 2 ]
  [ "$before" = "$(git -C "$REPO" status --porcelain; find "$REPO/.git/objects" -type f | sort; cksum < "$REPO/.git/index")" ]
}

@test "pre-commit-gate: add and commit of a good change in one call passes (exit 0)" {
  make_clean_repo
  git -C "$REPO" checkout -q -- .
  printf 'hello\n' > "$REPO/readme.md"
  for c in 'git add -A && git commit -m x' 'git add readme.md && git commit -m "add: readme"' \
           "$(printf 'git add -A && git commit -m "$(cat <<%sEOF%s\nfix: say $HOME, `git add` and (that)\n\nEOF\n)"' "'" "'")"; do
    gate "$c" "$REPO"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output" >&2; return 1; }
    has "All checks passed"
  done
}

@test "pre-commit-gate: asks to stage in its own call when the adds can't be replayed (exit 2)" {
  make_clean_repo
  for c in 'git add $FILES && git commit -m x' 'git add $(git ls-files -m) && git commit -m x' \
           'git add -p && git commit -m x' 'git commit -p -m x' 'git add {a,b}.md && git commit -m x' \
           'echo hi > new.md && git add new.md && git commit -m x' 'git mv sub tub && git commit -m x' \
           'git add --pathspec-from-file=l && git commit -m x'; do
    gate "$c" "$REPO"
    [ "$status" -eq 2 ] || { echo "not blocked: $c" >&2; return 1; }
    has "Stage in one call"
  done
}

@test "pre-commit-gate: asks to stage first when another git command changes the index (exit 2)" {
  make_clean_repo
  git -C "$REPO" branch feature
  for c in 'git merge --squash feature' 'git merge --no-commit feature' 'git cherry-pick -n feature' \
           'git cherry-pick --no-commit feature' 'git revert -n HEAD' 'git checkout feature -- skills' \
           'git checkout feature skills' 'git restore --source=feature --staged --worktree skills' \
           'git restore -S skills' 'git reset --soft HEAD~1' 'git reset skills' 'git apply --index p.patch' \
           'git apply --cached p.patch' 'git rm --cached skills/x/SKILL.md' 'git stash pop --index' \
           'git add -A && git restore --staged skills' "bash -c 'git reset -q'" 'out=$(git reset)' \
           'git ls-files -m | xargs git add' 'find . -name "*.md" -exec git add {} \;'; do
    gate "$c && git commit -m x" "$REPO"
    [ "$status" -eq 2 ] || { echo "not blocked: $c" >&2; return 1; }
    has "Stage in one call"
  done
}

@test "pre-commit-gate: git commands that leave the index alone, or come after the commit, pass (exit 0)" {
  make_clean_repo
  git -C "$REPO" branch feature
  mkdir "$TMP/other"; git -C "$TMP/other" init -q
  for c in 'git checkout -b new' 'git checkout -b new feature' 'git checkout feature' 'git checkout -- skills' \
           'git checkout skills sub' 'git restore skills' 'git fetch' 'git merge feature' 'git stash list' \
           'git cherry-pick feature' "git -C $TMP/other reset" 'git log -n 1'; do
    gate "$c && git commit -m x" "$REPO"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output" >&2; return 1; }
  done
  gate 'git commit -m x && git add -A && git reset' "$REPO"
  [ "$status" -eq 0 ]
}

@test "pre-commit-gate: quoted text that mentions a commit is not one, a live \$( ) or backtick is" {
  make_bad_repo
  mkdir "$TMP/clean"; git -C "$TMP/clean" init -q
  for c in "git commit -m 'use \`cd app && git commit\` here'" 'git commit -m "say \`cd repo && git commit\`"' \
           "gh pr create --body 'Run \`git -C \$DIR commit\` first'" "grep -rn 'x=\$(git -C \"\$d\" commit' src"; do
    gate "$c" "$TMP/clean"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output" >&2; return 1; }
  done
  for c in 'echo "$(git commit -m "it'"'"'s")"' 'x=`git commit -m x`' 'echo "`git commit -m x`"' \
           'x=${A:-$(git commit -m x)}' $'x="$(\n  # don\'t stop\n  git commit -m x\n)"' $'x="`\ngit commit -m x\n`"' \
           'x=$(echo $(git commit -m x))' $'x=$(cat <<EOF\nit\'s\nEOF\ngit commit -m x)'; do
    gate "$c" "$REPO"
    [ "$status" -eq 2 ] || { echo "not gated: $c" >&2; return 1; }
    has "colon-space"
  done
}

@test "pre-commit-gate: an add of a quoted \$ path, and a cd to the repo top, are checked in one call (exit 2)" {
  make_clean_repo
  mkdir "$REPO/skills/\$id"; cp "$REPO/skills/x/SKILL.md" "$REPO/skills/\$id/SKILL.md"
  for c in "git add 'skills/\$id/SKILL.md' && git commit -m x" 'git add "skills/\$id" && git commit --mess x' \
           'cd "$(git rev-parse --show-toplevel)" && git add skills && git commit -m x' \
           'git add "$(git rev-parse --show-toplevel)/skills" && git commit -m x'; do
    gate "$c" "$REPO/sub"
    [[ "$c" == *show-toplevel* ]] || gate "$c" "$REPO"
    [ "$status" -eq 2 ] || { echo "not blocked: $c" >&2; return 1; }
    has "colon-space"
  done
}

@test "pre-commit-gate: the replay writes no shared index in a split-index repo" {
  make_clean_repo
  git -C "$REPO" config core.splitIndex true; git -C "$REPO" update-index --split-index
  # Enough entries that git would write a new shared file.
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "$i" > "$REPO/f$i.md"; done
  local before; before=$(ls "$REPO/.git" | sort)
  gate 'git add -A && git commit -m x' "$REPO"
  [ "$status" -eq 2 ]
  has "colon-space"
  [ "$before" = "$(ls "$REPO/.git" | sort)" ]
}

@test "pre-commit-gate: an add never runs the shell text around it" {
  make_clean_repo
  gate "git add \"\$(touch $TMP/ran)\" && git commit -m x" "$REPO"
  [ "$status" -eq 2 ]
  [ ! -e "$TMP/ran" ]
}

@test "pre-commit-gate: an add in another repo does not count for this commit (exit 0)" {
  make_clean_repo
  mkdir "$TMP/other"; git -C "$TMP/other" init -q
  gate "cd $TMP/other && git add -A && cd $REPO && git commit -m x --allow-empty" "$REPO"
  [ "$status" -eq 0 ]
}

@test "pre-commit-gate: does not claim checks passed when nothing is staged" {
  make_clean_repo
  gate 'git commit --amend --no-edit' "$REPO"
  [ "$status" -eq 0 ]
  has "no file was checked"
  hasnt "All checks passed"
}

@test "pre-commit-gate: sees commits behind keywords, wrappers, quotes and nested shells (exit 2)" {
  make_bad_repo
  for c in 'if true; then git commit -m x; fi' '{ git commit -m x; }' '! git commit -m x' 'time git commit -m x' \
           'command git commit -m x' 'sudo git commit -m x' 'env A=1 git commit -m x' '"git" commit -m x' \
           "bash -c 'git commit -m x'" "bash -lc \"cd $REPO && git commit -m x\"" "eval 'git commit -m x'" \
           '(git commit -m x)' 'out=$(git commit -m x)' 'for i in 1; do git commit -m x; done' \
           "$(printf 'bash <<EOF\ngit commit -m x\nEOF')"; do
    gate "$c" "$REPO"
    [ "$status" -eq 2 ] || { echo "not gated: $c" >&2; return 1; }
  done
}

@test "pre-commit-gate: a subshell's cd ends with it (exit 2)" {
  make_bad_repo
  gate "(cd $TMP/elsewhere && ls); git commit -m x" "$REPO"
  [ "$status" -eq 2 ]
  has "colon-space"
}

@test "pre-commit-gate: text that only mentions a commit is not one (exit 0)" {
  make_bad_repo
  for c in 'echo "then run git commit -m x"' "grep -rn 'git commit' ." 'git log --oneline # git commit' \
           "$(printf 'cat > notes.md <<EOF\ncd \$X && git commit -m x\nEOF')"; do
    gate "$c" "$REPO"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output" >&2; return 1; }
    hasnt "Pre-Commit Quality Gate"
  done
}

@test "pre-commit-gate: commits in two folders in one call are refused, not half checked (exit 2)" {
  make_bad_repo
  gate "git commit -m x; cd $REPO && git commit -m y" "$TMP/elsewhere"
  [ "$status" -eq 2 ]
  has "more than one folder"
}

@test "pre-commit-gate: reads the payload with python3 when jq is missing (exit 2)" {
  command -v python3 >/dev/null || skip "python3 required"
  make_bad_repo
  mkdir -p "$TMP/bin"
  for b in cat grep cut tr python3 awk git mktemp rm wc head sed dirname basename xargs cp mkdir env; do
    ln -s "$(command -v "$b")" "$TMP/bin/$b"
  done
  run env PATH="$TMP/bin" "$BASH" "$HOOKS/pre-commit-gate.sh" <<< "{\"cwd\":\"$REPO\",\"tool_input\":{\"command\":\"git commit -m x\"}}"
  [ "$status" -eq 2 ]
  has "colon-space"
}

@test "pre-commit-gate: fails closed when its tokenizer is missing (exit 2)" {
  cp "$HOOKS/pre-commit-gate.sh" "$TMP/lone.sh"
  run bash "$TMP/lone.sh" <<< '{"tool_input":{"command":"git commit -m x"}}'
  [ "$status" -eq 2 ]
  has "Reinstall"
}

@test "pre-commit-gate: from a subfolder, files staged elsewhere are still linted and checked (exit 2)" {
  make_ts_repo; fake_eslint "$REPO/frontend"; : > "$REPO/frontend/eslint.config.mjs"; : > "$REPO/frontend/.lint-fail"
  mkdir "$REPO/docs"
  gate "git commit -m x" "$REPO/docs"
  [ "$status" -eq 2 ]
  has "ESLint"
  make_bad_repo; mkdir -p "$REPO/docs"
  gate "git commit -m x" "$REPO/docs"
  [ "$status" -eq 2 ]
  has "colon-space"
}

fake_semgrep() {  # logs its folder and arguments; fails when a named file is missing
  mkdir -p "$TMP/sg"
  printf '#!/bin/bash\nprintf "%%s|%%s\\n" "$PWD" "$*" >> "%s/semgrep.log"\nfor a in "$@"; do case "$a" in *.ts) [ -f "$a" ] || exit 1 ;; esac; done\nexit 0\n' "$TMP" > "$TMP/sg/semgrep"
  chmod +x "$TMP/sg/semgrep"
  PATH="$TMP/sg:$PATH"
}

@test "pre-commit-gate: semgrep runs from the repo root when the commit runs in a subfolder (exit 0)" {
  make_ts_repo; fake_semgrep; mkdir "$REPO/.semgrep"
  gate "git commit -m x" "$REPO/frontend"
  [ "$status" -eq 0 ]
  grep -q "^$(cd "$REPO" && pwd -P)|.*frontend/src/a.ts" "$TMP/semgrep.log"
}

@test "pre-commit-gate: a renamed and edited file is checked (exit 2)" {
  make_clean_repo
  git -C "$REPO" checkout -q -- .
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "line $i"; done >> "$REPO/skills/x/SKILL.md"
  git -C "$REPO" commit -qam long
  mkdir "$REPO/skills/y"; git -C "$REPO" mv skills/x/SKILL.md skills/y/SKILL.md
  sed -i.bak 's/Use when things/Use when: things/' "$REPO/skills/y/SKILL.md"; rm "$REPO/skills/y/SKILL.md.bak"
  git -C "$REPO" add -A
  git -C "$REPO" diff --cached --name-status -M | grep -q '^R'
  gate "git commit -m x" "$REPO"
  [ "$status" -eq 2 ]
  has "colon-space"
}

@test "pre-commit-gate: the staged SKILL.md is checked, not a version fixed only on disk (exit 2)" {
  make_bad_repo
  printf -- '---\nname: x\ndescription: Use when things break\n---\n' > "$REPO/skills/x/SKILL.md"
  gate "git commit -m x" "$REPO"
  [ "$status" -eq 2 ]
  has "colon-space"
}

@test "pre-commit-gate: a partly staged file can't pass on its working-tree version (exit 2)" {
  make_ts_repo; fake_eslint "$REPO/frontend"; : > "$REPO/frontend/eslint.config.mjs"
  printf 'export const a = 2\n' > "$REPO/frontend/src/a.ts"
  gate "git commit -m x" "$REPO"
  [ "$status" -eq 2 ]
  has "not staged"
  gate "git add -A frontend/src && git commit -m x" "$REPO"
  [ "$status" -eq 0 ]
}

@test "pre-commit-gate: a long eslint --help still shows the flag (no SIGPIPE race)" {
  make_ts_repo; fake_eslint "$REPO/frontend"; : > "$REPO/frontend/eslint.config.mjs"
  # Prints the flag, then more than a pipe holds, as a slow --help does after grep -q has left.
  sed -i.bak 's/^if \[ "$1" = --help \]; then/&  echo "--no-warn-ignored"; for i in $(seq 1 30000); do echo "padding padding"; done;/' "$REPO/frontend/node_modules/.bin/eslint"
  gate "git commit -m x" "$REPO"
  [ "$status" -eq 0 ]
  grep -q -- '--no-warn-ignored' "$TMP/eslint.log"
}

# --- nextjs-quality-check, security-check: what they cover and how Claude hears about it

context() { jq -r '.hookSpecificOutput.additionalContext' <<< "$output"; }

@test "nextjs-quality-check: silent outside a Next.js project (exit 0)" {
  mkdir -p "$TMP/app"
  printf '{"scripts":{"next":"node next.js"},"dependencies":{"vite":"5"}}' > "$TMP/package.json"
  printf 'const [a] = useState(0);\n' > "$TMP/app/page.tsx"
  run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/app/page.tsx")"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '{"dependencies":{"next":"^16.0.0"}}' > "$TMP/package.json"
  run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/app/page.tsx")"
  [ "$status" -eq 2 ]
}

@test "nextjs-quality-check: a suggestion reaches Claude as additionalContext (exit 0)" {
  command -v jq >/dev/null || skip "jq required"
  : > "$TMP/next.config.js"
  printf 'export const x = <img src="a" />;\n' > "$TMP/x.tsx"
  run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/x.tsx")"
  [ "$status" -eq 0 ]
  output=$(context)
  has "Use next/image"
}

@test "nextjs-quality-check: homepage.tsx and grid-layout.tsx are ordinary components (exit 0)" {
  : > "$TMP/next.config.js"; mkdir -p "$TMP/app"
  for f in homepage grid-layout; do
    printf 'export const X = () => null;\n' > "$TMP/app/$f.tsx"
    run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/app/$f.tsx")"
    [ "$status" -eq 0 ]
  done
}

@test "nextjs-quality-check: a re-exported default counts; a default re-exported by name does not" {
  : > "$TMP/next.config.js"; mkdir -p "$TMP/app"
  for body in "export { default } from './home'" "export { Home as default, metadata } from './home'" "$(printf 'export {\n  default,\n  metadata,\n} from "./home"')"; do
    printf '%s\n' "$body" > "$TMP/app/page.tsx"
    run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/app/page.tsx")"
    [ "$status" -eq 0 ] || { echo "rejected: $body" >&2; return 1; }
  done
  printf '%s\n' "export { default as Home } from './home'" > "$TMP/app/page.tsx"
  run bash "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/app/page.tsx")"
  [ "$status" -eq 2 ]
}

@test "edit hooks: with neither jq nor python3 they say once per session that they did not run" {
  mkdir -p "$TMP/bin" "$TMP/t"
  for b in cat grep cut tr dirname; do ln -s "$(command -v "$b")" "$TMP/bin/$b"; done
  printf 'x\n' > "$TMP/x.ts"
  for h in nextjs-quality-check security-check; do
    run env PATH="$TMP/bin" TMPDIR="$TMP/t" "$BASH" "$HOOKS/$h.sh" <<< "$(write_payload "$TMP/x.ts")"
    [ "$status" -eq 0 ]
    has '"additionalContext":"'"$h: SKIPPED"
    run env PATH="$TMP/bin" TMPDIR="$TMP/t" "$BASH" "$HOOKS/$h.sh" <<< "$(write_payload "$TMP/x.ts")"
    [ -z "$output" ]
  done
}

@test "nextjs-quality-check: works with python3 and no jq (exit 2)" {
  command -v python3 >/dev/null || skip "python3 required"
  mkdir -p "$TMP/bin" "$TMP/app"; : > "$TMP/next.config.js"
  for b in cat grep cut tr dirname python3; do ln -s "$(command -v "$b")" "$TMP/bin/$b"; done
  printf 'export const x = 1;\n' > "$TMP/app/page.tsx"
  run env PATH="$TMP/bin" "$BASH" "$HOOKS/nextjs-quality-check.sh" <<< "$(write_payload "$TMP/app/page.tsx")"
  [ "$status" -eq 2 ]
  has "default export"
}

# Made-up keys, put together here so no scanner reads this file as holding one.
fake_key() { printf '%s%s' "$1" "$(printf 'aB3%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14)"; }

@test "security-check: finds provider keys and quoted JSON keys, by line number only" {
  local n=0 p
  for p in sk-ant- sk-proj- sk_live_ ghp_ github_pat_ xoxb-; do printf 'x %s\n' "$(fake_key "$p")"; done > "$TMP/a.txt"
  printf '{"api_key": "%s"}\n' "$(fake_key Z)" >> "$TMP/a.txt"
  run bash "$HOOKS/security-check.sh" <<< "$(write_payload "$TMP/a.txt")"
  [ "$status" -eq 0 ]
  has "(sk-...) detected (line 1 2)"; has "Stripe live key detected (line 3)"
  has "GitHub token detected (line 4 5)"; has "Slack token detected (line 6)"; has "API key detected (line 7)"
  hasnt "aB3aB3"
}

@test "security-check: scans a notebook (NotebookEdit sends notebook_path)" {
  printf '{"cells":[{"source":["api_key = \\"%s\\""]}]}\n' "$(fake_key Z)" > "$TMP/n.ipynb"
  run bash "$HOOKS/security-check.sh" <<< "{\"tool_name\":\"NotebookEdit\",\"tool_input\":{\"notebook_path\":\"$TMP/n.ipynb\"}}"
  has "API key detected (line 1)"
  run jq -r '.hooks.PostToolUse[] | select(.hooks[].command | contains("security-check")) | .matcher' "$HOOKS/hooks.json"
  has "NotebookEdit"
}

@test "security-check: reads a path given only inside a MultiEdit's edits" {
  printf 'key = "%s"\n' "$(fake_key ghp_)" > "$TMP/m.txt"
  run bash "$HOOKS/security-check.sh" <<< "{\"tool_name\":\"MultiEdit\",\"tool_input\":{\"edits\":[{\"file_path\":\"$TMP/m.txt\"}]}}"
  has "GitHub token detected (line 1)"
}

@test "security-check: a bare value in an env file counts only while git does not ignore the file" {
  git -C "$TMP" init -q
  printf 'NAME=x\nSTRIPE_SECRET=%s\n' "$(fake_key Z)" | tee "$TMP/.env.local" > "$TMP/.env.example"
  run bash "$HOOKS/security-check.sh" <<< "$(write_payload "$TMP/.env.local")"
  has "env file git does not ignore detected (line 2)"
  run bash "$HOOKS/security-check.sh" <<< "$(write_payload "$TMP/.env.example")"
  hasnt "detected"
  printf 'api_key=%s\nAPP_TOKEN=$2b$10$abcdefgh\nAPP_SECRET=ab$cdefghi\nA_TOKEN=$OTHER_TOKEN\nB_TOKEN=${OTHER_TOKEN}\n' "$(fake_key Z)" > "$TMP/.env.local"
  run bash "$HOOKS/security-check.sh" <<< "$(write_payload "$TMP/.env.local")"
  has "env file git does not ignore detected (line 1 2 3)"
  printf '.env.local\n' > "$TMP/.gitignore"
  run bash "$HOOKS/security-check.sh" <<< "$(write_payload "$TMP/.env.local")"
  hasnt "detected"
}

@test "skill-usage-log: names the project folder, not the subfolder, and cut Windows paths" {
  command -v python3 >/dev/null || skip "python3 required"
  export CKLPH_USAGE_DIR="$TMP/usage"
  local tail='"hook_event_name":"PostToolUse","tool_name":"Skill","tool_input":{"skill":"a:b"},"session_id":"s"}'
  CLAUDE_PROJECT_DIR='/a/my"repo' bash "$HOOKS/skill-usage-log.sh" <<< "{\"cwd\":\"/a/my/packages/web\",$tail"
  CLAUDE_PROJECT_DIR='C:\work\winrepo' bash "$HOOKS/skill-usage-log.sh" <<< "{\"cwd\":\"/x\",$tail"
  env -u CLAUDE_PROJECT_DIR bash "$HOOKS/skill-usage-log.sh" <<< "{\"cwd\":\"C:\\\\\\\\work\\\\\\\\cwdrepo\",$tail"
  CLAUDE_PROJECT_DIR='C:\work\endrepo\' bash "$HOOKS/skill-usage-log.sh" <<< "{\"cwd\":\"/x\",$tail"
  CLAUDE_PROJECT_DIR='/a/slashrepo/' bash "$HOOKS/skill-usage-log.sh" <<< "{\"cwd\":\"/x\",$tail"
  run python3 -c 'import json,sys; print([json.loads(l)["repo"] for l in open(sys.argv[1])])' "$TMP/usage/skills.jsonl"
  has "['my\"repo', 'winrepo', 'cwdrepo', 'endrepo', 'slashrepo']"
}

@test "commands: frontmatter values that start with [ are quoted, so they stay YAML strings" {
  run grep -nE '^[a-z-]+: \[[^]]*\] *[^ ]' "${BATS_TEST_DIRNAME}"/../plugins/cklph-os/commands/*.md
  [ "$status" -eq 1 ]
}

@test "mutate-scripts: refuses a bats without --abort instead of reporting nothing caught" {
  command -v python3 >/dev/null || skip "python3 required"
  printf '#!/bin/bash\necho "Usage: bats [OPTIONS] <tests>"\n' > "$TMP/oldbats"; chmod +x "$TMP/oldbats"
  BATS="$TMP/oldbats" run python3 "${BATS_TEST_DIRNAME}/mutate-scripts.py" "${BATS_TEST_DIRNAME}/.."
  [ "$status" -eq 1 ]
  has "has no --abort option"
}
