#!/bin/bash
# safe-git.sh: read-only git on the audited repo. A hostile .git/config or .gitattributes can make
# plain `git log`, `git show` or `git worktree add` run a program; this wrapper takes each of those
# away first. Use it for every git command on the audited repo.
# Only options on the lists below are accepted, spelled in full. Everything else is refused, because git
# has options that start a program, write a file or read one outside the repo.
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

# git takes its work tree and its object store from files the repo controls. Either could point at
# another folder of this user, whose files would then be printed.
SRC="$(cd -- "$REPO" && pwd -P)" || refuse "cannot enter $REPO"
TOP="$SRC"
while [ ! -e "$TOP/.git" ] && [ "$TOP" != "" ]; do TOP="${TOP%/*}"; done
[ -n "$TOP" ] || refuse "$REPO is not in a git checkout"
[ "$(git -C "$SRC" rev-parse --show-toplevel 2>/dev/null)" = "$TOP" ] || refuse "git did not start, or the repo's git config puts the work tree somewhere other than $TOP"
GITDIR="$(git -C "$SRC" rev-parse --absolute-git-dir)" && GITDIR="$(cd -- "$GITDIR" && pwd -P)" || refuse "no git directory for $REPO"
case "$GITDIR/" in
  "$CKLPH_TOP"/*)
     COMMON="$(cd -- "$SRC" && cd -- "$(git rev-parse --git-common-dir)" && pwd -P)" || refuse "no git directory for $REPO"
     case "$COMMON/" in "$CKLPH_TOP"/*) ;; *) refuse "the git directory borrows from $COMMON, outside the checkout" ;; esac ;;
  *) # A linked worktree lives elsewhere, and its git directory names this checkout in return.
     [ -f "$GITDIR/gitdir" ] && [ "$(cat "$GITDIR/gitdir")" = "$TOP/.git" ] || refuse "$TOP/.git points at $GITDIR, outside the checkout" ;;
esac

# A folder that git tracks but that is a symlink on disk leads the commands that read the work tree away.
refuse_linked_folders() {
  local f d last=""
  while IFS= read -r -d '' f; do
    case "$f" in */*) d="${f%/*}" ;; *) continue ;; esac
    [ "$d" != "$last" ] || continue
    last="$d"
    while :; do
      [ ! -L "$TOP/$d" ] || refuse "$d is a folder in git but a symlink on disk"
      case "$d" in */*) d="${d%/*}" ;; *) break ;; esac
    done
  done < <(git -C "$TOP" ls-files -z)
}

# blame prints a line of this file when it is not a commit, and no option takes the setting away.
refuse_outside_revs_file() {
  local scope file dir
  while IFS=$'\t' read -r scope file; do
    case "$scope:$file" in global:*|system:*|*:) continue ;; *:/*) ;; *) file="$TOP/$file" ;; esac
    dir="$(cd -- "${file%/*}" 2>/dev/null && pwd -P)"
    case "$dir/" in "$TOP"/*) [ -L "$file" ] || continue ;; esac
    refuse "the repo's git config sets blame.ignoreRevsFile to $file, outside the checkout"
  done < <(git -C "$SRC" config --show-scope --type=path --get-all blame.ignoreRevsFile 2>/dev/null)
}

if [ "$CMD" = export ]; then
  DEST="${1:-}"
  [ -n "$DEST" ] || refuse "export needs a directory"
  [ ! -e "$DEST" ] || refuse "$DEST already exists"
  refuse_linked_folders
  mkdir -p -- "$DEST/a" "$DEST/b" || refuse "cannot create $DEST"
  DEST="$(cd -- "$DEST" && pwd)"
  cd -- "$TOP" || refuse "cannot enter $TOP"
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

# allowed <option>: is it on the list of this command? Each list holds plain words and `name=` prefixes;
# short options that take a glued value are matched below.
allowed() {
  local opt="$1" word
  case "$CMD" in
    log|show|diff|diff-tree|rev-list|shortlog)
      case "$opt" in
        -[0-9]*|-n[0-9]*|-U[0-9]*|-M[0-9]*|-C[0-9]*) case "${opt#-?}" in *[!0-9%]*) return 1 ;; esac; return 0 ;;
        -S?*|-G?*|-L?*) return 0 ;;
      esac
      if [ "$CMD" = shortlog ]; then case "${opt#-}" in ''|*[!sne]*) ;; *) return 0 ;; esac; fi ;;
    grep)
      case "$opt" in
        -e?*) return 0 ;;
        -[ABCm][0-9]*) case "${opt#-?}" in *[!0-9]*) return 1 ;; esac; return 0 ;;
        --*) ;;
        -?*) case "${opt#-}" in *[!nilLcwvEFPGHhoaIqrzpWeABCm]*) return 1 ;; *) return 0 ;; esac ;;
      esac ;;
    blame) case "$opt" in -L?*) return 0 ;; esac ;;
  esac
  for word in $OPTIONS; do
    case "$word" in *=) [ "${opt#"$word"}" = "$opt" ] || return 0 ;; *) [ "$opt" != "$word" ] || return 0 ;; esac
  done
  return 1
}

COMMITS="-n -i -E -F -P --all --branches --tags --remotes --since --since= --after --after= --until --until= --before --before= --author --author= --committer= --grep --grep= --all-match --invert-grep --max-count= --skip= --first-parent --merges --no-merges --reverse --full-history --topo-order --date-order --follow --count --objects --left-right --cherry-pick --no-walk --boundary"
DIFFS="-p -u -s -S -G -L -M -C -w -b -z -r -t -m -c -a -R -W --patch --no-patch --raw --stat --stat= --numstat --shortstat --summary --name-only --name-status --diff-filter= --unified= --find-renames --find-renames= --find-copies --no-renames --pickaxe-regex --pickaxe-all --word-diff --word-diff= --function-context --ignore-all-space --ignore-space-change --ignore-blank-lines --text --binary --full-index --minimal --patience --histogram --diff-algorithm= --cc --root --no-commit-id --relative --exit-code --quiet --no-ext-diff --no-textconv"
SHOWN="--oneline --pretty --pretty= --format= --abbrev-commit --no-abbrev-commit --abbrev= --date= --decorate --decorate= --no-decorate --graph --color=never --no-color --no-notes"
SAFE=()
case "$CMD" in
  log|show) OPTIONS="$COMMITS $DIFFS $SHOWN"; SAFE=(--no-ext-diff --no-textconv --submodule=short) ;;
  diff|diff-tree) OPTIONS="$DIFFS $SHOWN --cached --staged --merge-base"; SAFE=(--no-ext-diff --no-textconv --submodule=short --ignore-submodules=all) ;;
  blame) OPTIONS="-L -w -M -C -e -s -l -t -f -n -p -c --porcelain --line-porcelain --root --date= --since= --abbrev= --show-name --show-number --show-email"; SAFE=(--no-textconv); refuse_outside_revs_file ;;
  grep) OPTIONS="--cached --untracked --and --or --not --all-match --heading --break --count --line-number --column --ignore-case --word-regexp --invert-match --files-with-matches --files-without-match --name-only --only-matching --extended-regexp --fixed-strings --perl-regexp --basic-regexp --full-name --text --max-depth= --max-count= --context= --after-context= --before-context= --show-function --function-context --quiet --no-color --color=never"; SAFE=(--no-textconv) ;;
  shortlog) OPTIONS="$COMMITS --summary --numbered --email"; 
    # With no revision it reads a log from stdin instead of the repo.
    case "$*" in ''|-*) case " $* " in *" "[!-]*) ;; *) set -- HEAD "$@" ;; esac ;; esac ;;
  ls-files) OPTIONS="-z -c -o -s -d -m -t -u -v --cached --others --ignored --stage --deleted --modified --unmerged --exclude-standard --directory --full-name --error-unmatch --abbrev= --deduplicate --eol" ;;
  ls-tree) OPTIONS="-r -t -d -l -z --name-only --name-status --object-only --long --full-name --full-tree --format= --abbrev=" ;;
  cat-file) OPTIONS="-p -t -s -e" ;;
  rev-parse) OPTIONS="-q --quiet --verify --short --short= --abbrev-ref --show-toplevel --show-prefix --git-dir --absolute-git-dir --is-inside-work-tree --is-shallow-repository --symbolic-full-name --all --branches --tags" ;;
  rev-list) OPTIONS="$COMMITS $SHOWN" ;;
  *) refuse "'$CMD' is not one of the read-only commands in the usage line" ;;
esac
# A "--" can be the value of the option before it, so words after it are held to the same list.
for arg in "$@"; do
  case "$arg" in
    --) ;;
    -*) allowed "$arg" || refuse "$arg is not on the list of safe options for $CMD. For a path that starts with a dash write ./$arg" ;;
  esac
  # With a path outside the checkout, diff stops reading the repo and compares any two files.
  if [ "$CMD" = diff ]; then
    case "$arg" in
      "$TOP"/*/../*|"$TOP"/../*) refuse "$arg leads outside the checkout" ;;
      "$TOP"/*) ;;
      /*|../*|*/../*|..|*/..) refuse "$arg may lead outside the checkout" ;;
    esac
  fi
done
case "$CMD" in diff|blame|grep) refuse_linked_folders ;; esac
exec git --no-pager -C "$REPO" "$CMD" ${SAFE[@]+"${SAFE[@]}"} "$@"
