#!/bin/bash
# git-hotspots.sh — git-history churn × complexity analysis for riskScore enrichment (T3.1).
# A snapshot audit structurally cannot see temporal instability; this tool reveals which
# files are churned most + which have high complexity + co-change partners. Emits JSON lines.
# Exits 0 ALWAYS. Usage: git-hotspots.sh <root> [months]
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "git-hotspots.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
ROOT="${1:-.}"
guard_target "$ROOT"
MONTHS="${2:-3}"
if ! cd -- "$ROOT" 2>/dev/null; then
  echo "git-hotspots.sh: target not found: $ROOT, nothing analysed." >&2
  exit 0
fi

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "not a git repo — git-history hotspots unavailable" >&2
  exit 0
fi

if ! command -v node >/dev/null 2>&1; then
  echo "git-hotspots.sh: node not found, so the git log cannot be read. Hotspots NOT CHECKED." >&2
  exit 0
fi

SINCE_DATE="$(date -v-${MONTHS}m +%Y-%m-%d 2>/dev/null || date -d "$MONTHS months ago" +%Y-%m-%d 2>/dev/null || echo "1970-01-01")"

# --relative keeps the paths readable from here and limits both lists to the target. The log is read as a
# stream, because it can be larger than the disk has room for.
ERR="$(mktemp "${TMPDIR:-/tmp}/cklph-hotspots.XXXXXX")" || { echo "git-hotspots.sh: mktemp failed, history NOT CHECKED." >&2; exit 0; }
trap 'rm -f "$ERR"' EXIT
git log -z --since="$SINCE_DATE" --relative --name-only --format="%x00%H" -- . 2> "$ERR" | node -e '
  const fs = require("fs"), path = require("path");
  const months = process.argv[1], root = fs.realpathSync(".");
  // A commit this wide is an import or a format run and says nothing about coupling.
  const MAX_FILES = 200, MAX_PAIRS = 2000000;
  const churn = new Map(), pairs = new Map();
  let files = [], wide = 0, full = false;
  const endCommit = () => {
    if (files.length > MAX_FILES) wide++;
    else for (let i = 0; i < files.length; i++) for (let j = i + 1; j < files.length; j++) {
      const key = [files[i], files[j]].sort().join("\0");
      if (pairs.has(key) || pairs.size < MAX_PAIRS) pairs.set(key, (pairs.get(key) || 0) + 1); else full = true;
    }
    files = [];
  };
  // An empty field starts a commit and its hash follows. A line break separates the hash from the names.
  let hashNext = false, first = false;
  const field = (f) => {
    if (f === "") { endCommit(); hashNext = true; return; }
    if (hashNext) { hashNext = false; first = true; return; }
    if (first) { f = f.replace(/^\n/, ""); first = false; }
    files.push(f); churn.set(f, (churn.get(f) || 0) + 1);
  };
  // Lines stand in for complexity. A path that goes through a symlink can lead out of the repo.
  const lines = (f) => {
    try {
      const p = path.join(root, f);
      return fs.realpathSync(p) === p && fs.statSync(p).isFile() ? fs.readFileSync(p).reduce((n, b) => n + (b === 10), 0) : 0;
    } catch { return 0; }
  };
  const emit = (o) => process.stdout.write(JSON.stringify(o) + "\n");
  let rest = "";
  process.stdin.setEncoding("utf8").on("data", (d) => {
    const parts = (rest + d).split("\0");
    rest = parts.pop();
    parts.forEach(field);
  }).on("end", () => {
    endCommit();
    if (wide) process.stderr.write("git-hotspots.sh: " + wide + " commit(s) touch more than " + MAX_FILES + " files each and were left out of the co-change list.\n");
    if (full) process.stderr.write("git-hotspots.sh: more than " + MAX_PAIRS + " file pairs, so the co-change list is incomplete.\n");
    for (const [file, n] of [...churn].sort((a, b) => b[1] - a[1]).slice(0, 30)) emit({
      tool: "git-churn", rule: "hotspot:churn", severity: n > 10 ? "high" : n > 5 ? "medium" : "low",
      file, churn: n, complexity: lines(file),
      rationale: "High-churn file, touched " + n + " times in the last " + months + " months; audit deeper"
    });
    for (const [pair, n] of [...pairs].filter(([, v]) => v >= 3).sort((a, b) => b[1] - a[1]).slice(0, 15)) emit({
      tool: "git-coupling", rule: "hotspot:co-change", severity: n >= 5 ? "medium" : "low",
      file: pair.split("\0")[0], coChangedWith: pair.split("\0")[1], churn: n,
      rationale: "Co-change: these files changed together " + n + " times. Changing one without the other may be a risk"
    });
  });' "$MONTHS" | redact_out
RC=("${PIPESTATUS[@]}")
if [ "${RC[0]}" -ne 0 ]; then
  echo "git-hotspots.sh: git log failed (exit ${RC[0]}): $(error_text < "$ERR"). Hotspots NOT CHECKED, or only from part of the history." >&2
elif [ "${RC[1]}" -ne 0 ]; then
  echo "git-hotspots.sh: the git log could not be read to the end. Hotspots NOT CHECKED." >&2
fi
exit 0
