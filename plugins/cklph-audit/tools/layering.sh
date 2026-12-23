#!/usr/bin/env bash
# layering.sh — layering violations + circular deps for the architecture lens.
# Runs dependency-cruiser (depcruise) with JSON output. Emits JSON lines. Degrades gracefully.
# Off unless CKLPH_AUDIT_TRUST_REPO_TOOLS=1: it executes the audited repo's own binaries and config.
set -uo pipefail
# shellcheck source=lib/untrusted-target.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/untrusted-target.sh"
TARGET="${1:-.}"

if ! repo_tools_trusted; then needs_trust layering.sh "layering and circular dependencies (the rules are the repo's own .dependency-cruiser.js)"; exit 0; fi

if ! command -v npx >/dev/null 2>&1; then
  echo "tool not installed: npx (Node.js) — needed for dependency-cruiser." >&2
  exit 0
fi

if ! command -v node >/dev/null 2>&1; then
  echo "layering.sh: node not found, so dependency-cruiser output cannot be read. Layering NOT CHECKED." >&2
  exit 0
fi

ERR="$(mktemp "${TMPDIR:-/tmp}/cklph-layering.XXXXXX")" || { echo "layering.sh: mktemp failed, nothing analysed." >&2; exit 0; }
trap 'rm -f "$ERR"' EXIT
DC_JSON="$(npx --no-install depcruise --output-type json "$TARGET" 2> "$ERR")"
RC=$?
if [ -n "$DC_JSON" ]; then
  node -e '
    let r;
    try { r = JSON.parse(require("fs").readFileSync(0,"utf8")); }
    catch (e) { process.stderr.write("layering.sh: dependency-cruiser output is not valid JSON (" + e.message + "). Layering findings NOT collected.\n"); process.exit(0); }
    if (!r || !Array.isArray(r.modules)) { process.stderr.write("layering.sh: dependency-cruiser output has no modules array (unexpected shape). Layering findings NOT collected.\n"); process.exit(0); }
    for (const mod of r.modules) {
      for (const dep of (mod.dependencies || [])) {
        for (const v of (dep.rules || [])) {
          process.stdout.write(JSON.stringify({
            tool: "dependency-cruiser",
            rule: v.name, severity: v.severity === "error" ? "high" : "medium",
            file: mod.source, dependsOn: dep.resolved,
            circular: !!dep.circular,
            rationale: "Layering/circular-dep violation per the repo depcruise ruleset — confirm the coupling is actually wrong here"
          }) + "\n");
        }
      }
    }' <<<"$DC_JSON"
elif [ "$RC" -ne 0 ] && ! grep -qiE 'could not determine executable|canceled due to missing packages' "$ERR"; then
  echo "layering.sh: dependency-cruiser failed (exit $RC): $(head -c 300 "$ERR"). Layering NOT CHECKED." >&2
else
  echo "tool not installed: dependency-cruiser — run 'npm i -D dependency-cruiser' and 'npx depcruise --init' to create .dependency-cruiser.js (declare your UI→service→repo layer rules there)." >&2
fi
exit 0
