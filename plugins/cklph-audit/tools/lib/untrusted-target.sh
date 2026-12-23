# untrusted-target.sh: the one rule every wrapper in tools/ follows for the audited tree.
# Sourced, never run. The audited repo is untrusted: no program it ships is executed, and no config
# it ships is loaded, unless the user set CKLPH_AUDIT_TRUST_REPO_TOOLS=1 (the --trust-repo-tools flag).
# shellcheck shell=bash

# True when the user vouched for the audited repo. Never read this from a file in that repo.
repo_tools_trusted() { [ "${CKLPH_AUDIT_TRUST_REPO_TOOLS:-0}" = "1" ]; }

# needs_trust <script> <what stays unchecked>: one line for the reviewer's toolFailures.
needs_trust() {
  echo "$1: NOT CHECKED: $2. It would run programs or config files from the audited repo on this machine, so it is off by default. Not run: needs --trust-repo-tools on the audit (or CKLPH_AUDIT_TRUST_REPO_TOOLS=1), and only for a repo you trust." >&2
}

# guard_target <path in the audited tree>: call it before the first external command.
guard_target() {
  repo_tools_trusted && return 0
  local dir="$1" top entry kept=""
  while [ ! -d "$dir" ]; do
    case "$dir" in */*) dir="${dir%/*}"; dir="${dir:-/}" ;; *) dir=. ;; esac
  done
  dir="$(cd -- "$dir" 2>/dev/null && pwd -P)" || dir="$PWD"
  # The whole checkout is untrusted, not only the unit that is scanned.
  top="$dir"
  while [ "$top" != "/" ] && [ ! -e "$top/.git" ]; do top="${top%/*}"; top="${top:-/}"; done
  [ "$top" = "/" ] && top="$dir"
  # A PATH entry inside the checkout (node_modules/.bin, a venv) or a relative one would run its files.
  local IFS=:
  for entry in $PATH; do
    case "$entry" in /*) ;; *) continue ;; esac
    case "$(cd -- "$entry" 2>/dev/null && pwd -P)/" in "$top"/*) [ "$top" = "/" ] || continue ;; esac
    kept="${kept:+$kept:}$entry"
  done
  PATH="$kept"
  # .git/config can name programs that git starts by itself. These settings outrank it.
  local n="${GIT_CONFIG_COUNT:-0}"
  export "GIT_CONFIG_KEY_$n=core.fsmonitor" "GIT_CONFIG_VALUE_$n=false"
  export "GIT_CONFIG_KEY_$((n + 1))=log.showSignature" "GIT_CONFIG_VALUE_$((n + 1))=false"
  export "GIT_CONFIG_KEY_$((n + 2))=core.hooksPath" "GIT_CONFIG_VALUE_$((n + 2))=/dev/null"
  export GIT_CONFIG_COUNT=$((n + 3))
}

# enter_own_dir <work dir>: scanners look for their config in the working directory, so give them an
# empty one. Pass them absolute paths from here on.
enter_own_dir() { mkdir -p "$1/cwd" && cd -- "$1/cwd"; }

# note_ignore_file <script> <scanner> <file name> <target>: for a file the scanner always obeys and
# has no switch to skip.
note_ignore_file() {
  [ -f "$4/$3" ] || return 0
  echo "$1: $2 obeys the audited repo's own $3, so whatever it lists was NOT checked. Read $4/$3 before you call this surface clean." >&2
}
