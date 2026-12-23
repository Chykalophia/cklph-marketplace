#!/bin/bash
# dry.sh — clone / duplication detection for the architecture lens (DRY recall).
# Emits candidate-clone findings as JSON lines on stdout. Degrades gracefully.
# Runs the jscpd on PATH with a config of its own. With --trust-repo-tools as the first argument it
# prefers the audited repo's jscpd and config.
# Usage: dry.sh [--trust-repo-tools] <root>
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "dry.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ARG="${1:-.}"
if [ ! -e "$ARG" ]; then echo "dry.sh: target not found: $ARG, nothing analysed." >&2; exit 0; fi
if [ -d "$ARG" ]; then TARGET="$(cd -- "$ARG" && pwd)"; else
  case "$ARG" in */*) DIR="${ARG%/*}"; DIR="${DIR:-/}" ;; *) DIR=. ;; esac
  TARGET="$(cd -- "$DIR" && pwd)/${ARG##*/}"
fi
ORIG="$PWD"
guard_target "$TARGET"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cklph-dry.XXXXXX")" || { echo "dry.sh: mktemp failed, nothing analysed." >&2; exit 0; }
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/jscpd"
JSCPD=()
# --no-install: never fetch an unpinned jscpd from the registry at audit time.
if repo_tools_trusted; then
  # npx and jscpd look in the working directory, and an audit can be started from anywhere.
  DIR="$CKLPH_TARGET"
  while [ "$DIR" != "$CKLPH_TOP" ] && [ -n "$DIR" ] && [ ! -e "$DIR/node_modules/.bin/jscpd" ]; do DIR="${DIR%/*}"; done
  cd -- "${DIR:-/}" || exit 0
fi
if repo_tools_trusted && npx --no-install jscpd --version >/dev/null 2>&1; then
  JSCPD=(npx --no-install jscpd)
elif command -v jscpd >/dev/null 2>&1; then
  # jscpd reads .jscpd.json and package.json from the working directory, and a config can name
  # reporter modules to load.
  enter_own_dir "$WORK" || exit 0
  printf '{}\n' > "$WORK/jscpd.json"
  JSCPD=(jscpd --config "$WORK/jscpd.json")
fi
if [ "${#JSCPD[@]}" -eq 0 ]; then
  echo "optional tool not installed: jscpd (no copy-paste check; npm i -g jscpd@<version>)" >&2
elif "${JSCPD[@]}" --silent --reporters json --output "$OUT" "$TARGET" >/dev/null 2> "$WORK/err"; then
  REPORT="$OUT/jscpd-report.json"
  if [ ! -s "$REPORT" ]; then
    echo "dry.sh: jscpd exited 0 but wrote no report. Clones NOT CHECKED." >&2
  elif ! command -v node >/dev/null 2>&1; then
    echo "dry.sh: node not found, so the jscpd report cannot be read. Clones NOT CHECKED." >&2
  else
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("dry.sh: jscpd report is not valid JSON (" + e.message + "). Clones NOT collected.\n"); process.exit(0); }
      if (!r || !Array.isArray(r.duplicates)) { process.stderr.write("dry.sh: jscpd report has no duplicates array (unexpected shape). Clones NOT collected.\n"); process.exit(0); }
      const path = require("path");
      const [cwd, orig] = process.argv.slice(2);
      const rel = (f) => f ? path.relative(orig, path.resolve(cwd, f)) : f;
      for (const d of r.duplicates) {
        process.stdout.write(JSON.stringify({
          tool: "jscpd", rule: "DRY-clone", severity: "medium",
          file: rel(d.firstFile?.name), line: d.firstFile?.start,
          dupFile: rel(d.secondFile?.name), dupLine: d.secondFile?.start,
          tokens: d.tokens, fragment: d.fragment || "",
          rationale: "Candidate clone — reviewer must judge duplicated KNOWLEDGE vs coincidental similarity"
        }) + "\n");
      }' "$REPORT" "$PWD" "$ORIG" | redact_out 200
  fi
else
  echo "tool failed: jscpd exited non-zero on $TARGET: $(error_text < "$WORK/err"). Clones NOT CHECKED. Fallback: PMD-CPD." >&2
fi
exit 0
