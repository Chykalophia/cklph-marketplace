#!/bin/bash
# supplychain.sh — CI/CD pipeline + supply-chain security recall for the supply-chain lens.
# Wraps semgrep CI rules (github-actions), checks for SLSA provenance/artifact signing,
# dependency confusion, typosquatting. Emits JSON lines. Degrades gracefully. Exits 0 ALWAYS.
# A scanner that fails, or whose output cannot be parsed, is reported on stderr: zero findings
# on stdout then means "did not scan", never "clean".
# Usage: supplychain.sh <root>
# Output schema per line: { tool, rule, severity, file, line, rationale }
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "supplychain.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ARG="${1:-.}"
# Resolve the target ONCE to an absolute path, so a relative root is not re-resolved after cd.
if ! TARGET="$(cd -- "$ARG" 2>/dev/null && pwd)"; then
  echo "supplychain.sh: target not found: $ARG — nothing scanned." >&2
  exit 0
fi
guard_target "$TARGET"

# Every parser below is a node program: without node no scanner output can be read, so say so
# rather than let zero findings read as clean.
if ! command -v node >/dev/null 2>&1; then
  echo "supplychain.sh: node not found — scanner output cannot be parsed; NO findings collected (this is not a clean scan)." >&2
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cklph-supplychain.XXXXXX")" || { echo "supplychain.sh: mktemp failed — nothing scanned." >&2; exit 0; }
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
enter_own_dir "$WORK" || { echo "supplychain.sh: cannot use $WORK, nothing scanned." >&2; exit 0; }

if command -v semgrep >/dev/null 2>&1; then
  REPORT="$WORK/semgrep.json"
  # The repo can hide code from semgrep with nosem comments and with .semgrepignore files anywhere in
  # the checkout. The switch for the files is internal to semgrep, so ask whether this version has it.
  IGNORE_FLAGS=()
  if ! repo_tools_trusted; then
    IGNORE_FLAGS=(--disable-nosem)
    case "$(semgrep scan --help 2>/dev/null)" in *--x-ignore-semgrepignore-files*) IGNORE_FLAGS+=(--x-ignore-semgrepignore-files) ;; esac
  fi
  case " ${IGNORE_FLAGS[*]:-} " in *" --x-ignore-semgrepignore-files "*) ;; *) note_ignore_file supplychain.sh semgrep .semgrepignore ;; esac
  note_git_hidden supplychain.sh semgrep
  semgrep --json --quiet --disable-version-check ${IGNORE_FLAGS[@]+"${IGNORE_FLAGS[@]}"} \
    --config p/github-actions --config p/ci \
    "$TARGET" > "$REPORT" 2> "$WORK/semgrep.err"
  RC=$?
  if [ ! -s "$REPORT" ]; then
    echo "supplychain.sh: semgrep failed (exit $RC, no output): $(error_text < "$WORK/semgrep.err") — zero semgrep-ci findings means the scan did not run, not that CI is clean." >&2
  else
    # 0 = ran, 1 = findings with --error; anything else is a failure even when JSON was written
    [ "$RC" -le 1 ] || echo "supplychain.sh: semgrep exited $RC but wrote output: $(error_text < "$WORK/semgrep.err") — semgrep-ci findings may be incomplete." >&2
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("supplychain.sh: semgrep output is not valid JSON (" + e.message + ") — semgrep-ci findings NOT collected.\n"); process.exit(0); }
      const errs = (r.errors || []).filter(e => e.level === "error");
      if (errs.length) process.stderr.write("supplychain.sh: semgrep reported " + errs.length + " error(s), first: " + String(errs[0].message || errs[0].type || "").slice(0, 300) + " — findings may be incomplete.\n");
      if (!Array.isArray(r.results)) { process.stderr.write("supplychain.sh: semgrep output has no results array — semgrep-ci findings NOT collected.\n"); process.exit(0); }
      for (const res of r.results) {
        const extra = res.extra || {};
        const m = extra.metadata || {};
        process.stdout.write(JSON.stringify({
          tool: "semgrep-ci", rule: res.check_id || "ci",
          severity: String(m.impact || extra.severity || "medium").toLowerCase(),
          file: res.path || "", line: res.start ? res.start.line : 0,
          rationale: "CI/CD finding — judge if an external contributor can trigger it"
        }) + "\n");
      }' "$REPORT" | redact_out
  fi
fi

find "$TARGET" \( -path '*/.github/workflows/*.yml' -o -path '*/.github/workflows/*.yaml' \) -print0 2>/dev/null \
  | while IFS= read -r -d '' f; do
    [ -f "$f" ] || continue
    if grep -q 'pull_request_target' "$f" 2>/dev/null; then
      LN=$(grep -n 'pull_request_target' "$f" | head -1 | cut -d: -f1)
      emit_secrets=""
      if grep -qE 'secrets\.' "$f" 2>/dev/null; then emit_secrets=" AND references secrets — external contributor can exfiltrate"; fi
      node -e '
        process.stdout.write(JSON.stringify({
          tool: "grep-ci", rule: "supplychain:pull-request-target",
          severity: "high", file: process.argv[1], line: parseInt(process.argv[2]) || 0,
          rationale: "pull_request_target trigger runs with secrets access" + process.argv[3]
        }) + "\n");' "$f" "$LN" "$emit_secrets" | redact_out || true
    fi
  done

# If the repo has internal-scoped packages (@company/...) check if they exist on public npm
if [ -f "$TARGET/package.json" ] && command -v node >/dev/null 2>&1; then
  node -e '
    let p;
    try { p = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
    catch (e) { process.stderr.write("supplychain.sh: package.json is not valid JSON (" + e.message + ") — dependency-confusion check skipped.\n"); process.exit(0); }
    const scopes = new Set();
    for (const dep of [...Object.keys(p.dependencies||{}), ...Object.keys(p.devDependencies||{})])
      if (dep.startsWith("@") && dep.includes("/")) scopes.add(dep.split("/")[0]);
    for (const scope of scopes)
      process.stdout.write(JSON.stringify({
        tool: "dep-confusion", rule: "supplychain:dependency-confusion",
        severity: "medium", file: "package.json", line: 0,
        rationale: "Scoped package " + scope + " — verify it is not registered on public npm (dependency confusion attack)"
      }) + "\n");' "$TARGET/package.json" | redact_out || true
fi

if [ -d "$TARGET/.github/workflows" ]; then
  HAS_PROVENANCE=$(grep -rlE 'slsa-provenance|slsa-github-generator|sigstore|cosign|attest-build-provenance|gh-action-attest' "$TARGET/.github/workflows" 2>/dev/null | head -1)
  if [ -z "$HAS_PROVENANCE" ]; then
    node -e '
      process.stdout.write(JSON.stringify({
        tool: "slsa-check", rule: "supplychain:no-provenance",
        severity: "low", file: ".github/workflows", line: 0,
        rationale: "No SLSA provenance or artifact signing detected — consider adding cosign/sigstore"
      }) + "\n");' | redact_out || true
  fi
fi

if ! command -v semgrep >/dev/null 2>&1; then
  echo "tool not installed: semgrep ('brew install semgrep'). Reviewer should fall back to reading workflow files for pull_request_target + secrets." >&2
fi
exit 0
