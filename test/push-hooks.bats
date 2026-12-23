#!/usr/bin/env bats
# .githooks/commit-msg and .githooks/pre-push, run by git itself in a throwaway repo with a throwaway
# remote. The client name is made up and hashed here.  Run:  bats test/

ROOT="${BATS_TEST_DIRNAME}/.."

setup() {
  command -v python3 >/dev/null || skip "python3 required"
  TMP="$(mktemp -d)"; R="$TMP/repo"
  git init -q --bare "$TMP/origin.git"
  git init -q -b main "$R"; mkdir "$R/scripts"
  cp "$ROOT/scripts/scan-credentials.sh" "$ROOT/scripts/scan_identifiers.py" "$R/scripts/"
  cp -R "$ROOT/.githooks" "$R/.githooks"
  python3 -c 'import hashlib; print(hashlib.sha256(b"quorvextamblin").hexdigest())' > "$TMP/deny"
  export CKLPH_IDENTIFIER_DENYLIST="$TMP/deny" CKLPH_IDENTIFIER_DENYLIST_LOCAL="$TMP/none"
  unset CI
  git -C "$R" config user.name t; git -C "$R" config user.email t@example.com
  git -C "$R" config core.hooksPath .githooks
  git -C "$R" remote add origin "$TMP/origin.git"
  git -C "$R" add -A; git -C "$R" commit -qm base; git -C "$R" push -q origin main
}
teardown() { rm -rf "$TMP"; }
has()   { [[ "$output" == *"$1"* ]] || { echo "expected output to contain: $1, got: $output" >&2; return 1; }; }
hasnt() { [[ "$output" != *"$1"* ]] || { echo "expected output NOT to contain: $1" >&2; return 1; }; }
fake_key() { printf '%s%s' "$1" "$(printf 'aB3%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14)"; }
commit() { git -C "$R" commit -q --allow-empty "$@"; }
unchecked() { commit --no-verify "$@"; }   # what a cherry-pick or rebase lets through
refused() {  # refused <text>: the push fails, says <text>, and the remote does not move
  local before; before=$(git -C "$TMP/origin.git" for-each-ref)
  run git -C "$R" push origin "${2:-main}"
  [ "$status" -ne 0 ] || { echo "pushed: $output" >&2; return 1; }
  has "$1"
  [ "$before" = "$(git -C "$TMP/origin.git" for-each-ref)" ]
}

@test "commit-msg: refuses a client name or a credential in the message, and passes a clean one" {
  run commit -m "fix the Quorvex Tamblin header"; [ "$status" -ne 0 ]
  has "commit message:1"
  run commit -m "add key" -m "$(fake_key ghp_)"; [ "$status" -ne 0 ]
  has "message:3"; hasnt "aB3aB3"
  run commit -m "fix the header"; [ "$status" -eq 0 ]
}

@test "commit-msg: refuses an author or committer that names a client" {
  run commit --author "Quorvex Tamblin <x@example.com>" -m ok; [ "$status" -ne 0 ]
  run git -C "$R" -c user.email=me@quorvextamblin.com commit -q --allow-empty -m ok; [ "$status" -ne 0 ]
  run commit --author "$(fake_key ghp_) <x@example.com>" -m ok; [ "$status" -ne 0 ]
  has "identity:1"; hasnt "aB3aB3"
}

@test "commit-msg: ignores the diff git shows below the scissors line" {
  printf 'Quorvex Tamblin\n' > "$R/a.txt"; git -C "$R" add a.txt; unchecked -m a
  git -C "$R" rm -q a.txt
  GIT_EDITOR='sed -i.bak 1s/^/remove-a/' run git -C "$R" commit -q -v
  [ "$status" -eq 0 ]
}

@test "commit-msg and pre-push: a scan that can't run refuses" {
  export CKLPH_IDENTIFIER_DENYLIST="$TMP/gone"
  run commit -m ok; [ "$status" -ne 0 ]
  unchecked -m ok
  refused "did not run"
}

@test "pre-push: refuses a name in a message, an author, a path, a file, a branch and a tag" {
  local start; start=$(git -C "$R" rev-parse HEAD)
  back() { git -C "$R" reset -q --hard "$start"; }
  unchecked -m "for Quorvex Tamblin"; refused "names a client"; back
  unchecked --author "Quorvex Tamblin <x@example.com>" -m ok; refused "names a client"; back
  mkdir "$R/quorvex-tamblin"; echo x > "$R/quorvex-tamblin/a"; git -C "$R" add -A; unchecked -m ok; refused "quorvex-tamblin/a"; back
  echo "QuorvexTamblin" > "$R/a"; git -C "$R" add -A; unchecked -m ok; refused "a in commit"; back
  commit -m ok
  git -C "$R" branch quorvex-tamblin; refused "names a client" quorvex-tamblin
  git -C "$R" tag -a v1 -m "for Quorvex Tamblin"; refused "tag refs/tags/v1" v1
}

@test "pre-push: refuses a credential in a message or a file, without printing it" {
  unchecked -m "$(fake_key ghp_)"; refused "a commit's author, committer or message"; hasnt "aB3aB3"
  git -C "$R" reset -q --hard HEAD~1
  unchecked --author "$(fake_key ghp_) <x@example.com>" -m ok; refused "a commit's author"; hasnt "aB3aB3"
  git -C "$R" reset -q --hard HEAD~1
  git -C "$R" branch "$(fake_key ghp_)"; refused "a branch or tag name" "$(fake_key ghp_)"
  fake_key ghp_ > "$R/a b.txt"; git -C "$R" add -A; unchecked -m ok; refused "a b.txt in "; hasnt "aB3aB3"
}

@test "pre-push: a leak that a later commit removes is still refused, on a new branch too" {
  { fake_key ghp_; echo; echo "Quorvex Tamblin"; } > "$R/a.txt"; git -C "$R" add -A; unchecked -m ok
  git -C "$R" rm -q a.txt; unchecked -m "remove it"
  refused "holds a credential"; has "names a client"
  git -C "$R" branch new; refused "holds a credential" new
}

@test "pre-push: a clean push, a deleted branch and an old leak already on the remote pass" {
  commit -m "one"; run git -C "$R" push -q origin main; [ "$status" -eq 0 ]
  echo "Quorvex Tamblin" > "$R/a.txt"; git -C "$R" add -A; unchecked -m ok
  git -C "$R" push -q --no-verify origin main
  git -C "$R" rm -q a.txt; commit -m "remove it"
  run git -C "$R" push -q origin main main:new; [ "$status" -eq 0 ]
  run git -C "$R" push -q origin :new; [ "$status" -eq 0 ]
}

@test "pre-push: works from a linked worktree, and honours the pushed allow list" {
  git -C "$R" worktree add -q "$TMP/wt" -b side
  mkdir "$TMP/wt/ops"; echo "Quorvex Tamblin" > "$TMP/wt/ops/a.md"; git -C "$TMP/wt" add -A
  git -C "$TMP/wt" commit -q --no-verify -m ok
  run git -C "$TMP/wt" push -q origin side; [ "$status" -ne 0 ]
  echo "ops/" > "$TMP/wt/scripts/.identifier-allow"; git -C "$TMP/wt" add -A; git -C "$TMP/wt" commit -qm allow
  run git -C "$TMP/wt" push -q origin side; [ "$status" -eq 0 ]
}
