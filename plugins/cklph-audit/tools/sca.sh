#!/bin/bash
# sca.sh — software-composition-analysis (dependency vulnerability) recall for the SCA lens.
# Wraps Trivy, Grype, Syft, OSV-Scanner. Emits JSON lines on stdout. Degrades gracefully —
# if a tool is missing it skips it; if ALL are missing it warns on stderr and the reviewer
# falls back to reasoning. Exits 0 ALWAYS.
# A scanner that fails, or whose output cannot be parsed, is reported on stderr: zero findings
# on stdout then means "did not scan", never "clean".
# Usage: sca.sh <root> [ecosystem]
#   <ecosystem>: reserved (npm|pip|gem|maven|composer|go|cargo|nuget) — accepted but NOT applied
#                yet; every ecosystem found under <root> is scanned
# Output schema per line: { tool, rule, severity, package, version, fixedVersion, cve, rationale }
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "sca.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ARG="${1:-.}"
ECO="${2:-}"
# Resolve the target ONCE to an absolute path, so a relative root is not re-resolved after cd.
if ! TARGET="$(cd -- "$ARG" 2>/dev/null && pwd)"; then
  echo "sca.sh: target not found: $ARG — nothing scanned." >&2
  exit 0
fi
guard_target "$TARGET"

# Every parser below is a node program: without node no report can be read, so say so rather
# than let zero findings read as clean.
if ! command -v node >/dev/null 2>&1; then
  echo "sca.sh: node not found — scanner output cannot be parsed; NO findings collected (this is not a clean scan)." >&2
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cklph-sca.XXXXXX")" || { echo "sca.sh: mktemp failed — nothing scanned." >&2; exit 0; }
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
enter_own_dir "$WORK" || { echo "sca.sh: cannot use $WORK, nothing scanned." >&2; exit 0; }

# no_output <tool> <exit-code> <stderr-file>: a scanner wrote nothing — say so, never imply clean.
no_output() {
  echo "sca.sh: $1 failed (exit $2, no output): $(error_text < "$3") — zero $1 findings means the scan did not run, not that the dependencies are clean." >&2
}
# rc_warn <tool> <exit-code> <stderr-file>: a scanner exited non-zero yet wrote a report — parse it,
# but say the scan may be partial (an empty report from a failed run is not "no vulnerabilities").
rc_warn() {
  [ "$2" -eq 0 ] || echo "sca.sh: $1 exited $2 but wrote a report: $(error_text < "$3") — its findings may be incomplete; zero $1 findings does not mean clean." >&2
}

if command -v trivy >/dev/null 2>&1; then
  REPORT="$WORK/trivy.json"
  trivy fs --quiet --format json --scanners vuln "$TARGET" --output "$REPORT" >/dev/null 2> "$WORK/trivy.err"
  RC=$?
  if [ ! -s "$REPORT" ]; then no_output trivy "$RC" "$WORK/trivy.err"
  else
    rc_warn trivy "$RC" "$WORK/trivy.err"
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("sca.sh: trivy output is not valid JSON (" + e.message + ") — trivy findings NOT collected.\n"); process.exit(0); }
      // trivy omits Results when nothing was found, but always writes SchemaVersion
      if (!r || typeof r !== "object" || (r.Results === undefined ? !("SchemaVersion" in r) : !Array.isArray(r.Results))) { process.stderr.write("sca.sh: trivy output is not a trivy report (no SchemaVersion/Results) — trivy findings NOT collected.\n"); process.exit(0); }
      for (const res of (r.Results || []))
        for (const v of (res.Vulnerabilities || []))
          process.stdout.write(JSON.stringify({
            tool: "trivy", rule: v.VulnerabilityID || "vuln",
            severity: (v.Severity||"medium").toLowerCase(),
            package: v.PkgName, version: v.InstalledVersion,
            fixedVersion: (v.FixedVersion||"").toString(),
            cve: v.VulnerabilityID || "", file: res.Target || "",
            rationale: "Vulnerable dependency — judge reachability (is the vulnerable function called?)"
          }) + "\n");' "$REPORT" | redact_out
  fi
fi

if command -v grype >/dev/null 2>&1; then
  REPORT="$WORK/grype.json"
  grype dir:"$TARGET" -o json --quiet > "$REPORT" 2> "$WORK/grype.err"
  RC=$?
  if [ ! -s "$REPORT" ]; then no_output grype "$RC" "$WORK/grype.err"
  else
    rc_warn grype "$RC" "$WORK/grype.err"
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("sca.sh: grype output is not valid JSON (" + e.message + ") — grype findings NOT collected.\n"); process.exit(0); }
      if (!r || !Array.isArray(r.matches)) { process.stderr.write("sca.sh: grype output has no matches array (unexpected shape) — grype findings NOT collected.\n"); process.exit(0); }
      for (const m of r.matches)
        process.stdout.write(JSON.stringify({
          tool: "grype", rule: m.vulnerability.id || "vuln",
          severity: (m.vulnerability.severity||"medium").toLowerCase(),
          package: m.artifact.name, version: m.artifact.version || "",
          fixedVersion: (m.vulnerability.fix&&m.vulnerability.fix.versions ? m.vulnerability.fix.versions.join(",") : ""),
          cve: m.vulnerability.id || "",
          rationale: "Grype match — verify the vulnerable code path is actually reachable"
        }) + "\n");' "$REPORT" | redact_out
  fi
fi

# JSON shape: { results: [ { source: { path, type }, packages: [ { package: { name, version,
# ecosystem }, vulnerabilities: [ OSV entries ], groups: [ { ids, max_severity } ] } ] } ] }.
# Exit codes: 0 no vulns, 1 vulns found, 128 no package sources found, other = error.
# The top-level form (no `scan` subcommand) is accepted by both v1 and v2.
if command -v osv-scanner >/dev/null 2>&1; then
  REPORT="$WORK/osv.json"
  # An osv-scanner.toml next to a lockfile can ignore its vulnerabilities. An explicit config replaces them all.
  : > "$WORK/osv-scanner.toml"
  osv-scanner --format json --config "$WORK/osv-scanner.toml" --recursive "$TARGET" > "$REPORT" 2> "$WORK/osv.err"
  RC=$?
  if [ "$RC" -eq 128 ]; then
    echo "sca.sh: osv-scanner found no lockfile/manifest it can read under $TARGET — no OSV findings, nothing was scanned." >&2
  elif [ "$RC" -gt 1 ] || [ ! -s "$REPORT" ]; then no_output osv-scanner "$RC" "$WORK/osv.err"
  else
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("sca.sh: osv-scanner output is not valid JSON (" + e.message + ") — osv-scanner findings NOT collected.\n"); process.exit(0); }
      if (!Array.isArray(r.results)) { process.stderr.write("sca.sh: osv-scanner output has no results array (unexpected shape) — osv-scanner findings NOT collected.\n"); process.exit(0); }
      const cvss = (s) => { const n = parseFloat(s); if (isNaN(n)) return ""; return n >= 9 ? "critical" : n >= 7 ? "high" : n >= 4 ? "medium" : "low"; };
      const word = (s) => { s = String(s || "").toLowerCase(); return s === "moderate" ? "medium" : (["critical", "high", "medium", "low"].includes(s) ? s : ""); };
      for (const src of r.results)
        for (const p of (src.packages || [])) {
          const pkg = p.package || {};
          const groupSev = new Map();
          for (const g of (p.groups || [])) for (const id of (g.ids || [])) groupSev.set(id, g.max_severity);
          for (const v of (p.vulnerabilities || [])) {
            const fixed = [];
            for (const a of (v.affected || [])) {
              if (a.package && pkg.name && a.package.name !== pkg.name) continue;
              for (const rg of (a.ranges || [])) for (const ev of (rg.events || [])) if (ev.fixed) fixed.push(ev.fixed);
            }
            const cve = [v.id, ...(v.aliases || [])].find(x => /^CVE-/.test(x || "")) || v.id || "";
            process.stdout.write(JSON.stringify({
              tool: "osv-scanner", rule: v.id || "vuln",
              severity: cvss(groupSev.get(v.id)) || word(v.database_specific && v.database_specific.severity) || "medium",
              package: pkg.name || "", version: pkg.version || "",
              fixedVersion: [...new Set(fixed)].join(","), cve,
              file: (src.source && src.source.path) || "",
              rationale: "OSV match — verify reachability of the vulnerable function"
            }) + "\n");
          }
        }' "$REPORT" | redact_out
  fi
fi

if command -v syft >/dev/null 2>&1; then
  REPORT="$WORK/syft.json"
  syft dir:"$TARGET" -o json --quiet > "$REPORT" 2> "$WORK/syft.err"
  RC=$?
  if [ ! -s "$REPORT" ]; then no_output syft "$RC" "$WORK/syft.err"
  else
    rc_warn syft "$RC" "$WORK/syft.err"
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("sca.sh: syft output is not valid JSON (" + e.message + ") — SBOM entries NOT collected.\n"); process.exit(0); }
      if (!r || !Array.isArray(r.artifacts)) { process.stderr.write("sca.sh: syft output has no artifacts array (unexpected shape) — SBOM entries NOT collected.\n"); process.exit(0); }
      for (const a of r.artifacts)
        if (a.type && /lang|package/i.test(a.type))
          process.stdout.write(JSON.stringify({
            tool: "syft", rule: "sbom:dependency", severity: "low",
            package: a.name, version: a.version || "", fixedVersion: "", cve: "",
            rationale: "SBOM entry — review for abandoned/malicious/typosquat packages"
          }) + "\n");' "$REPORT" | redact_out
  fi
fi

if ! command -v trivy >/dev/null 2>&1 && ! command -v grype >/dev/null 2>&1 && ! command -v osv-scanner >/dev/null 2>&1; then
  echo "tool not installed: trivy ('brew install trivy'), grype ('brew install grype'), or osv-scanner ('brew install osv-scanner'). Reviewer should fall back to reasoning over lockfile/manifest deps." >&2
fi
: "$ECO"   # reserved: the ecosystem filter is not applied yet — every ecosystem is scanned
exit 0
