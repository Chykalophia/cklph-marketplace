#!/bin/bash
# iac.sh — Infrastructure-as-Code misconfiguration recall for the IaC lens.
# Wraps Checkov, KICS, tfsec, Trivy config scanning. Emits JSON lines on stdout.
# Degrades gracefully. Exits 0 ALWAYS.
# A scanner that fails, or whose output cannot be parsed, is reported on stderr: zero findings
# on stdout then means "did not scan", never "clean".
# Usage: iac.sh <root>
# Output schema per line: { tool, rule, severity, file, resource, rationale }
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "iac.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ARG="${1:-.}"
# Resolve the target ONCE to an absolute path, so a relative root is not re-resolved after cd.
if ! TARGET="$(cd -- "$ARG" 2>/dev/null && pwd)"; then
  echo "iac.sh: target not found: $ARG — nothing scanned." >&2
  exit 0
fi
guard_target "$TARGET"

# Every parser below is a node program: without node no scanner output can be read, so say so
# rather than let zero findings read as clean.
if ! command -v node >/dev/null 2>&1; then
  echo "iac.sh: node not found — scanner output cannot be parsed; NO findings collected (this is not a clean scan)." >&2
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cklph-iac.XXXXXX")" || { echo "iac.sh: mktemp failed — nothing scanned." >&2; exit 0; }
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
enter_own_dir "$WORK" || { echo "iac.sh: cannot use $WORK, nothing scanned." >&2; exit 0; }

# partial <tool> <exit-code> <stderr-file>: a report exists, but the scanner says that it failed.
partial() {
  echo "iac.sh: $1 exited $2 but wrote a report: $(error_text < "$3") — its findings may be incomplete; zero $1 findings does not mean clean." >&2
}
no_output() {
  echo "iac.sh: $1 failed (exit $2, no output): $(error_text < "$3") — zero $1 findings means the scan did not run, not that the IaC is clean." >&2
}

# A .checkov.yaml in the target can load Python checks from the target into checkov (external-checks-dir).
# Checkov finds that file by looking for a separate `-d` or `--directory` argument, and --config-file
# does not stop it, so the path is joined to the flag. Its own --show-config then confirms the result.
checkov_ignores_target_config() {
  [ -e "$TARGET/.checkov.yaml" ] || [ -e "$TARGET/.checkov.yml" ] || return 0
  local shown
  shown="$(checkov "--directory=$TARGET" --show-config 2>/dev/null)" || return 1
  [ -n "$shown" ] && [[ $shown != *"Config File ($TARGET/"* ]]
}

if command -v checkov >/dev/null 2>&1 && ! repo_tools_trusted && ! checkov_ignores_target_config; then
  needs_trust iac.sh "checkov (this version would load the .checkov.yaml in the target)"
elif command -v checkov >/dev/null 2>&1; then
  REPORT="$WORK/checkov.json"
  note_inline_ignores iac.sh checkov 'checkov:skip='
  checkov "--directory=$TARGET" -o json --quiet > "$REPORT" 2> "$WORK/checkov.err"
  RC=$?
  if [ ! -s "$REPORT" ]; then no_output checkov "$RC" "$WORK/checkov.err"
  else
    # 1 = checks failed, which is a normal run
    [ "$RC" -le 1 ] || partial checkov "$RC" "$WORK/checkov.err"
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("iac.sh: checkov output is not valid JSON (" + e.message + ") — checkov findings NOT collected.\n"); process.exit(0); }
      // one framework → an object; several → an array of per-framework objects
      const reps = Array.isArray(r) ? r : [r];
      // checkov prints a bare summary ({ passed, failed, ... }) when no file matched a framework
      if (reps.some(x => !x || (!x.results && x.failed === undefined))) process.stderr.write("iac.sh: checkov output has no results (unexpected shape) — checkov findings NOT collected, or only partly.\n");
      for (const rep of reps)
        for (const f of ((rep && rep.results) || {}).failed_checks || [])
          process.stdout.write(JSON.stringify({
            tool: "checkov", rule: f.check_id || "iac",
            severity: (f.severity||"medium").toLowerCase(),
            file: f.file_path || "", resource: f.resource || "",
            rationale: f.check_name || "IaC misconfiguration — judge real exposure (prod vs dev, public vs private)"
          }) + "\n");' "$REPORT" | redact_out
  fi
fi

if command -v kics >/dev/null 2>&1; then
  note_inline_ignores iac.sh kics 'kics-scan (ignore|disable)'
  # --output-path is a directory; KICS writes results.json into it
  # An explicit config keeps KICS from picking up a kics.config in the target.
  printf '{}\n' > "$WORK/kics-config.json"
  kics scan -p "$TARGET" --config "$WORK/kics-config.json" --report-formats json --output-path "$WORK/kics" --silent >/dev/null 2> "$WORK/kics.err"
  RC=$?
  REPORT="$WORK/kics/results.json"
  if [ ! -s "$REPORT" ]; then no_output kics "$RC" "$WORK/kics.err"
  else
    # KICS reports results by severity through its exit code (20 to 60); 0 is a clean run
    case "$RC" in 0|20|30|40|50|60) ;; *) partial kics "$RC" "$WORK/kics.err" ;; esac
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("iac.sh: kics output is not valid JSON (" + e.message + ") — kics findings NOT collected.\n"); process.exit(0); }
      if (!r || !Array.isArray(r.queries)) { process.stderr.write("iac.sh: kics output has no queries array (unexpected shape) — kics findings NOT collected.\n"); process.exit(0); }
      for (const q of r.queries)
        for (const f of (q.files||[]))
          process.stdout.write(JSON.stringify({
            tool: "kics", rule: q.query_id || "iac",
            severity: (q.severity||"medium").toLowerCase(),
            file: f.file_name || "", resource: "",
            rationale: q.query_name || "IaC misconfiguration — judge real exposure"
          }) + "\n");' "$REPORT" | redact_out
  fi
fi

if command -v tfsec >/dev/null 2>&1; then
  REPORT="$WORK/tfsec.json"
  note_inline_ignores iac.sh tfsec 'tfsec:ignore:'
  # Explicit paths keep tfsec from reading the target's .tfsec directory (exclusions, custom checks).
  mkdir -p "$WORK/tfsec-checks"; printf '{}\n' > "$WORK/tfsec-config.json"
  tfsec "$TARGET" --config-file "$WORK/tfsec-config.json" --custom-check-dir "$WORK/tfsec-checks" --format json --quiet > "$REPORT" 2> "$WORK/tfsec.err"
  RC=$?
  if [ ! -s "$REPORT" ]; then no_output tfsec "$RC" "$WORK/tfsec.err"
  else
    # 1 = problems found, which is a normal run
    [ "$RC" -le 1 ] || partial tfsec "$RC" "$WORK/tfsec.err"
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("iac.sh: tfsec output is not valid JSON (" + e.message + ") — tfsec findings NOT collected.\n"); process.exit(0); }
      if (!r || !("results" in r) || (r.results && !Array.isArray(r.results))) { process.stderr.write("iac.sh: tfsec output has no results array (unexpected shape) — tfsec findings NOT collected.\n"); process.exit(0); }
      for (const res of r.results || [])
        process.stdout.write(JSON.stringify({
          tool: "tfsec", rule: res.rule_id || "iac",
          severity: (res.severity||"medium").toLowerCase(),
          file: (res.location && res.location.filename) || "", resource: res.resource || "",
          rationale: res.description || "Terraform misconfiguration — judge real exposure"
        }) + "\n");' "$REPORT" | redact_out
  fi
fi

if command -v trivy >/dev/null 2>&1; then
  REPORT="$WORK/trivy-config.json"
  note_inline_ignores iac.sh "trivy config" '(trivy|tfsec):ignore:'
  trivy config --quiet --format json "$TARGET" > "$REPORT" 2> "$WORK/trivy.err"
  RC=$?
  if [ ! -s "$REPORT" ]; then no_output "trivy config" "$RC" "$WORK/trivy.err"
  else
    [ "$RC" -eq 0 ] || partial "trivy config" "$RC" "$WORK/trivy.err"
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("iac.sh: trivy config output is not valid JSON (" + e.message + ") — trivy findings NOT collected.\n"); process.exit(0); }
      if (!r || (r.SchemaVersion === undefined && !Array.isArray(r.Results))) { process.stderr.write("iac.sh: trivy config output has neither SchemaVersion nor Results (unexpected shape) — trivy findings NOT collected.\n"); process.exit(0); }
      for (const res of (r.Results || []))
        for (const m of (res.Misconfigurations || []))
          process.stdout.write(JSON.stringify({
            tool: "trivy-config", rule: m.ID || "iac",
            severity: (m.Severity||"medium").toLowerCase(),
            file: res.Target || "", resource: "",
            rationale: m.Title || "IaC misconfiguration — judge real exposure"
          }) + "\n");' "$REPORT" | redact_out
  fi
fi

if ! command -v checkov >/dev/null 2>&1 && ! command -v kics >/dev/null 2>&1 && ! command -v tfsec >/dev/null 2>&1 && ! command -v trivy >/dev/null 2>&1; then
  echo "tool not installed: checkov ('pip install checkov'), kics, tfsec ('brew install tfsec') or trivy. Reviewer should fall back to grepping for public resources, open SGs, IAM over-privilege." >&2
fi
exit 0
