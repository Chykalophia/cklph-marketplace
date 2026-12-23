#!/bin/bash
# deadcode.sh — unused exports / dead code for the architecture lens.
# Tries knip, then ts-prune. Emits JSON lines on stdout. Degrades gracefully. Exits 0 ALWAYS.
# Both tools analyse a whole package, so they run from the nearest directory at or above <root>
# that has a package.json, and only results for files under <root> are emitted. Emitted paths are
# relative to the caller's cwd (not the package root), so a nested package's findings point at
# the right file.
# Off unless --trust-repo-tools is the first argument: it executes the audited repo's own binaries and config.
# Usage: deadcode.sh <root>
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "deadcode.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ARG="${1:-.}"
if ! TARGET="$(cd -- "$ARG" 2>/dev/null && pwd)"; then
  echo "deadcode.sh: target not found: $ARG — nothing analysed." >&2
  exit 0
fi

if ! repo_tools_trusted; then needs_trust deadcode.sh "unused exports (knip loads the repo's own config files)"; exit 0; fi
guard_target "$TARGET"

if ! command -v npx >/dev/null 2>&1; then
  echo "tool not installed: npx (Node.js) — needed for knip/ts-prune." >&2
  exit 0
fi

PKG="$TARGET"
while [ ! -f "$PKG/package.json" ] && [ "$PKG" != "/" ]; do PKG="$(dirname "$PKG")"; done
if [ ! -f "$PKG/package.json" ]; then
  echo "deadcode.sh: no package.json at or above $TARGET — knip/ts-prune need a package root; nothing analysed." >&2
  exit 0
fi
ORIG="$PWD"
cd "$PKG" || exit 0

if ! command -v node >/dev/null 2>&1; then
  echo "deadcode.sh: node not found, so knip/ts-prune output cannot be read. Dead code NOT CHECKED." >&2
  exit 0
fi
ERR="$(mktemp "${TMPDIR:-/tmp}/cklph-deadcode.XXXXXX")" || { echo "deadcode.sh: mktemp failed, nothing analysed." >&2; exit 0; }
trap 'rm -f "$ERR"' EXIT
# npx --no-install fails the same way for a missing tool and a crashed one: tell them apart by text.
failed_or_missing() { # tool exit-code
  grep -qiE 'could not determine executable|canceled due to missing packages' "$ERR" && return 0
  [ "$2" -eq 0 ] || echo "deadcode.sh: $1 failed (exit $2): $(error_text < "$ERR"). Its findings were NOT collected." >&2
}

KNIP_JSON="$(npx --no-install knip --reporter json 2> "$ERR")"
KNIP_RC=$?
if [ -n "$KNIP_JSON" ]; then
  node -e '
    const path = require("path");
    const [pkg, target, orig, rc] = process.argv.slice(1);
    const inTarget = (f) => { const a = path.resolve(pkg, f || ""); return a === target || a.startsWith(target + path.sep); };
    const rel = (f) => path.relative(orig, path.resolve(pkg, f || "")) || ".";
    let r;
    try { r = JSON.parse(require("fs").readFileSync(0, "utf8")); }
    catch (e) { process.stderr.write("deadcode.sh: knip output is not valid JSON (" + e.message + ") — knip findings NOT collected.\n"); process.exit(0); }
    if (!r || !Array.isArray(r.issues)) { process.stderr.write("deadcode.sh: knip output has no issues array (unexpected shape). knip findings NOT collected.\n"); process.exit(0); }
    // Exit 1 is how knip says that it found something.
    if (Number(rc) > 1 || (rc === "1" && !r.issues.length && !r.files?.length)) process.stderr.write("deadcode.sh: knip exited " + rc + " but wrote a report. Its findings may be incomplete, and none does not mean clean.\n");
    for (const issue of r.issues) {
      if (!inTarget(issue.file)) continue;
      for (const ex of (issue.exports || [])) {
        process.stdout.write(JSON.stringify({
          tool: "knip", rule: "dead-export", severity: "low",
          file: rel(issue.file), line: ex.line || null, symbol: ex.name,
          rationale: "Unused export — reviewer must confirm it is not referenced dynamically / via a string key"
        }) + "\n");
      }
    }' "$PKG" "$TARGET" "$ORIG" "$KNIP_RC" <<<"$KNIP_JSON" | redact_out
  exit 0
fi

failed_or_missing knip "$KNIP_RC"

# Fallback: ts-prune (plain text "file:line - symbol").
TSPRUNE="$(npx --no-install ts-prune 2> "$ERR")"
TSPRUNE_RC=$?
if [ -n "$TSPRUNE" ]; then
  node -e '
    const path = require("path");
    const [pkg, target, orig, rc] = process.argv.slice(1);
    let read = 0;
    const inTarget = (f) => { const a = path.resolve(pkg, f || ""); return a === target || a.startsWith(target + path.sep); };
    const rel = (f) => path.relative(orig, path.resolve(pkg, f || "")) || ".";
    for (const ln of require("fs").readFileSync(0,"utf8").split("\n")) {
      const m = ln.match(/^(.+?):(\d+)\s+-\s+(.+)$/);
      if (m) read++;
      if (m && inTarget(m[1])) process.stdout.write(JSON.stringify({
        tool: "ts-prune", rule: "dead-export", severity: "low",
        file: rel(m[1]), line: Number(m[2]), symbol: m[3],
        rationale: "Possibly-unused export — confirm not dynamically referenced"
      }) + "\n");
    }
    if (Number(rc) > 1 || (rc === "1" && !read)) process.stderr.write("deadcode.sh: ts-prune exited " + rc + ". Its findings may be incomplete, and none does not mean clean.\n");' "$PKG" "$TARGET" "$ORIG" "$TSPRUNE_RC" <<<"$TSPRUNE" | redact_out
  exit 0
fi

failed_or_missing ts-prune "$TSPRUNE_RC"
echo "deadcode.sh: no output from knip or ts-prune. If neither is installed, run 'npm i -D knip' (preferred). Dead code NOT CHECKED unless ts-prune ran and found nothing." >&2
exit 0
