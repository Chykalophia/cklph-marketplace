#!/usr/bin/env bats
# Tests for scripts/scan-credentials.sh and .githooks/pre-commit.  Run:  bats test/

ROOT="${BATS_TEST_DIRNAME}/.."

setup() {
  TMP="$(mktemp -d)"; R="$TMP/repo"
  mkdir -p "$R/scripts"; git -C "$R" init -q
  cp "$ROOT/scripts/scan-credentials.sh" "$ROOT/scripts/scan_identifiers.py" "$R/scripts/"
  git -C "$R" add -A
}
teardown() { rm -rf "$TMP"; }
has()   { [[ "$output" == *"$1"* ]] || { echo "expected output to contain: $1" >&2; return 1; }; }
hasnt() { [[ "$output" != *"$1"* ]] || { echo "expected output NOT to contain: $1" >&2; return 1; }; }
# Made-up keys, put together here so no scanner reads this file as holding one.
fake_key() { printf '%s%s' "$1" "$(printf 'aB3%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14)"; }
scan() { run bash -c 'cd "$1" && shift && bash scripts/scan-credentials.sh "$@"' _ "$R" "$@"; }

@test "credentials: every tracked file in this repo is clean" {
  run bash -c 'cd "$1" && bash scripts/scan-credentials.sh' _ "$ROOT"
  [ "$status" -eq 0 ]
}

@test "credentials: each key format is found, by file and line only (exit 1)" {
  local p
  for p in sk-ant- sk-proj- sk- sk_live_ rk_live_ ghp_ github_pat_ xoxb- AIza; do
    printf 'first\nkey = "%s"\n' "$(fake_key "$p")" > "$R/a.txt"; git -C "$R" add a.txt
    scan
    [ "$status" -eq 1 ] || { echo "missed: $p" >&2; return 1; }
    has "a.txt:2"; hasnt "aB3aB3"
  done
  printf -- '-----BEGIN RSA %s KEY-----\n' PRIVATE > "$R/a.txt"
  scan
  [ "$status" -eq 1 ]
}

@test "credentials: AWS's documentation key passes, a real-shaped one beside it does not" {
  printf 'AKIAIOSFODNN7EXAMPLE\n' > "$R/a.txt"; git -C "$R" add a.txt
  scan; [ "$status" -eq 0 ]
  printf 'AKIAIOSFODNN7EXAMPLE AKIA%s\n' ABCDEFGHIJKLMNOP > "$R/a.txt"
  scan; [ "$status" -eq 1 ]
}

@test "credentials: --staged reads the index, also from a subfolder" {
  fake_key ghp_ > "$R/a.txt"; git -C "$R" add a.txt; printf 'clean\n' > "$R/a.txt"
  scan; [ "$status" -eq 0 ]
  scan --staged; [ "$status" -eq 1 ]
  mkdir "$R/sub"
  run bash -c 'cd "$1/sub" && bash ../scripts/scan-credentials.sh --staged' _ "$R"
  [ "$status" -eq 1 ]
}

@test "credentials: a scan that can't run is not a pass (exit 2)" {
  run bash -c 'cd "$1" && bash "$2/scripts/scan-credentials.sh"' _ "$TMP" "$R"
  [ "$status" -eq 2 ]
  scan --stagd; [ "$status" -eq 2 ]
}

@test "pre-commit hook: refuses a staged credential even when the client-name scan passes" {
  command -v python3 >/dev/null || skip "python3 required"
  printf 'x' | shasum -a 256 2>/dev/null | cut -c1-64 > "$TMP/deny" || true
  [ -s "$TMP/deny" ] || printf 'x' | sha256sum | cut -c1-64 > "$TMP/deny"
  hook() { run env -u CI CKLPH_IDENTIFIER_DENYLIST="$TMP/deny" CKLPH_IDENTIFIER_DENYLIST_LOCAL="$TMP/none" bash -c 'cd "$1" && bash "$2/.githooks/pre-commit"' _ "$R" "$ROOT"; }
  printf 'fine\n' > "$R/a.txt"; git -C "$R" rm -rq --cached scripts; git -C "$R" add a.txt
  hook; [ "$status" -eq 0 ]
  fake_key ghp_ > "$R/a.txt"; git -C "$R" add a.txt
  hook; [ "$status" -eq 1 ]
  has "a.txt:1"
}
