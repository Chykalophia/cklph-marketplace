#!/bin/bash
# variant-sweep.sh — deterministic sibling-recall for the Variant phase (T1.1, Project Zero
# variant analysis). Given a confirmed bug's snippet (or a literal pattern) + a root, extract
# the distinctive tokens and grep the repo for co-occurring SIBLING sites the reviewer should
# judge — the same mistake elsewhere. Recall only; the reviewer decides which are real.
# Usage: variant-sweep.sh <root> <pattern-or-file>
#   <pattern-or-file>: a path to a file whose contents are the seed, else a literal snippet.
# Emits ONE JSON array on stdout: [{"file":…,"line":…,"excerpt":…}]
# At most VARIANT_SWEEP_MAX sites (default 300); a cut is reported on stderr.
# No tokens / missing root / no matches → [], and stderr says when nothing was scanned. Exits 0 ALWAYS. Deps: bash + POSIX utils.
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "variant-sweep.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
guard_target "${1:-.}"

ROOT="${1:-.}"
SEED="${2:-}"

if [ ! -e "$ROOT" ]; then echo "variant-sweep.sh: root not found: $ROOT, nothing scanned." >&2; printf '[]\n'; exit 0; fi
if [ -z "$SEED" ]; then echo "variant-sweep.sh: no seed pattern given, nothing scanned." >&2; printf '[]\n'; exit 0; fi
MAX="${VARIANT_SWEEP_MAX:-300}"
case "$MAX" in ''|*[!0-9]*|0) echo "variant-sweep.sh: VARIANT_SWEEP_MAX='$MAX' is not a positive whole number, using 300." >&2; MAX=300 ;; esac

SEEDFILE=""
if [ -f "$SEED" ]; then SEEDFILE="$SEED"; SEEDTEXT="$(cat "$SEED" 2>/dev/null || true)"; else SEEDTEXT="$SEED"; fi
# canonical absolute path (best-effort; falls back to the raw path if it can't resolve).
canon() { ( cd "$(dirname "$1")" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")" ) 2>/dev/null || printf '%s\n' "$1"; }

SEEDBASE=""; SEEDCANON=""
if [ -n "$SEEDFILE" ]; then SEEDBASE="$(basename "$SEEDFILE")"; SEEDCANON="$(canon "$SEEDFILE")"; fi

# strip comments so a comment banner can't drown the seed's distinctive CODE tokens (fall back
# to the raw seed if stripping leaves nothing — e.g. a bare literal pattern has no comments).
SEEDCODE="$(printf '%s\n' "$SEEDTEXT" | sed -e 's://.*::' -e 's:/\*.*\*/::g' -e 's/^[[:space:]]*#.*//')"
grep -qE '[A-Za-z_]' <<<"$SEEDCODE" || SEEDCODE="$SEEDTEXT"

# distinctive tokens: identifiers >= 4 chars, minus language/generic stopwords, unique, cap 6.
STOP="const|let|var|function|return|await|async|import|export|from|this|true|false|null|undefined|string|number|boolean|void|type|interface|class|public|private|protected|static|extends|implements|value|data|result|error|props|state|param|params|args|item|items|index|length|object|array|Promise|then|catch|throw|new|for|while|switch|case|default|break|continue|else|typeof|instanceof|require|module|exports"
TOKENS="$(printf '%s\n' "$SEEDCODE" \
  | grep -oE '[A-Za-z_][A-Za-z0-9_]+' \
  | grep -vE "^(${STOP})$" \
  | awk 'length($0) >= 4 && !seen[$0]++' \
  | head -6)"

if [ -z "$TOKENS" ]; then echo "variant-sweep.sh: the seed has no distinctive identifier (4+ characters), nothing scanned." >&2; printf '[]\n'; exit 0; fi
ALT="$(printf '%s\n' "$TOKENS" | paste -sd'|' -)"

list_files() {
  find "$ROOT" \
    \( -name node_modules -o -name .git -o -name dist -o -name build \
       -o -name .next -o -name coverage -o -name vendor \) -prune \
    -o -type f \( -name '*.ts' -o -name '*.tsx' -o -name '*.js' -o -name '*.jsx' \
       -o -name '*.mjs' -o -name '*.cjs' -o -name '*.py' -o -name '*.go' -o -name '*.rb' \
       -o -name '*.java' -o -name '*.php' -o -name '*.rs' -o -name '*.sh' \) -print0 2>/dev/null
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"; s="${s//\"/\\\"}"                     # escape backslash + double-quote first
  s="${s//$'\t'/ }"; s="${s//$'\r'/}"; s="${s//$'\n'/ }"   # tab->space, drop CR (CRLF), newline->space
  s="$(printf '%s' "$s" | LC_ALL=C tr -d '\000-\010\013\014\016-\037')"  # scrub any remaining C0 control bytes so JSON stays valid
  printf '%s' "$s"
}
# A file name can hold a line break: keep it, as JSON writes it.
json_file() {
  local s="$1"
  while [ "$s" != "${s#*$'\n'}" ]; do printf '%s\\n' "$(json_escape "${s%%$'\n'*}")"; s="${s#*$'\n'}"; done
  json_escape "$s"
}

TMP="$(mktemp "${TMPDIR:-/tmp}/cklph-variant-sweep.XXXXXX")" || { echo "variant-sweep.sh: NOT CHECKED: no temporary file could be made, so nothing was scanned." >&2; printf '[]\n'; exit 0; }
trap 'rm -f "$TMP"' EXIT

while IFS= read -r -d '' F; do
  [ -f "$F" ] && [ -r "$F" ] || continue
  # don't return the seed itself — match the full canonical path, not basename (basename alone
  # would drop every same-named file, e.g. all index.ts). Basename is only a cheap pre-gate.
  if [ -n "$SEEDFILE" ] && [ "$(basename "$F")" = "$SEEDBASE" ] && [ "$(canon "$F")" = "$SEEDCANON" ]; then continue; fi
  REL="${F#"$ROOT"/}"; REL="${REL#./}"
  while IFS= read -r HIT; do
    [ -n "$HIT" ] || continue
    LN="${HIT%%:*}"
    TXT="${HIT#*:}"
    TXT="${TXT#"${TXT%%[![:space:]]*}"}"     # ltrim leading whitespace
    TXT="${TXT:0:4000}"
    printf '{"file":"%s","line":%s,"excerpt":"%s"}\n' \
      "$(json_file "$REL")" "$LN" "$(json_escape "$TXT")" >> "$TMP"
  done < <(grep -nE "$ALT" "$F" 2>/dev/null || true)
done < <(list_files)

if [ -s "$TMP" ]; then
  TOTAL="$(wc -l < "$TMP" | tr -d ' ')"
  if [ "$TOTAL" -gt "$MAX" ]; then
    echo "variant-sweep.sh: $TOTAL site(s), truncated to $MAX (raise VARIANT_SWEEP_MAX to see all)" >&2
  fi
  printf '[%s]\n' "$(head -n "$MAX" "$TMP" | paste -sd, -)" | redact_out 200
else
  printf '[]\n'
fi
exit 0
