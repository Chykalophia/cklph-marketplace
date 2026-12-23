#!/bin/bash
# cpg.sh — code property graph reachability queries for the security lens (T3.2).
# Wraps Joern (if available) to answer "who calls this function?" / "can input reach this sink?"
# Without Joern, callers and sinks fall back to a grep-based approximation; reachable has no
# fallback and says on stderr that nothing was queried. Emits JSON lines. Exits 0 ALWAYS.
# Usage: cpg.sh <root> <query-type> <target>
#   <query-type>: callers|reachable|sinks
#   <target>: function name (callers) / sink call name (reachable) / sink regex (sinks)
# Output schema per line: { tool, query, file, line, snippet, rationale }
# Joern: the queries go through a `joern-query` binary on PATH, which the Joern distribution does
# NOT ship (its CLI is `joern --script`). Without one, callers and sinks use grep and reachable
# reports that it was not queried.
# The grep fallback needs node to write its JSON.
# The Joern branch is UNVERIFIED here (no Joern install in this repo's tests).
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "cpg.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ARG="${1:-.}"
QUERY="${2:-callers}"
TARGET="${3:-}"
# Resolve the root ONCE to an absolute path, so a relative root is not re-resolved after cd.
if ! ROOT="$(cd -- "$ARG" 2>/dev/null && pwd)"; then
  echo "cpg.sh: root not found: $ARG — nothing queried." >&2
  exit 0
fi
guard_target "$ROOT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/cklph-cpg.XXXXXX")" || { echo "cpg.sh: mktemp failed — nothing queried." >&2; exit 0; }
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
enter_own_dir "$WORK" || exit 0

if [ -z "$TARGET" ]; then echo "cpg.sh: no target name given — nothing queried." >&2; exit 0; fi

# The target is spliced into a Joern (Scala) query string, so it must be a plain function/call
# name: no quotes, backslashes, spaces or newlines that could close the string and run code.
# (Joern operator names such as <operator>.assignment are allowed.)
NAME_RE='^[A-Za-z_<][A-Za-z0-9_.<>:$]*$'
PLAIN_NAME=false
if [[ $TARGET =~ $NAME_RE ]]; then PLAIN_NAME=true; fi

if command -v joern-parse >/dev/null 2>&1 && command -v joern-query >/dev/null 2>&1; then
  # Never $ROOT/.cpg: a graph committed to the audited repo would answer for its code.
  CPG_DIR="${JOERN_CPG_DIR:-$WORK/cpg}"
  if [ ! -d "$CPG_DIR" ]; then
    joern-parse "$ROOT" --output-dir "$CPG_DIR" >/dev/null 2>&1 || true
  fi
  if [ -d "$CPG_DIR" ] && [ "$PLAIN_NAME" != true ] && [ "$QUERY" != sinks ]; then
    echo "cpg.sh: '$TARGET' is not a plain function name — refusing to build a Joern query from it." >&2
    [ "$QUERY" = reachable ] && exit 0   # callers falls through to the grep approximation below
  elif [ -d "$CPG_DIR" ]; then
    case "$QUERY" in
      callers)
        joern-query --cpg "$CPG_DIR" "cpg.call.name(\"$TARGET\").method.l" --json 2>/dev/null \
          | node -e 'let raw="";process.stdin.on("data",d=>raw+=d);process.stdin.on("end",()=>{
            let arr;try{arr=JSON.parse(raw);}catch(e){process.stderr.write("cpg.sh: joern output is not valid JSON ("+e.message+") — no callers collected.\n");return;}
            for(const r of arr) process.stdout.write(JSON.stringify({
              tool:"joern",query:"callers",file:r.filename||"",line:r.lineNumber||0,
              snippet:r.name||"",rationale:"Caller of "+process.argv[1]
            })+"\n");})' "$TARGET" | redact_out 200
        exit 0
        ;;
      reachable)
        # flows from any method parameter (attacker-input approximation) into calls named <target>
        joern-query --cpg "$CPG_DIR" "def sink = cpg.call.name(\"$TARGET\"); def source = cpg.method.parameter; sink.reachableByFlows(source).p" --json 2>/dev/null \
          | node -e 'let raw="";process.stdin.on("data",d=>raw+=d);process.stdin.on("end",()=>{
            let arr;try{arr=JSON.parse(raw);}catch(e){process.stderr.write("cpg.sh: joern output is not valid JSON ("+e.message+") — no flows collected.\n");return;}
            for(const r of arr) process.stdout.write(JSON.stringify({
              tool:"joern",query:"reachable",file:r.filename||"",line:r.lineNumber||0,
              snippet:r.code||"",rationale:"Parameter-to-sink flow into "+process.argv[1]
            })+"\n");})' "$TARGET" | redact_out 200
        exit 0
        ;;
    esac
    # any other query type (sinks) falls through to the grep fallback below
  fi
fi

EXTS="ts tsx mts cts js jsx mjs cjs vue svelte py go rb php java kt cs rs"
# grep_sites <query> <regex> <rationale>
grep_sites() {
  local names=() e
  if ! command -v node >/dev/null 2>&1; then echo "cpg.sh: node not found, nothing queried." >&2; return; fi
  for e in $EXTS; do names+=(-o -name "*.$e"); done
  find "$ROOT" \( -name node_modules -o -name .git -o -name dist -o -name build \) -prune \
    -o -type f \( "${names[@]:1}" \) -print0 2>/dev/null \
    | xargs -0 grep -HnE --null -e "$2" \
    | node -e '
      const [query, name, why, exts] = process.argv.slice(1);
      let n = 0;
      for (const row of require("fs").readFileSync(0, "utf8").split("\n")) {
        const m = row.match(/^([^\0]*)\0(\d+):(.*)$/);
        if (!m) continue;
        n++;
        process.stdout.write(JSON.stringify({ tool: "grep-cpg", query, file: m[1], line: Number(m[2]), snippet: m[3].slice(0, 4000), rationale: why + name }) + "\n");
      }
      if (!n) process.stderr.write("cpg.sh: no " + query + " of \"" + name + "\" found. This is a text search over *." + exts.split(" ").join(", *.") + " only (dist and build skipped): aliased, dynamic or generated calls are not seen, so this does not prove there are none.\n");' \
      "$1" "$TARGET" "$3" "$EXTS" \
    | redact_out 200
}
case "$QUERY" in
  callers) grep_sites callers "\\b${TARGET}\\b" "Approximate caller (grep) of " ;;
  sinks) grep_sites sinks "$TARGET" "Potential sink matching " ;;
  reachable)
    echo "cpg.sh: 'reachable' needs Joern (joern-parse + joern-query on PATH); there is no grep fallback for data-flow — nothing was queried, so no output does NOT mean unreachable. Use 'callers' and trace by hand." >&2
    ;;
  *)
    echo "cpg.sh: unknown query type '$QUERY' (want callers|reachable|sinks) — nothing queried." >&2
    ;;
esac

exit 0
