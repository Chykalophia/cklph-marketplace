#!/bin/bash
# k8s.sh — Kubernetes manifest scanning recall for the k8s lens.
# Wraps Kubescape, kube-bench, kube-hunter. Emits JSON lines. Degrades gracefully. Exits 0 ALWAYS.
# Usage: k8s.sh <root>
# Output schema per line: { tool, rule, severity, file, resource, namespace, rationale }
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "k8s.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ARG="${1:-.}"
# Resolve the target ONCE to an absolute path, so a relative root is not re-resolved after cd.
if ! TARGET="$(cd -- "$ARG" 2>/dev/null && pwd)"; then
  echo "k8s.sh: target not found: $ARG — nothing scanned." >&2
  exit 0
fi
guard_target "$TARGET"

# Every parser below is a node program: without node no scanner output can be read, so say so
# rather than let zero findings read as clean.
if ! command -v node >/dev/null 2>&1; then
  echo "k8s.sh: node not found — scanner output cannot be parsed; NO findings collected (this is not a clean scan)." >&2
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cklph-k8s.XXXXXX")" || { echo "k8s.sh: mktemp failed — nothing scanned." >&2; exit 0; }
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
enter_own_dir "$WORK" || { echo "k8s.sh: cannot use $WORK, nothing scanned." >&2; exit 0; }

# partial <tool> <exit-code> <stderr-file>: a report exists, but the scanner says that it failed.
partial() {
  [ "$2" -eq 0 ] || echo "k8s.sh: $1 exited $2 but wrote a report: $(error_text < "$3") — its findings may be incomplete; zero $1 findings does not mean clean." >&2
}
no_output() {
  echo "k8s.sh: $1 failed (exit $2, no output): $(error_text < "$3") — zero $1 findings means the scan did not run, not that the manifests are clean." >&2
}

# Find K8s manifest files (yaml with k8s-ish resources, Helm templates, kustomize)
find_k8s_files() {
  find "$TARGET" \
    \( -name node_modules -o -name .git -o -name vendor \) -prune \
    -o -type f \( -name '*.yaml' -o -name '*.yml' \) -print0 2>/dev/null \
    | while IFS= read -r -d '' f; do
      if grep -qE '^(kind|apiVersion):' "$f" 2>/dev/null; then printf '%s\0' "$f"; fi
    done
}

K8S_DIR=""
K8S_FILES="$WORK/manifest-list"
find_k8s_files > "$K8S_FILES"
if [ -s "$K8S_FILES" ]; then
  K8S_DIR="$WORK/manifests"
  if mkdir "$K8S_DIR"; then
    # Keep each file's repo path: two deployment.yaml files must not overwrite each other.
    STAGE_FAILED=0
    while IFS= read -r -d '' f; do
      REL="${f#"$TARGET"/}"
      { mkdir -p "$K8S_DIR/$(dirname "$REL")" && cp "$f" "$K8S_DIR/$REL"; } 2>/dev/null || STAGE_FAILED=$((STAGE_FAILED + 1))
    done < "$K8S_FILES"
    [ "$STAGE_FAILED" -eq 0 ] || echo "k8s.sh: $STAGE_FAILED manifest(s) could not be staged — kubescape did NOT scan those." >&2
  else
    K8S_DIR=""
    echo "k8s.sh: could not stage the manifests in $WORK — kubescape not run; zero kubescape findings means nothing was scanned." >&2
  fi
fi

if command -v kubescape >/dev/null 2>&1 && [ -n "$K8S_DIR" ]; then
  REPORT="$WORK/kubescape.json"
  kubescape scan framework nsa "$K8S_DIR" --format json --output "$REPORT" --quiet >/dev/null 2> "$WORK/kubescape.err"
  RC=$?
  if [ ! -s "$REPORT" ]; then no_output kubescape "$RC" "$WORK/kubescape.err"
  else
    partial kubescape "$RC" "$WORK/kubescape.err"
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("k8s.sh: kubescape output is not valid JSON (" + e.message + ") — kubescape findings NOT collected.\n"); process.exit(0); }
      if (!r || !Array.isArray(r.results)) { process.stderr.write("k8s.sh: kubescape output has no results array (unexpected shape) — kubescape findings NOT collected.\n"); process.exit(0); }
      const staged = process.argv[2] + "/";
      const strip = (f) => { const i = String(f || "").indexOf(staged); return i < 0 ? String(f || "") : f.slice(i + staged.length); };
      const emit = (o) => process.stdout.write(JSON.stringify({ tool: "kubescape", ...o }) + "\n");
      const byId = new Map((r.resources || []).map(x => [x.resourceID, x]));
      const controls = (r.summaryDetails && r.summaryDetails.controls) || {};
      // Kubescape scores a control 0 to 10 and derives its severity words from these bounds.
      const sevOf = (c) => {
        const word = String((c && c.severity) || "").toLowerCase();
        if (["critical", "high", "medium", "low"].includes(word)) return word;
        const n = Number(c && c.scoreFactor);
        return !(n > 0) ? "medium" : n >= 9 ? "critical" : n >= 7 ? "high" : n >= 4 ? "medium" : "low";
      };
      let unknown = 0;
      for (const res of r.results) {
        if (Array.isArray(res.controls)) {
          const hit = byId.get(res.resourceID) || {};
          const src = hit.source || {};
          const meta = (hit.object && hit.object.metadata) || {};
          for (const c of res.controls)
            if (/fail/i.test((c.status && c.status.status) || c.status || ""))
              emit({ rule: c.controlID || "k8s", severity: sevOf(controls[c.controlID]),
                file: strip(src.relativePath || src.path), resource: meta.name || res.resourceID || "",
                namespace: meta.namespace || "", rationale: c.name || "K8s security finding — judge real cluster risk" });
        } else if (Array.isArray(res.assessmentTests)) {
          for (const ac of res.assessmentTests)
            for (const ar of (ac.testResults || []))
              if (ar.status && /fail/i.test(ar.status.status))
                emit({ rule: ac.testName || "k8s", severity: (ac.severity || "medium").toLowerCase(),
                  file: strip(res.objectMetadata?.file), resource: res.objectMetadata?.name || "",
                  namespace: res.objectMetadata?.namespace || "",
                  rationale: ac.testDescription || "K8s security finding — judge real cluster risk" });
        } else unknown++;
      }
      if (unknown) process.stderr.write("k8s.sh: " + unknown + " kubescape result(s) have neither controls nor assessmentTests (unexpected shape) — those were NOT collected.\n");' "$REPORT" "$K8S_DIR" | redact_out
  fi
fi

# kube-bench runs the shell commands in ./cfg when that directory exists: it must not start in the target.
if command -v kube-bench >/dev/null 2>&1; then
  REPORT="$WORK/kube-bench.json"
  kube-bench --json --outputfile "$REPORT" run >/dev/null 2> "$WORK/kube-bench.err"
  RC=$?
  if [ ! -s "$REPORT" ]; then no_output kube-bench "$RC" "$WORK/kube-bench.err"
  else
    partial kube-bench "$RC" "$WORK/kube-bench.err"
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("k8s.sh: kube-bench output is not valid JSON (" + e.message + ") — kube-bench findings NOT collected.\n"); process.exit(0); }
      if (!r || !Array.isArray(r.Controls)) { process.stderr.write("k8s.sh: kube-bench output has no Controls array (unexpected shape) — kube-bench findings NOT collected.\n"); process.exit(0); }
      for (const ctrl of r.Controls)
        for (const test of (ctrl.tests || []))
          for (const res of (test.results || []))
            if (/fail/i.test(res.status))
              process.stdout.write(JSON.stringify({
                tool: "kube-bench", rule: test.test_number || "cis-k8s",
                severity: "medium", file: "", resource: ctrl.node_type || "",
                namespace: "",
                rationale: res.test_desc || "CIS Kubernetes Benchmark failure"
              }) + "\n");' "$REPORT" | redact_out
  fi
fi

if command -v kube-hunter >/dev/null 2>&1; then
  kube-hunter scan --report json > "$WORK/kube-hunter.json" 2> "$WORK/kube-hunter.err"
  RC=$?
  if [ ! -s "$WORK/kube-hunter.json" ]; then no_output kube-hunter "$RC" "$WORK/kube-hunter.err"
  else
    partial kube-hunter "$RC" "$WORK/kube-hunter.err"
    node -e '
      let r;
      try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("k8s.sh: kube-hunter output is not valid JSON (" + e.message + ") — kube-hunter findings NOT collected.\n"); process.exit(0); }
      const list = Array.isArray(r) ? r : r && r.vulnerabilities;
      if (!Array.isArray(list)) { process.stderr.write("k8s.sh: kube-hunter output has no vulnerabilities array (unexpected shape) — kube-hunter findings NOT collected.\n"); process.exit(0); }
      for (const v of list)
        process.stdout.write(JSON.stringify({
          tool: "kube-hunter", rule: v.vulnerability || "k8s-recon",
          severity: (v.severity||"medium").toLowerCase(),
          file: "", resource: v.location || "", namespace: "",
          rationale: v.description || "K8s recon finding — verify cluster exposure"
        }) + "\n");' "$WORK/kube-hunter.json" | redact_out
  fi
fi

if [ ! -s "$K8S_FILES" ]; then
  echo "k8s.sh: no Kubernetes manifests (YAML with kind:/apiVersion:) under $TARGET — kubescape not run." >&2
fi

if ! command -v kubescape >/dev/null 2>&1 && ! command -v kube-bench >/dev/null 2>&1; then
  echo "tool not installed: kubescape ('brew install kubescape') or kube-bench. Reviewer should fall back to grepping for privileged: true, hostPath, cluster-admin, missing networkPolicy." >&2
fi
exit 0
