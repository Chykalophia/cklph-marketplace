#!/bin/bash
# container.sh — OCI image + Dockerfile scanning recall for the container lens.
# Wraps Trivy image scan, Grype, dive (layer inspection). Falls back to hadolint
# for static Dockerfile linting if no image is built. Emits JSON lines. Exits 0 ALWAYS.
# Usage: container.sh <root> [image-name]
#   <image-name>: optional built image to scan; if absent, scans Dockerfiles statically
# Output schema per line: { tool, rule, severity, image, layer, package, cve, rationale } (hadolint rows add file, line)
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "container.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ARG="${1:-.}"
IMAGE="${2:-}"
# Resolve the target ONCE to an absolute path, so a relative root is not re-resolved after cd.
if ! TARGET="$(cd -- "$ARG" 2>/dev/null && pwd)"; then
  echo "container.sh: target not found: $ARG — nothing scanned." >&2
  exit 0
fi
guard_target "$TARGET"

# Every parser below is a node program: without node no scanner output can be read, so say so
# rather than let zero findings read as clean.
if ! command -v node >/dev/null 2>&1; then
  echo "container.sh: node not found — scanner output cannot be parsed; NO findings collected (this is not a clean scan)." >&2
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cklph-container.XXXXXX")" || { echo "container.sh: mktemp failed — nothing scanned." >&2; exit 0; }
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
enter_own_dir "$WORK" || { echo "container.sh: cannot use $WORK, nothing scanned." >&2; exit 0; }

no_output() {
  echo "container.sh: $1 failed (exit $2, no output): $(error_text < "$3") — zero $1 findings means the scan did not run, not that the image is clean." >&2
}
# rc_warn <tool> <exit-code> <stderr-file>: non-zero exit but a report was written — parse it, and
# say the scan may be partial (an empty report from a failed run is not a clean image).
rc_warn() {
  [ "$2" -eq 0 ] || echo "container.sh: $1 exited $2 but wrote a report: $(error_text < "$3") — its findings may be incomplete; zero $1 findings does not mean clean." >&2
}

# No guessing from `docker images`: the first local image is usually unrelated to the target repo,
# and its findings would be reported as this repo's.
SCAN_IMAGE="$IMAGE"
if [ -z "$SCAN_IMAGE" ]; then
  if command -v hadolint >/dev/null 2>&1; then
    echo "container.sh: no image named — image scan skipped; Dockerfiles are linted statically (hadolint). Pass the built image as the second argument to scan it." >&2
  else
    echo "container.sh: no image named and hadolint not installed — NOTHING scanned (no image scan, no Dockerfile lint). Zero findings is not a clean result." >&2
  fi
fi

if [ -n "$SCAN_IMAGE" ]; then
  if command -v trivy >/dev/null 2>&1; then
    REPORT="$WORK/trivy.json"
    trivy image --quiet --scanners vuln,secret --image-config-scanners misconfig,secret --format json "$SCAN_IMAGE" > "$REPORT" 2> "$WORK/trivy.err"
    RC=$?
    if [ ! -s "$REPORT" ]; then no_output "trivy image" "$RC" "$WORK/trivy.err"
    else
      rc_warn "trivy image" "$RC" "$WORK/trivy.err"
      node -e '
        let r;
        try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
        catch (e) { process.stderr.write("container.sh: trivy image output is not valid JSON (" + e.message + ") — trivy findings NOT collected.\n"); process.exit(0); }
        if (!r || (r.SchemaVersion === undefined && !Array.isArray(r.Results))) { process.stderr.write("container.sh: trivy image output has neither SchemaVersion nor Results (unexpected shape) — trivy findings NOT collected.\n"); process.exit(0); }
        const emit = (res, o) => process.stdout.write(JSON.stringify({ tool: "trivy-image", image: process.argv[2], layer: res.Target || "", package: "", cve: "", ...o }) + "\n");
        for (const res of (r.Results || [])) {
          for (const v of (res.Vulnerabilities || []))
            emit(res, { rule: v.VulnerabilityID || "vuln", severity: (v.Severity || "medium").toLowerCase(),
              package: v.PkgName, cve: v.VulnerabilityID || "",
              rationale: "Image vuln — judge reachability (is the vulnerable lib loaded at runtime?)" });
          for (const m of (res.Misconfigurations || []))
            emit(res, { rule: m.ID || "container-misconfig", severity: (m.Severity || "medium").toLowerCase(),
              rationale: m.Title || "Container misconfiguration" });
          // Rule and place only: Match and Code can carry the secret itself.
          for (const x of (res.Secrets || []))
            emit(res, { rule: "secret:" + (x.RuleID || "unknown"), severity: (x.Severity || "high").toLowerCase(),
              line: x.StartLine || 0, rationale: "Secret in the image (" + (x.Title || x.RuleID || "unknown type") + "), value withheld" });
        }' "$REPORT" "$SCAN_IMAGE" | redact_out
    fi
  fi

  if command -v grype >/dev/null 2>&1; then
    REPORT="$WORK/grype.json"
    grype "$SCAN_IMAGE" -o json --quiet > "$REPORT" 2> "$WORK/grype.err"
    RC=$?
    if [ ! -s "$REPORT" ]; then no_output grype "$RC" "$WORK/grype.err"
    else
      rc_warn grype "$RC" "$WORK/grype.err"
      node -e '
        let r;
        try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
        catch (e) { process.stderr.write("container.sh: grype output is not valid JSON (" + e.message + ") — grype findings NOT collected.\n"); process.exit(0); }
        if (!r || !Array.isArray(r.matches)) { process.stderr.write("container.sh: grype output has no matches array (unexpected shape) — grype findings NOT collected.\n"); process.exit(0); }
        for (const m of r.matches)
          process.stdout.write(JSON.stringify({
            tool: "grype-image", rule: m.vulnerability.id || "vuln",
            severity: (m.vulnerability.severity||"medium").toLowerCase(),
            image: process.argv[2], layer: "", package: m.artifact.name,
            cve: m.vulnerability.id || "",
            rationale: "Image vuln match — judge reachability"
          }) + "\n");' "$REPORT" "$SCAN_IMAGE" | redact_out
    fi
  fi

  # dive — layer inspection (secrets in layers, unnecessary files)
  if command -v dive >/dev/null 2>&1; then
    dive "$SCAN_IMAGE" --json 2> "$WORK/dive.err" | node -e '
      let raw=""; process.stdin.on("data",d=>raw+=d); process.stdin.on("end",()=>{
        let r={}; try{r=JSON.parse(raw);}catch(e){process.stderr.write("container.sh: dive output is not valid JSON ("+e.message+") — layer findings NOT collected.\n");return;}
        if (!r || !Array.isArray(r.layer)) { process.stderr.write("container.sh: dive output has no layer array (unexpected shape) — layer findings NOT collected.\n"); return; }
        for (const layer of r.layer)
          for (const f of (layer.layers?.[0]?.filesThatDidNotChangeInAnyOtherLayer||[]))
            if (/secret|key|token|\.env|credential/i.test(f.name))
              process.stdout.write(JSON.stringify({
                tool: "dive", rule: "container:secret-layer",
                severity: "high", image: "", layer: layer.index?.toString()||"",
                package: "", cve: "", rationale: "Potential secret in container layer: " + f.name
              }) + "\n");
      });' | redact_out || echo "container.sh: dive did not finish cleanly: $(error_text < "$WORK/dive.err")" >&2
  fi
fi

if command -v hadolint >/dev/null 2>&1; then
  note_inline_ignores container.sh hadolint 'hadolint[[:space:]]+(global[[:space:]]+)?ignore='
  find "$TARGET" -maxdepth 3 -iname 'Dockerfile*' -print0 2>/dev/null | while IFS= read -r -d '' F; do
    [ -f "$F" ] || continue
    hadolint -f json "$F" 2> "$WORK/hadolint.err" | node -e '
      let raw=""; process.stdin.on("data",d=>raw+=d); process.stdin.on("end",()=>{
        let arr;
        try { arr = JSON.parse(raw); }
        catch (e) { process.stderr.write("container.sh: hadolint output for " + process.argv[1] + " is not valid JSON (" + e.message + "; stderr: " + require("fs").readFileSync(process.argv[2], "utf8").slice(0, 300).trim() + ") — its findings NOT collected.\n"); return; }
        // hadolint levels → the FINDINGS_SCHEMA words
        const sev = { error: "medium", warning: "low", info: "low", style: "low" };
        if (!Array.isArray(arr)) { process.stderr.write("container.sh: hadolint output for " + process.argv[1] + " is not an array (unexpected shape) — its findings NOT collected.\n"); return; }
        for (const f of arr)
          process.stdout.write(JSON.stringify({
            tool: "hadolint", rule: f.code || "dockerfile-lint",
            severity: sev[String(f.level || "").toLowerCase()] || "low",
            file: f.file || process.argv[1], line: f.line || 0,
            image: "", layer: "", package: "", cve: "",
            rationale: f.message || "Dockerfile lint finding"
          }) + "\n");
      });' "$F" "$WORK/hadolint.err" | redact_out || true
  done
fi

if ! command -v trivy >/dev/null 2>&1 && ! command -v grype >/dev/null 2>&1 && ! command -v hadolint >/dev/null 2>&1; then
  echo "tool not installed: trivy, grype, or hadolint ('brew install hadolint'). Reviewer should fall back to reading Dockerfiles for root user, no healthcheck, unpinned base images." >&2
fi
exit 0
