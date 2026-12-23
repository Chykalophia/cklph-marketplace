#!/usr/bin/env bats
# Tests for scripts/scan-credentials.sh and .githooks/pre-commit.  Run:  bats test/

ROOT="${BATS_TEST_DIRNAME}/.."

setup() {
  TMP="$(mktemp -d)"; R="$TMP/repo"
  mkdir -p "$R/scripts"; git -C "$R" init -q
  # The scanner refuses to run when git has no identity, and a CI machine has none.
  git -C "$R" config user.name t; git -C "$R" config user.email t@example.com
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
  for p in sk-ant- sk-proj- sk- sk_live_ rk_live_ sk_test_ whsec_ ghp_ github_pat_ xoxb- xoxe- xapp-1- AIza GOCSPX- \
           sb_secret_ glpat- npm_ SG.aB3aB3aB3aB3aB3aB3. hooks.slack.com/services/T0ABCDEF/; do
    printf 'first\nkey = "%s"\n' "$(fake_key "$p")" > "$R/a.txt"; git -C "$R" add a.txt
    scan
    [ "$status" -eq 1 ] || { echo "missed: $p" >&2; return 1; }
    has "a.txt:2"; hasnt "aB3aB3"
  done
  printf -- '-----BEGIN RSA %s KEY-----\n' PRIVATE > "$R/a.txt"
  scan
  [ "$status" -eq 1 ]
}

@test "credentials: AWS temporary keys, Supabase tokens and service-role keys are found, an anon key is not" {
  command -v python3 >/dev/null || skip "python3 required"
  local v
  jwt() { python3 -c 'import base64, json, sys
e = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("=")
print(e({"alg": "HS256", "typ": "JWT"}) + "." + e({"iss": "supabase", "ref": "r" * int(sys.argv[2]), "role": sys.argv[1]}) + "." + "aB3" * 14)' "$1" "$2"; }
  # The padding moves the role through all three base64 offsets.
  for v in "ASIA$(printf 'ABCD%.0s' 1 2 3 4)" "sbp_$(printf 'ab12%.0s' 1 2 3 4 5 6 7 8 9 10)" \
           "$(jwt service_role 18)" "$(jwt service_role 19)" "$(jwt service_role 20)"; do
    printf '%s\n' "$v" > "$R/a.txt"; git -C "$R" add a.txt
    scan; [ "$status" -eq 1 ] || { echo "missed: ${v:0:8}" >&2; return 1; }
  done
  jwt anon 20 > "$R/a.txt"
  scan; [ "$status" -eq 0 ]
}

@test "credentials: a database URL with a password is found, a local or placeholder one is not" {
  local u pw=s3cr3tPw   # apart from the URLs, so this file holds none
  for u in "postgres://app:$pw@db.abcdef.supabase.co:5432/postgres" "postgresql+asyncpg://app:$pw@10.0.0.4/x" \
           "mysql://root:$pw@prod-host/x" "mongodb+srv://a:$pw@c0.mongodb.net" "redis://:$pw@cache.internal:6379"; do
    printf 'DATABASE_URL="%s"\n' "$u" > "$R/a.txt"; git -C "$R" add a.txt
    scan; [ "$status" -eq 1 ] || { echo "missed: $u" >&2; return 1; }
  done
  # shellcheck disable=SC2016
  printf '%s\n' 'postgres://postgres:postgres@localhost:54322/postgres' 'postgres://user:pass@host/db' \
    'postgresql://postgres:[YOUR-PASSWORD]@db.abcdef.supabase.co:5432/postgres' 'postgres://app:$PW@prod.net/x' \
    'postgres://app:${DB_PASS}@prod.net/x' 'redis://:<password>@cache.net' 'postgres://prod.net/x' \
    'mysql://root:hunter2@127.0.0.1/x' 'postgres://a:b1@db.example.com/x' > "$R/a.txt"
  scan; [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
}

@test "credentials: --message reads one file, and a missing one is not a pass" {
  fake_key ghp_ > "$TMP/msg"
  scan --message "$TMP/msg"; [ "$status" -eq 1 ]; hasnt "aB3aB3"
  scan --message "$TMP/gone"; [ "$status" -eq 2 ]
  scan --message; [ "$status" -eq 2 ]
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
