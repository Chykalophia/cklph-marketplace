#!/bin/bash
# secrets.sh — hardcoded-secret detection for the security lens.
# Tries gitleaks, then detect-secrets. Emits JSON lines on stdout. Degrades gracefully. Exits 0 ALWAYS.
# A scanner that fails, or whose output cannot be parsed, is reported on stderr: zero findings
# on stdout then means "did not scan", never "clean".
# The scanner report is written with --redact into a private (0700) temp dir that is removed on
# exit, so found credentials are never left on disk. No secret value is ever printed.
# Usage: secrets.sh <root>
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "secrets.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ARG="${1:-.}"
if ! TARGET="$(cd -- "$ARG" 2>/dev/null && pwd)"; then
  echo "secrets.sh: target not found: $ARG — nothing scanned." >&2
  exit 0
fi
guard_target "$TARGET"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cklph-secrets.XXXXXX")" || { echo "secrets.sh: mktemp failed — nothing scanned." >&2; exit 0; }
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
enter_own_dir "$WORK" || { echo "secrets.sh: cannot use $WORK, nothing scanned." >&2; exit 0; }

# Runs one gitleaks pass and prints its findings as JSON lines. $1 = report path, $2 = pass name,
# the rest = gitleaks arguments.
gitleaks_pass() {
  local report="$1" name="$2"; shift 2
  # Exit 0 = no leaks, 1 = leaks found (the default --exit-code); anything else is a failure.
  gitleaks "$@" --no-banner --redact --report-format json --report-path "$report" >/dev/null 2> "$report.err"
  local rc=$?
  if [ "$rc" -gt 1 ] || [ ! -s "$report" ]; then
    echo "secrets.sh: gitleaks failed (exit $rc, $name pass, report $([ -s "$report" ] && echo present || echo missing)): $(grep -v '^[[:space:]]*$' "$report.err" | tail -n 3 | error_text) — zero gitleaks $name findings means that pass did not run, not that there are no secrets." >&2
  elif command -v node >/dev/null 2>&1; then
    node -e '
      let a;
      try { a = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("secrets.sh: gitleaks " + process.argv[2] + " report is not valid JSON (" + e.message + ") — those findings NOT collected.\n"); process.exit(0); }
      if (!Array.isArray(a)) { process.stderr.write("secrets.sh: gitleaks " + process.argv[2] + " report is not a JSON array — those findings NOT collected.\n"); process.exit(0); }
      for (const f of a) process.stdout.write(JSON.stringify({
        tool: "gitleaks", rule: f.RuleID || "secret", severity: "critical",
        file: f.File, line: f.StartLine, secretType: f.Description,
        rationale: "Candidate hardcoded secret — verify real credential vs test fixture / placeholder"
      }) + "\n");' "$report" "$name" | redact_out
  else
    echo "secrets.sh: node not found — cannot parse the gitleaks $name report; those findings NOT collected." >&2
  fi
}

if command -v gitleaks >/dev/null 2>&1; then
  # Files under TARGET only (--no-git). Without it gitleaks walks the whole repo's history, so every
  # unit would report every other unit's secrets.
  # A gitleaks config can allowlist the target's own secrets. It can be a .gitleaks.toml in the target, or
  # one these variables name, because a repo's .claude/settings.json can set those.
  OWN_CONFIG=()
  if ! repo_tools_trusted; then
    if [ -n "${GITLEAKS_CONFIG:-}${GITLEAKS_CONFIG_TOML:-}" ]; then
      echo "secrets.sh: GITLEAKS_CONFIG and GITLEAKS_CONFIG_TOML are ignored without --trust-repo-tools, because the audited repo can set them. The default gitleaks rules ran." >&2
      unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
    fi
    printf '[extend]\nuseDefault = true\n' > "$WORK/gitleaks.toml"
    OWN_CONFIG=(--config "$WORK/gitleaks.toml")
  fi
  note_ignore_file secrets.sh gitleaks .gitleaksignore "$TARGET"
  IGNORE_FLAGS=()
  if ! repo_tools_trusted; then
    GITLEAKS_HELP="$(gitleaks detect --help 2>&1)"
    if [ "$GITLEAKS_HELP" != "${GITLEAKS_HELP#*--ignore-gitleaks-allow}" ]; then IGNORE_FLAGS=(--ignore-gitleaks-allow)
    else note_inline_ignores secrets.sh gitleaks 'gitleaks:allow'; fi
  fi
  gitleaks_pass "$WORK/gitleaks.json" files detect --source "$TARGET" --no-git ${IGNORE_FLAGS[@]+"${IGNORE_FLAGS[@]}"} ${OWN_CONFIG[@]+"${OWN_CONFIG[@]}"}
  exit 0
fi

if command -v detect-secrets >/dev/null 2>&1; then
  # It lists only files under its working directory, and obeys allowlist comments unless told not to.
  # It loads no config from there.
  DS_ARGS=(--all-files --exclude-files '(^|/)node_modules/')
  repo_tools_trusted || DS_ARGS+=(--disable-filter detect_secrets.filters.allowlist.is_line_allowlisted)
  SCAN="$(cd -- "$TARGET" && detect-secrets scan "${DS_ARGS[@]}" . 2> "$WORK/ds.err")"
  RC=$?
  if [ "$RC" -ne 0 ] || [ -z "$SCAN" ]; then
    echo "secrets.sh: detect-secrets failed (exit $RC): $(error_text < "$WORK/ds.err") — zero findings means the scan did not run." >&2
  elif command -v node >/dev/null 2>&1; then
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(0, "utf8")); }
      catch (e) { process.stderr.write("secrets.sh: detect-secrets output is not valid JSON (" + e.message + ") — findings NOT collected.\n"); process.exit(0); }
      for (const [file, hits] of Object.entries(r.results || {}))
        for (const h of hits) process.stdout.write(JSON.stringify({
          tool: "detect-secrets", rule: h.type, severity: "critical",
          file: require("path").join(process.argv[1], file), line: h.line_number,
          rationale: "Candidate secret — verify real credential vs fixture"
        }) + "\n");' "$TARGET" <<<"$SCAN" | redact_out
  else
    echo "secrets.sh: node not found — cannot parse detect-secrets output; detect-secrets findings NOT collected." >&2
  fi
  exit 0
fi

echo "tool not installed: gitleaks ('brew install gitleaks') or detect-secrets ('pip install detect-secrets'). Reviewer should fall back to grepping for high-entropy strings / known key prefixes." >&2
exit 0
