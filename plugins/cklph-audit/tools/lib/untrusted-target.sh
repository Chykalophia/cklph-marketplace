# untrusted-target.sh: the one rule every wrapper in tools/ follows for the audited tree.
# Sourced, never run. The audited repo is untrusted: no program it ships is executed, and no config
# it ships is loaded, unless the caller passes --trust-repo-tools as the wrapper's first argument.
# shellcheck shell=bash

# Only an argument can vouch for the repo. An environment variable could come from the "env" block of
# the audited repo's own .claude/settings.json.
unset CDPATH
# These send git to another repository, whatever folder it is started in. git sets them for its hooks,
# so a shell can hold them by accident.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE
CKLPH_GIT_AWAY=
CKLPH_TRUSTED=0
if [ "${1:-}" = "--trust-repo-tools" ]; then CKLPH_TRUSTED=1; shift; fi
CKLPH_LIB="$(cd -- "${BASH_SOURCE[0]%/*}" && pwd)"
CKLPH_TARGET=.
CKLPH_TOP=.

repo_tools_trusted() { [ "$CKLPH_TRUSTED" = "1" ]; }

# needs_trust <script> <what stays unchecked>: one line for the reviewer's toolFailures.
needs_trust() {
  echo "$1: NOT CHECKED: $2. It would run programs or config files from the audited repo on this machine, so it is off by default. Not run: needs --trust-repo-tools on the audit, and only for a repo you trust." >&2
}

# git_config <key> <value>: a setting for every git this process starts, scanners' own calls included.
# It outranks .git/config.
git_config() {
  local n="${GIT_CONFIG_COUNT:-0}"
  export "GIT_CONFIG_KEY_$n=$1" "GIT_CONFIG_VALUE_$n=$2"
  export GIT_CONFIG_COUNT=$((n + 1))
}

# git_leads_away <dir>: prints why git started in <dir> would read a repository or a work tree other than
# the checkout around it. Both come from files the repo controls, and either could be another folder of
# this user. Prints nothing when git stays inside, or when <dir> is in no repository.
git_leads_away() {
  local top="$1" inside gitdir common back
  gitdir="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  while [ ! -e "$top/.git" ] && [ "$top" != "" ]; do top="${top%/*}"; done
  [ -n "$top" ] || { echo "$1 is not in a git checkout"; return 0; }
  [ "$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" -ef "$top" ] || { echo "the repo's git config puts the work tree somewhere other than $top"; return 0; }
  gitdir="$(cd -- "$gitdir" 2>/dev/null && pwd -P)" || { echo "the git directory of $top cannot be read"; return 0; }
  # A home directory kept in git holds the target without being part of CKLPH_TOP.
  inside="${CKLPH_TOP%/}"
  case "$top/" in "$inside"/*) ;; *) inside="$top" ;; esac
  case "$gitdir/" in
    "$inside"/*)
      common="$(cd -- "$1" && cd -- "$(git rev-parse --git-common-dir)" && pwd -P)" || { echo "the git directory of $top cannot be read"; return 0; }
      case "$common/" in "$inside"/*) ;; *) echo "the git directory borrows from $common, outside the checkout" ;; esac ;;
    *) # A linked worktree lives elsewhere, and its git directory names this checkout in return.
      back="$(cat "$gitdir/gitdir" 2>/dev/null)"
      case "$back" in ''|/*) ;; *) back="$gitdir/$back" ;; esac
      [ -n "$back" ] && [ "$(cd -- "${back%/*}" 2>/dev/null && pwd -P)/${back##*/}" = "$top/.git" ] || echo "$top/.git points at $gitdir, outside the checkout" ;;
  esac
}

# .git/config can name programs that git starts by itself. guard_git <dir> takes each of them away.
guard_git() {
  local version major minor key value n i size=0
  local set_key=() set_value=()
  # Reading an object that is missing on purpose would fetch it, through a command the config names.
  export GIT_ALLOW_PROTOCOL=none GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0 GIT_PAGER=cat
  command -v git >/dev/null 2>&1 || return 0
  version="$(git --version 2>/dev/null)"; version="${version#git version }"
  major="${version%%.*}"; minor="${version#*.}"; minor="${minor%%.*}"
  case "$major$minor" in ''|*[!0-9]*) major=0; minor=0 ;; esac
  if [ "$major" -lt 2 ] || { [ "$major" -eq 2 ] && [ "$minor" -lt 31 ]; }; then
    # Older git ignores GIT_CONFIG_COUNT, so nothing here would hold.
    echo "${0##*/}: NOT CHECKED: anything that reads git history or the git index. git ${version:-of unknown version} cannot be told to ignore programs named in the repo's .git/config; install git 2.31 or newer." >&2
    export GIT_DIR=/nonexistent/cklph-audit-git-too-old
    return 0
  fi
  git_config core.fsmonitor false
  git_config core.hooksPath /dev/null
  git_config log.showSignature false
  git_config diff.ignoreSubmodules all
  for key in gpg.program gpg.openpgp.program gpg.x509.program gpg.ssh.program; do git_config "$key" false; done
  # The repo picks the names of its filters and drivers, so ask git which exist. Listing runs nothing.
  while IFS= read -r -d '' key; do
    case "$key" in
      filter.*.clean|filter.*.smudge|filter.*.process) value="" ;;
      diff.*.textconv) value='cat' ;;
      filter.*.required|diff.external|diff.*.command|merge.*.driver) value=false ;;
      *) continue ;;
    esac
    n=${#set_key[@]}; size=$((size + ${#key}))
    # Every name goes into the environment. Past the system's limit for that, no command starts at all.
    if [ "$n" -ge 200 ] || [ "$size" -gt 32768 ]; then
      echo "${0##*/}: NOT CHECKED: anything that reads git history or the git index. The repo's .git/config names too many or too long filters and drivers to turn each one off." >&2
      export GIT_DIR=/nonexistent/cklph-audit-git-config-too-big
      return 0
    fi
    set_key[n]="$key"; set_value[n]="$value"
  done < <(git -C "$1" config -z --name-only --get-regexp '^(filter|diff|merge)\.' 2>/dev/null)
  for ((i = 0; i < ${#set_key[@]}; i++)); do git_config "${set_key[i]}" "${set_value[i]}"; done
  CKLPH_GIT_AWAY="$(git_leads_away "$1")"
  [ -n "$CKLPH_GIT_AWAY" ] || return 0
  echo "${0##*/}: NOT CHECKED: anything that reads git history or the git index: $CKLPH_GIT_AWAY." >&2
  export GIT_DIR=/nonexistent/cklph-audit-git-dir-outside
}

# guard_target <path in the audited tree>: call it before the first external command.
guard_target() {
  local dir="$1" top="" probe home entry kept=""
  while [ ! -d "$dir" ]; do
    case "$dir" in */*) dir="${dir%/*}"; dir="${dir:-/}" ;; *) dir=. ;; esac
  done
  dir="$(cd -- "$dir" 2>/dev/null && pwd -P)" || dir="$PWD"
  CKLPH_TARGET="$dir"
  # The whole checkout is untrusted, not only the unit that is scanned, and a submodule has a .git of
  # its own, so the outermost one counts. A home directory kept in git is not part of the checkout.
  home="$(cd -- "${HOME:-/}" 2>/dev/null && pwd -P)" || home=/
  probe="$dir"
  while [ "$probe" != "/" ] && [ "$probe" != "$home" ]; do
    [ -e "$probe/.git" ] && top="$probe"
    probe="${probe%/*}"; probe="${probe:-/}"
  done
  CKLPH_TOP="${top:-$dir}"
  repo_tools_trusted && return 0
  # A PATH entry inside the checkout (node_modules/.bin, a venv) or a relative one would run its files.
  local IFS=:
  for entry in $PATH; do
    case "$entry" in /*) ;; *) continue ;; esac
    # An entry that passes through the checkout is the repo's choice, even when a link there leads out.
    probe="$entry"
    while [ -n "$probe" ]; do [ "$CKLPH_TOP" != "/" ] && [ "$probe" -ef "$CKLPH_TOP" ] && continue 2; probe="${probe%/*}"; done
    probe="$(cd -- "$entry" 2>/dev/null && pwd -P)"
    case "$probe/" in "$CKLPH_TOP"/*) [ "$CKLPH_TOP" = "/" ] || continue ;; esac
    case "$probe" in */node_modules/.bin) case "$dir/" in "${probe%/node_modules/.bin}"/*) continue ;; esac ;; esac
    kept="${kept:+$kept:}$entry"
  done
  PATH="$kept"
  unset IFS
  # Each of these makes an interpreter load a file, and a relative path is read from the target.
  unset NODE_OPTIONS NODE_PATH BASH_ENV ENV PYTHONPATH PYTHONSTARTUP
  guard_git "$dir"
}

# enter_own_dir <work dir>: scanners look for their config in the working directory, so give them an
# empty one. Pass them absolute paths from here on.
enter_own_dir() { absolute_env_paths; mkdir -p "$1/cwd" && cd -- "$1/cwd"; }

# absolute_env_paths: a relative path in these settings of the user counts from the folder the wrapper was
# started in, so call it before leaving that folder.
absolute_env_paths() {
  local name
  for name in GITLEAKS_CONFIG TRIVY_CACHE_DIR GRYPE_DB_CACHE_DIR; do
    case "${!name:-}" in ''|/*) ;; *) export "$name=$PWD/${!name}" ;; esac
  done
}

# positive_env <script> <variable> <default>: the variable as a whole number above zero. A cap of zero
# would print no findings, which reads as clean.
positive_env() {
  local value="${!2:-$3}"
  case "$value" in *[!0-9]*) ;; *) if [ "$value" -gt 0 ] 2>/dev/null; then echo "$value"; return; fi ;; esac
  echo "$1: $2='$value' is not a positive whole number, using $3." >&2
  echo "$3"
}

# from_container <url>: the same URL as a container reaches it. Only an exact loopback host changes:
# localhost.example.com is somebody else's machine.
from_container() {
  local url="$1" scheme rest host
  case "$url" in *://*) ;; *) printf '%s' "$url"; return ;; esac
  scheme="${url%%://*}"; rest="${url#*://}"
  for host in localhost 127.0.0.1 '[::1]'; do
    case "$rest" in
      "$host"|"$host"[:/?#]*) printf '%s://host.docker.internal%s' "$scheme" "${rest#"$host"}"; return ;;
    esac
  done
  printf '%s' "$url"
}

# redact_out [max]: every finding passes through it on the way out. It hides secrets, then cuts quoted
# code to max characters, so a secret is never cut to a length the patterns miss.
redact_out() {
  if command -v node >/dev/null 2>&1; then
    node "$CKLPH_LIB/redact.mjs" filter "$CKLPH_TARGET" "${1:-}"
  else
    sed -E 's/"(snippet|excerpt|signal|evidence|fragment|stdout|token)":"([^"\\]|\\.)*"/"\1":"[HIDDEN: node is not installed, so secrets cannot be redacted]"/g'
  fi
}

# error_text: the start of a scanner's error output (stdin), for a message. It can quote the audited code.
error_text() {
  local text='[HIDDEN: node is not installed, so secrets cannot be redacted]'
  if command -v node >/dev/null 2>&1; then text="$(tr -d '\000' | node "$CKLPH_LIB/redact.mjs" filter "$CKLPH_TARGET")"; fi
  printf '%.300s' "$text"
}

# note_ignore_file <script> <scanner> <file name> [dir]: for a file the scanner obeys and that no switch
# turns off. Looks in the whole checkout, or only at the top of dir.
note_ignore_file() {
  local f
  if [ -n "${4:-}" ] && [ ! -f "$4/$3" ]; then return 0; fi
  while IFS= read -r -d '' f; do
    echo "$1: $2 obeys the audited repo's own $3, so whatever it lists was NOT checked. Read $f before you call this surface clean." >&2
  done < <(find "${4:-$CKLPH_TOP}" ${4:+-maxdepth 1} -name .git -prune -o -name node_modules -prune -o -name "$3" -type f -print0 2>/dev/null)
}

# note_git_hidden <script> <scanner>: for a scanner that takes its file list from git. An exclude file
# inside .git, or one that .git/config names, hides an untracked file from that list, and no diff shows it.
note_git_hidden() {
  local list hidden scope
  repo_tools_trusted && return 0
  # The user's own global excludes are their choice. Any other scope is a file the repo can ship.
  scope="$(git -C "$CKLPH_TARGET" config --show-scope --type=path core.excludesFile 2>/dev/null)"
  case "$scope" in global*|system*) scope="" ;; *) scope="${scope#*$'\t'}" ;; esac
  for list in "$(git -C "$CKLPH_TARGET" rev-parse --git-path info/exclude 2>/dev/null)" "$scope"; do
    [ -n "$list" ] || continue
    hidden="$(cd -- "$CKLPH_TARGET" && [ -f "$list" ] && git ls-files --others --ignored --exclude-from="$list" 2>/dev/null | grep -v -e '^node_modules/' -e '/node_modules/')"
    [ -z "$hidden" ] || echo "$1: NOT CHECKED: $(printf '%s\n' "$hidden" | wc -l | tr -d ' ') untracked file(s) that $list hides from $2, for example ${hidden%%$'\n'*}. Read them before you call this surface clean." >&2
  done
}

# note_inline_ignores <script> <scanner> <extended regex>: for skip comments the scanner obeys.
note_inline_ignores() {
  grep -rIqE --exclude-dir=.git --exclude-dir=node_modules -e "$3" "$CKLPH_TARGET" 2>/dev/null || return 0
  echo "$1: $2 obeys skip comments in the audited files ($3), and at least one is there, so those checks were NOT made. Search for them before you call this surface clean." >&2
}
