#!/bin/bash
# safe-git.sh: read-only git on the audited repo. A hostile .git/config or .gitattributes can make
# plain `git log`, `git show` or `git worktree add` run a program; this wrapper takes each of those
# away first. Use it for every git command on the audited repo.
# Usage: safe-git.sh <repo> <log|show|blame|diff|diff-tree|ls-files|ls-tree|cat-file|rev-parse|rev-list|grep|shortlog> [args...]
#        safe-git.sh <repo> export <new dir>
#   export: copies the tracked files twice, as <new dir>/a and <new dir>/b, with no git, hooks, filters
#   or symlinks. Edit b, then `cd <new dir> && diff -ruN a b` is the patch.
# Exits with git's own status, or 2 when the command is refused.
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || exit 2
refuse() { echo "safe-git.sh: refused: $1. Nothing was run." >&2; exit 2; }

REPO="${1:-}"
CMD="${2:-}"
[ -n "$REPO" ] && [ -d "$REPO" ] || refuse "no such repo directory: ${REPO:-(none given)}"
[ -n "$CMD" ] || refuse "no git command given"
shift 2
# Trust in the repo's toolchain is no reason to let its git config start programs.
# shellcheck disable=SC2034  # read by the library
CKLPH_TRUSTED=0
guard_target "$REPO"

if [ "$CMD" = export ]; then
  DEST="${1:-}"
  [ -n "$DEST" ] || refuse "export needs a directory"
  [ ! -e "$DEST" ] || refuse "$DEST already exists"
  mkdir -p -- "$DEST/a" "$DEST/b" || refuse "cannot create $DEST"
  DEST="$(cd -- "$DEST" && pwd)"
  cd -- "$REPO" && cd -- "$(git rev-parse --show-toplevel)" || refuse "$REPO is not a git work tree"
  git ls-files -z > "$DEST/tracked" || { echo "safe-git.sh: git ls-files failed, nothing exported." >&2; exit 1; }
  while IFS= read -r -d '' f; do
    if [ -f "$f" ] && [ ! -L "$f" ]; then printf './%s\0' "$f"; else echo "safe-git.sh: not exported (missing, a symlink or a submodule): $f" >&2; fi
  done < "$DEST/tracked" > "$DEST/list"
  for side in a b; do
    tar -cf - --null -T "$DEST/list" | tar -xf - -C "$DEST/$side" || { echo "safe-git.sh: the copy into $DEST/$side failed, do not use it." >&2; exit 1; }
  done
  rm -f -- "$DEST/tracked" "$DEST/list"
  exit 0
fi

for arg in "$@"; do
  # Git accepts any unambiguous start of a long option.
  case "$arg" in
    --) break ;;
    --textc*|--ext*|--filters*|--outp*|--open*|--alt*|--rem*|--show-sig*|-O*) refuse "$arg can run a program or write a file" ;;
    --subm*|--ignore-s*|--rec*) refuse "$arg can start git in a submodule, which has a config of its own" ;;
  esac
done
SAFE=()
case "$CMD" in
  log|show) SAFE=(--no-ext-diff --no-textconv --submodule=short) ;;
  diff|diff-tree) SAFE=(--no-ext-diff --no-textconv --submodule=short --ignore-submodules=all) ;;
  blame|grep) SAFE=(--no-textconv) ;;
  shortlog) [ "$#" -gt 0 ] || set -- HEAD ;; # with no revision it waits for a log on stdin
  ls-files|ls-tree|cat-file|rev-parse|rev-list) ;;
  *) refuse "'$CMD' is not one of the read-only commands in the usage line" ;;
esac
exec git --no-pager -C "$REPO" "$CMD" ${SAFE[@]+"${SAFE[@]}"} "$@"
