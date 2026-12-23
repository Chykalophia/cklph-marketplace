#!/usr/bin/env bash
# Fail when a tracked file, a commit message or a push holds something shaped like a live credential.
# Needs only git.
#
#   bash scripts/scan-credentials.sh            scan every tracked file in the working tree
#   bash scripts/scan-credentials.sh --staged   scan the index: what the next commit holds
#   bash scripts/scan-credentials.sh --message FILE   scan a commit message, its author and committer
#   bash scripts/scan-credentials.sh --push REMOTE    scan the names, identities, messages and files of every
#                                                     commit REMOTE does not have yet. Reads git's pre-push lines on stdin
#   bash scripts/scan-credentials.sh --help
#
# Prints file:line only, because printing the match would copy the secret into a CI log.
# Exit 0 clean, 1 a hit, 2 the scan could not run. It knows the key formats below, not every secret:
# GitHub secret scanning with push protection is the wider net. A database URL counts when it holds a
# password, unless the host is local or an example, or the password is a placeholder.
# The same file is in both cklph marketplaces: change both.
set -uo pipefail
case "${1:-}" in
  -h|--help) awk 'NR > 1 && !/^#/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0"; exit 0 ;;
  ""|--staged) ;;
  --message|--push) [ -n "${2:-}" ] || { echo "scan-credentials: $1 needs a value" >&2; exit 2; } ;;
  *) echo "scan-credentials: unknown argument: $1" >&2; exit 2 ;;
esac

# PostHog phc_ project keys are public by design, so they are not matched.
RE='sk-ant-[A-Za-z0-9_-]{20,}|sk-(proj|svcacct|admin)-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{40,}'
RE="$RE|[sr]k_(live|test)_[A-Za-z0-9]{16,}|whsec_[A-Za-z0-9+/=]{24,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}"
RE="$RE|xox[abeprs]-[A-Za-z0-9-]{10,}|xapp-[0-9]-[A-Za-z0-9-]{20,}|hooks\.slack\.com/(services|workflows)/T[A-Za-z0-9]{6,}/[A-Za-z0-9/]{20,}"
RE="$RE|A[KS]IA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|GOCSPX-[A-Za-z0-9_-]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----"
RE="$RE|sbp_[a-f0-9]{40}|sb_secret_[A-Za-z0-9_-]{20,}|glpat-[A-Za-z0-9_-]{20,}|npm_[A-Za-z0-9]{36}|SG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{30,}"
# A Supabase service-role key is a JWT whose payload says so. These are the three ways base64 can spell
# `service_role`, depending on where it falls. An anon key is public by design.
RE="$RE|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]*(c2VydmljZV9yb2xl|NlcnZpY2Vfcm9sZ|zZXJ2aWNlX3JvbG)[A-Za-z0-9_-]*\.[A-Za-z0-9_-]{20,}"
RE="$RE|(postgres(ql)?|mysql|mariadb|mongodb(\+srv)?|rediss?|amqps?)(\+[a-z0-9]+)?://[^][:space:]:/@\"'\`<>]*:[^][:space:]/@\"'\`<>]+@[A-Za-z0-9._-]+"
# Values that are safe in a test or an example: AWS's own documentation key, and database URLs that
# point nowhere or carry no real password ($VAR, {var}, %s, <…>, [YOUR-PASSWORD], xxxx, ****).
LOCAL='localhost|127\.0\.0\.1|0\.0\.0\.0|host\.docker\.internal|db|postgres|mysql|redis|mongo|database|host|hostname|HOST|([a-z0-9.-]+\.)?example\.(com|org|net)|[a-z0-9.-]+\.(local|test|invalid|example)'
FAKE='password|PASSWORD|passwd|pass|PASS|pw|pwd|secret|changeme|YOUR[A-Z_-]*|your[a-z_-]*|x{3,}|X{3,}|\*+|\.{3}|…|%[sv]|\$.*|\{.*|#\{.*'
SAFE=":AKIAIOSFODNN7EXAMPLE\$|://[^:/@]*:[^/@]*@($LOCAL)\$|://[^:/@]*:($FAKE)@[^@]*\$"

stop() { echo "scan-credentials: FAILED: $1, so this was not checked" >&2; exit 2; }
top=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "scan-credentials: not a git checkout" >&2; exit 2; }
hits=""
# keep WHAT: add the file:line of each unsafe `file:line:match` on stdin to the hits.
keep() {
  local out; out=$(grep -vE -e "$SAFE" | cut -d: -f1,2 | sort -u)
  [ -z "$out" ] || hits="${hits}Possible credentials in $1:"$'\n'"$out"$'\n'
}
# text NAME WHAT: scan the text on stdin, called NAME in the output.
text() {
  local out rc
  out=$(grep -naoE -e "$RE"); rc=$?
  [ $rc -le 1 ] || stop "grep exited $rc on $2"
  [ -z "$out" ] || keep "$2" < <(while IFS= read -r out; do printf '%s:%s\n' "$1" "$out"; done <<< "$out")
}
# Files a commit adds or changes are scanned by blob, so a key that a later commit removes is still found.
push() {
  local zero='^0+$' _ref oid ref old commits list out rc rec sha="" path blob seen=" "
  while read -r _ref oid ref old; do
    [ -n "$old" ] || stop "a pre-push line was not understood"
    [[ $oid =~ $zero ]] && continue   # deletes the remote ref
    text "a pushed name" "a branch or tag name" <<< "$ref"
    if [ "$(git cat-file -t "$oid")" = tag ]; then
      out=$(git cat-file tag "$oid") || stop "git cat-file failed"
      text "$ref" "a tag message (tag:line)" <<< "$out"
    fi
    # A remote id that this clone does not hold can't be left out, so more is scanned.
    if [[ $old =~ $zero ]] || ! git cat-file -e "$old" 2>/dev/null; then old=""; fi
    commits=$(git rev-list "$oid" --not --remotes="$1" ${old:+"$old"}) || stop "git rev-list failed"
    [ -n "$commits" ] || continue
    while IFS= read -r sha; do
      out=$(git show -s --format='%an <%ae>%n%cn <%ce>%n%B' "$sha") || stop "git show failed"
      text "${sha:0:12}" "a commit's author, committer or message (commit:line)" <<< "$out"
    done <<< "$commits"
    list=$(mktemp) || stop "mktemp failed"
    git diff-tree --stdin -r -m --root --no-renames --raw -z <<< "$commits" > "$list" || { rm -f "$list"; stop "git diff-tree failed"; }
    while IFS= read -r -d '' rec; do
      case "$rec" in :*) IFS= read -r -d '' path ;; *) sha="${rec:0:12}"; continue ;; esac
      read -r _ rec _ blob _ <<< "$rec"
      case "$rec" in 000000|160000) continue ;; esac   # deleted, or a submodule
      case "$seen" in *" $blob "*) continue ;; esac
      seen="$seen$blob "
      out=$(git grep -naohE --no-color -e "$RE" "$blob"); rc=$?
      [ $rc -le 1 ] || { rm -f "$list"; stop "git grep exited $rc on $path"; }
      [ -z "$out" ] || keep "a pushed file (file in commit:line)" < <(while IFS= read -r rec; do printf '%s in %s:%s\n' "$path" "$sha" "$rec"; done <<< "$out")
    done < "$list"
    rm -f "$list"
  done
}
case "${1:-}" in
  --message)
    [ -r "$2" ] || stop "$2 is not readable"
    text message "the commit message (message:line)" < "$2"
    ident=$(git var GIT_AUTHOR_IDENT && git var GIT_COMMITTER_IDENT) || stop "git var failed"
    text identity "the author or committer (identity:line)" <<< "$ident" ;;
  --push) push "$2" ;;
  *)
    args=(-naoE --no-color)
    [ "${1:-}" = --staged ] && args+=(--cached)
    found=$(git -C "$top" grep "${args[@]}" -e "$RE"); rc=$?
    [ $rc -le 1 ] || stop "git grep exited $rc"
    keep "tracked files (file:line)" < <(printf '%s\n' "$found") ;;
esac
[ -z "$hits" ] && exit 0
printf '%s' "$hits"
exit 1
