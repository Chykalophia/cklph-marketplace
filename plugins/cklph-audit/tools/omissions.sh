#!/bin/bash
# omissions.sh — negative-space recall for the omission lens (T2.3).
# Flags external-input / IO / branch SITES that lack a nearby guard (validation for
# inputs, error-handling for IO, a non-empty body for a catch branch) — the recall
# pass; the reviewer judges which missing dimension actually matters.
# Usage: omissions.sh <root> [glob...]   (globs are root-relative filters; none → source exts)
# Emits ONE JSON array on stdout: [{"file":…,"line":…,"kind":"external-input|io|branch","signal":…}]
# At most OMISSIONS_MAX sites (default 500); a cut is reported on stderr.
# No matches / missing root → [], and stderr says when nothing was scanned. Exits 0 ALWAYS — never crashes the reviewer.
# Reasons from CODE, not comments (comments are stripped before matching, like the engine's
# stripComments). Deps: bash + awk + standard POSIX utils. Degrades gracefully.
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { printf '[]\n'; echo "omissions.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
guard_target "${1:-.}"

ROOT="${1:-.}"
[ $# -gt 0 ] && shift        # remaining "$@" = optional root-relative globs
HAVE_GLOBS=$#

if [ ! -e "$ROOT" ]; then echo "omissions.sh: root not found: $ROOT, nothing scanned." >&2; printf '[]\n'; exit 0; fi
MAX="$(positive_env omissions.sh OMISSIONS_MAX 500)"

list_files() {
  find "$ROOT" \
    \( -name node_modules -o -name .git -o -name dist -o -name build \
       -o -name .next -o -name coverage -o -name vendor \) -prune \
    -o -type f -print0 2>/dev/null
}

AWK_PROG='
function codeonly(s,   t, i, n, out) {   # strip comments so a reassuring comment cannot mask an omission
  t = s
  gsub(/\/\*.*\*\//, "", t)               # inline /* ... */
  # strip // to end-of-line, but NOT when the // is part of :// (a URL scheme) — a bare gsub
  # would eat a real guard sitting after an inline URL on the same line (false negative).
  n = length(t); out = ""; i = 1
  while (i <= n) {
    if (substr(t, i, 2) == "//" && (i == 1 || substr(t, i - 1, 1) != ":")) break
    out = out substr(t, i, 1); i++
  }
  return out
}
function jesc(s) {
  gsub(/\\/, "\\\\", s)
  gsub(/"/, "\\\"", s)
  gsub(/[[:cntrl:]]/, " ", s)
  return s
}
function jfile(s,   p, t) {   # a file name can hold a line break: keep it, as JSON writes it
  while ((p = index(s, "\n")) > 0) { t = t jesc(substr(s, 1, p - 1)) "\\n"; s = substr(s, p + 1) }
  return t jesc(s)
}
function trim(s) {
  gsub(/^[[:space:]]+/, "", s); gsub(/[[:space:]]+$/, "", s); return s
}
function mitigated(i, re,   k, lo, hi) {   # is a guard present in a small window around line i?
  lo = i - 3; if (lo < 1) lo = 1
  hi = i + 8; if (hi > NR) hi = NR
  for (k = lo; k <= hi; k++) if (code[k] ~ re) return 1
  return 0
}
function out(ln, k, sig) {
  printf "{\"file\":\"%s\",\"line\":%d,\"kind\":\"%s\",\"signal\":\"%s\"}\n", jfile(ENVIRON["REL"]), ln, jesc(k), jesc(sig)
}
{ raw[NR] = $0; code[NR] = codeonly($0) }
END {
  INPUT = "req\\.(body|query|params|headers|cookies)|request\\.(json|formData|text)|process\\.(env|argv)|searchParams|JSON\\.parse\\(|process\\.stdin|event\\.body"
  # mitigation must be SPECIFIC: a bare parse( matches JSON.parse( itself, so a raw JSON.parse
  # of external input could never be flagged. Require safeParse(/ .parse(schema)/ zod & friends.
  VALID = "safeParse\\(|\\.parse\\([^)]*[Ss]chema|zod|validate|schema|assert|typeof[[:space:]]|instanceof[[:space:]]|isNaN|Number\\.is|sanitize|escape\\(|if[[:space:]]*\\([[:space:]]*!|guard|\\?\\?|Joi\\.|yup\\."
  IO    = "fetch\\(|axios|readFile|writeFile|\\.query\\(|\\.execute\\(|execSync|spawn\\(|\\.rpc\\(|createWriteStream|createReadStream"
  ERRP  = "try[[:space:]]*\\{|try[[:space:]]*$|catch|\\.catch\\(|throw[[:space:]]|reject|finally|[Rr]esult|if[[:space:]]*\\([^)]*err"
  CATCH = "catch[[:space:]]*(\\([^)]*\\))?[[:space:]]*\\{"
  for (i = 1; i <= NR; i++) {
    c = code[i]
    if (c ~ CATCH) {                 # branch: a catch that swallows (empty / brace-only body)
      empty = 1
      for (k = i + 1; k <= NR && k <= i + 4; k++) {
        t = trim(code[k]); if (t == "") continue
        if (t ~ /^\}/) break
        empty = 0; break
      }
      if (empty) { out(i, "branch", "empty/swallowed catch block"); continue }
    }
    if (match(c, INPUT)) {           # external input crossing in with no nearby validation
      sig = trim(substr(c, RSTART, RLENGTH))
      if (!mitigated(i, VALID)) { out(i, "external-input", sig); continue }
    }
    if (match(c, IO)) {              # IO call with no nearby error handling
      sig = trim(substr(c, RSTART, RLENGTH))
      if (!mitigated(i, ERRP)) { out(i, "io", sig); continue }
    }
  }
}'

TMP="$(mktemp "${TMPDIR:-/tmp}/cklph-omissions.XXXXXX")" || { echo "omissions.sh: NOT CHECKED: no temporary file could be made, so nothing was scanned." >&2; printf '[]\n'; exit 0; }
trap 'rm -f "$TMP"' EXIT

SCANNED=0
while IFS= read -r -d '' F; do
  [ -f "$F" ] && [ -r "$F" ] || continue
  REL="${F#"$ROOT"/}"; REL="${REL#./}"
  if [ "$HAVE_GLOBS" -gt 0 ]; then
    keep=0
    for G in "$@"; do case "$REL" in $G) keep=1; break ;; esac; done
    [ "$keep" = 1 ] || continue
  else
    case "$REL" in
      *.ts|*.tsx|*.js|*.jsx|*.mjs|*.cjs|*.py|*.go|*.rb|*.java|*.php|*.rs|*.sh) ;;
      *) continue ;;
    esac
  fi
  SCANNED=$((SCANNED + 1))
  REL="$REL" awk "$AWK_PROG" "$F" >> "$TMP" 2>/dev/null || true
done < <(list_files)
[ "$SCANNED" -gt 0 ] || echo "omissions.sh: no readable source file under $ROOT matches, nothing scanned." >&2

TOTAL=$(wc -l < "$TMP" | tr -d ' ')
if [ "$TOTAL" -gt "$MAX" ]; then
  echo "omissions.sh: $TOTAL site(s), truncated to $MAX (raise OMISSIONS_MAX to see all)" >&2
fi
if [ -s "$TMP" ]; then
  printf '[%s]\n' "$(head -n "$MAX" "$TMP" | paste -sd, -)" | redact_out
else
  printf '[]\n'
fi
exit 0
