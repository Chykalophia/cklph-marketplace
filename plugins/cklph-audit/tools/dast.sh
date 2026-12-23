#!/bin/bash
# dast.sh — dynamic application security testing helper for the DAST phase.
# Boots the app via Docker Compose (or a local dev server), runs ZAP/Nuclei/ffuf,
# tears down. Emits JSON lines. Degrades gracefully. Exits 0 ALWAYS.
# Usage: dast.sh [--trust-repo-tools] <root> [target-url]
#   <target-url>: if provided, scans that URL directly (no boot).
#                 if absent, boots the repo's compose file, or with no compose file its
#                 `npm run dev` on a free port. Both run what the audited repo says on this machine
#                 (a compose file can mount any host path), so they need --trust-repo-tools.
#                 Only a port that this run booted is ever scanned: when the boot fails, nothing is.
# Output schema per line: { tool, rule, severity, url, method, param, evidence }
# Every scanner that is missing, fails or prints something unreadable is named on stderr: zero
# findings from it then means "did not scan", never "clean".
# Before any path is probed, soft404.mjs records the host's not-found baseline (paths that cannot
# exist) and prints it on stderr; ffuf hits whose response matches it are dropped as not found.
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
# shellcheck source=lib/untrusted-target.sh
. "$HERE/lib/untrusted-target.sh" || { echo "dast.sh: the plugin is incomplete, NOTHING was checked." >&2; exit 0; }
SCRIPT_DIR="$(cd -- "$HERE" && pwd)"
ARG="${1:-.}"
URL="${2:-}"
# Resolve the target ONCE to an absolute path, so a relative root is not re-resolved after cd.
if ! TARGET="$(cd -- "$ARG" 2>/dev/null && pwd)"; then
  echo "dast.sh: target not found: $ARG — nothing booted or scanned." >&2
  exit 0
fi
guard_target "$TARGET"

if ! command -v node >/dev/null 2>&1; then
  echo "dast.sh: node not found, so scanner output cannot be parsed. Nothing booted, NOT scanned." >&2
  exit 0
fi

WORK=""
COMPOSE_UP=false
COMPOSE_FILE=""
DEV_PID=""
ZAP_NET=""

compose() { docker compose -f "$COMPOSE_FILE" "$@" 2> "$WORK/compose.err" || docker-compose -f "$COMPOSE_FILE" "$@" 2>/dev/null; }

# Everything this run starts is stopped here, on any exit. The ZAP container goes before its
# network, which cannot be removed while a container is attached.
cleanup() {
  if [ -n "$ZAP_NET" ]; then
    docker rm -f "$ZAP_NET" >/dev/null 2>&1
    docker network rm "$ZAP_NET" >/dev/null 2>&1
  fi
  if [ "$COMPOSE_UP" = true ]; then
    compose down >/dev/null
    # By label, never `down -v`: that also deletes a volume the compose file names explicitly,
    # which can hold the user's own data.
    docker volume ls -q --filter "label=com.docker.compose.project=$COMPOSE_PROJECT_NAME" 2>/dev/null \
      | while IFS= read -r v; do docker volume rm "$v" >/dev/null 2>&1; done
  fi
  if [ -n "$DEV_PID" ]; then
    # The dev server leads its own process group (set -m below): stop npm and its children.
    kill -TERM -- "-$DEV_PID" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 -- "-$DEV_PID" 2>/dev/null || break; sleep 0.2; done
    kill -KILL -- "-$DEV_PID" 2>/dev/null
  fi
  [ -n "$WORK" ] && rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cklph-dast.XXXXXX")" || { echo "dast.sh: mktemp failed — nothing booted, NOT scanned." >&2; exit 0; }

not_scanned() { echo "dast.sh: $1 — NOT scanned. Zero findings says nothing about the app." >&2; exit 0; }
no_scan() { echo "dast.sh: $1 failed (exit $2) against $URL: $(head -c 300 "$3" | tr -d '\000') — zero $1 findings means the scan did not run, not that the target is clean." >&2; }

for f in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
  if [ -f "$TARGET/$f" ]; then COMPOSE_FILE="$TARGET/$f"; break; fi
done

# Any HTTP answer counts, an error page included. Without curl, an open port is the best signal.
answers() { # port
  if command -v curl >/dev/null 2>&1; then curl -s -o /dev/null --max-time 2 "http://localhost:$1"
  else (exec 3<>"/dev/tcp/localhost/$1") 2>/dev/null; fi
}
BOOT_TIMEOUT="${DAST_BOOT_TIMEOUT:-60}"
case "$BOOT_TIMEOUT" in ''|*[!0-9]*) echo "dast.sh: DAST_BOOT_TIMEOUT='$BOOT_TIMEOUT' is not a whole number of seconds, using 60." >&2; BOOT_TIMEOUT=60 ;; esac

# Boot the target, unless a URL was provided.
if [ -z "$URL" ]; then
  if [ -z "$COMPOSE_FILE" ] && [ ! -f "$TARGET/package.json" ]; then
    not_scanned "no compose file or package.json in $TARGET, so nothing was booted; pass the target URL as the second argument"
  fi
  if ! repo_tools_trusted; then
    needs_trust dast.sh "the running app (its compose file or dev server was not started)"
    not_scanned "nothing was booted; to scan without that, start the app yourself and pass its URL"
  fi
  if [ -n "$COMPOSE_FILE" ]; then
    # A project name of our own, so that `up` and `down` never touch a stack the user already runs
    # from the same file.
    export COMPOSE_PROJECT_NAME="cklph-dast-$$"
    COMPOSE_UP=true
    compose up -d >/dev/null || not_scanned "docker compose up failed for $COMPOSE_FILE: $(head -c 300 "$WORK/compose.err")"
    # The URL is the first host port PUBLISHED by the selected compose file (`docker compose
    # config --format json` normalizes ports to { target, published }). `docker compose port`
    # needs a service and a private port, so it cannot discover this.
    PORT="$(compose config --format json | node -e '
      let raw=""; process.stdin.on("data",d=>raw+=d); process.stdin.on("end",()=>{
        let c; try { c = JSON.parse(raw); } catch (e) { return; }
        for (const svc of Object.values((c && c.services) || {}))
          for (const p of ((svc && svc.ports) || [])) {
            const m = String((p && p.published) || "").match(/^\d+/);
            if (m) { process.stdout.write(m[0]); return; }
          }
      });' 2>/dev/null)"
    [ -n "$PORT" ] || not_scanned "no published port found in $COMPOSE_FILE (docker compose config), so there is no address to scan; pass the target URL as the second argument"
  else
    command -v npm >/dev/null 2>&1 || not_scanned "npm not found, the dev server cannot be started"
    PORT="$(node -e 'const s=require("net").createServer();s.listen(0,()=>{process.stdout.write(String(s.address().port));s.close();});')"
    [ -n "$PORT" ] || not_scanned "no free port for the dev server"
    # In its own process group (set -m), so cleanup can stop npm AND the server it spawns.
    set -m
    (cd "$TARGET" && PORT="$PORT" exec npm run dev) >/dev/null 2>&1 </dev/null &
    DEV_PID=$!
    set +m
  fi
  SECONDS=0
  until answers "$PORT"; do
    if [ -n "$DEV_PID" ] && ! kill -0 "$DEV_PID" 2>/dev/null; then not_scanned "the dev server exited before it answered"; fi
    [ "$SECONDS" -lt "$BOOT_TIMEOUT" ] || not_scanned "http://localhost:$PORT did not answer within ${BOOT_TIMEOUT}s of boot (a dev server must honour \$PORT; otherwise start it yourself and pass the URL)"
    sleep 1
  done
  URL="http://localhost:$PORT"
fi

enter_own_dir "$WORK" || not_scanned "cannot use $WORK"

# A 200 proves nothing on an app that serves its shell for every path, so record what a path that
# cannot exist looks like before any path is probed.
BASELINE_FILE="$WORK/baseline.json"
node "$SCRIPT_DIR/soft404.mjs" baseline "$URL" > "$BASELINE_FILE"
echo "dast.sh: not-found baseline: $(cat "$BASELINE_FILE")" >&2

# ZAP baseline scan
if command -v zap-cli >/dev/null 2>&1; then
  zap-cli quick-scan --scanner base -f json "$URL" > "$WORK/zap.json" 2> "$WORK/zap.err"
  ZAP_RC=$?
  # zap-cli exits 1 when it finds alerts, so a non-zero exit is a failure only without a report.
  if [ ! -s "$WORK/zap.json" ]; then no_scan zap-cli "$ZAP_RC" "$WORK/zap.err"
  else
    node -e '
      let arr;
      try { arr = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
      catch (e) { process.stderr.write("dast.sh: zap-cli output is not valid JSON (" + e.message + ") — ZAP findings NOT collected.\n"); process.exit(0); }
      if (!Array.isArray(arr)) { process.stderr.write("dast.sh: zap-cli output is not an array (unexpected shape) — ZAP findings NOT collected.\n"); process.exit(0); }
      const sev = { critical: "critical", high: "high", medium: "medium", low: "low", informational: "low" };
      for (const a of arr)
        process.stdout.write(JSON.stringify({
          tool: "zap", rule: a.pluginid || a.pluginId || "zap",
          severity: sev[String(a.riskdesc || a.risk || "").toLowerCase().split(" ")[0]] || "medium",
          url: a.url || "", method: a.method || "", param: a.param || "",
          evidence: a.msg || a.description || ""
        }) + "\n");' "$WORK/zap.json" | redact_out 300
  fi
elif command -v docker >/dev/null 2>&1; then
  # ZAP via Docker (zaproxy/zap-stable). Same isolation as exploit-runner.sh: a throwaway
  # user-defined bridge network, never --network=host, so the scanner does not share the
  # host's network namespace. The target is reached through the host gateway, so a localhost
  # URL is rewritten to host.docker.internal. On Linux a target bound only to 127.0.0.1 is then
  # unreachable: bind it to 0.0.0.0 (or the bridge address).
  # LIMIT (documented, not enforced): a bridge network does not firewall egress. The scanner
  # can still reach the internet and any port the host exposes on the gateway interface (and,
  # on Docker Desktop, the host's loopback services). Scan only a disposable target.
  # LIMIT: the scanner sends Host: host.docker.internal. A dev server with a host allowlist
  # (Vite's server.allowedHosts, for one) answers that with a rejection page, and ZAP scans the
  # rejection page. Allow host.docker.internal there, or pass a URL the bridge reaches as-is.
  ZAP_URL="$(from_container "$URL")"
  # zap-baseline.py writes -J reports only under /zap/wrk, and refuses to run when it is not
  # mounted. The zap user (uid 1000) must be able to write there, so the mounted dir is
  # world-writable; it sits inside a private (0700) dir so no other local user can reach it.
  ZAP_WRK="$WORK/zap"
  if ! mkdir "$ZAP_WRK" || ! chmod 777 "$ZAP_WRK"; then
    echo "dast.sh: could not create a dir for the ZAP report. ZAP did NOT run." >&2
  else
    ZAP_NET="cklph-dast-$$-$RANDOM"
    if docker network create --driver bridge "$ZAP_NET" >/dev/null 2>&1; then
      # Exit codes: 0 pass, 1 FAIL alerts, 2 WARN alerts, 3 other failure. Run in the background
      # and wait, so a signal is handled at once instead of after the scan finishes.
      docker run --rm --name "$ZAP_NET" --network "$ZAP_NET" \
        --add-host=host.docker.internal:host-gateway \
        -v "$ZAP_WRK:/zap/wrk:rw" \
        zaproxy/zap-stable:latest \
        zap-baseline.py -t "$ZAP_URL" -J report.json >/dev/null 2>&1 &
      wait $!
      ZAP_RC=$?
      if [ ! -s "$ZAP_WRK/report.json" ] || [ "$ZAP_RC" -gt 2 ]; then
        echo "ZAP scan failed (exit $ZAP_RC, report $([ -s "$ZAP_WRK/report.json" ] && echo present || echo missing)) against $ZAP_URL: zero ZAP findings means the scan did not run, not that the target is clean." >&2
      fi
      # riskcode is "0".."3"; map it to FINDINGS_SCHEMA's words. The schema has no "info", so
      # ZAP's informational alerts (0) become low. evidence is the alert name plus the matched
      # request/response string (or ZAP's per-instance note when there is none, e.g. a missing
      # header), not the generic rule description.
      [ -s "$ZAP_WRK/report.json" ] && node -e '
        let r;
        try { r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); }
        catch (e) { process.stderr.write("dast.sh: ZAP report is not valid JSON (" + e.message + ") — ZAP findings NOT collected.\n"); process.exit(0); }
        const sites = r && (Array.isArray(r.site) ? r.site : r.site ? [r.site] : null);
        if (!sites) { process.stderr.write("dast.sh: ZAP report has no site list (unexpected shape) — ZAP findings NOT collected.\n"); process.exit(0); }
        const sev={"3":"high","2":"medium","1":"low","0":"low"};
        for (const s of sites)
          for (const a of (s.alerts||[])) {
            const i = a.instances?.[0] || {};
            const detail = i.evidence || i.otherinfo || a.otherinfo || "";
            process.stdout.write(JSON.stringify({
              tool: "zap", rule: a.pluginid || "zap", severity: sev[a.riskcode] || "medium",
              url: i.uri || "", method: i.method || "", param: i.param || "",
              evidence: (a.name || a.alert || "") + (detail ? ": " + detail : "")
            }) + "\n");
          }' "$ZAP_WRK/report.json" | redact_out 300
    else
      echo "could not create an isolated docker network; refusing to fall back to host networking. ZAP did NOT run." >&2
    fi
  fi
else
  echo "tool not installed: zap-cli or docker (for ZAP) — the ZAP scan did NOT run." >&2
fi

# Nuclei (template-based scanning)
if command -v nuclei >/dev/null 2>&1; then
  nuclei -u "$URL" -jsonl -silent > "$WORK/nuclei.jsonl" 2> "$WORK/nuclei.err"
  NUCLEI_RC=$?
  [ "$NUCLEI_RC" -eq 0 ] || no_scan nuclei "$NUCLEI_RC" "$WORK/nuclei.err"
  node -e '
    let bad = 0;
    for (const line of require("fs").readFileSync(process.argv[1], "utf8").split("\n")) {
      if (!line.trim()) continue;
      let r; try { r = JSON.parse(line); } catch (e) { bad++; continue; }
      if (!r || !r["template-id"]) { bad++; continue; }
      const s = String(r.info?.severity || "").toLowerCase();
      process.stdout.write(JSON.stringify({
        tool: "nuclei", rule: r["template-id"],
        severity: ["critical", "high", "medium", "low"].includes(s) ? s : s === "info" ? "low" : "medium",
        url: r["matched-at"] || r.host || "", method: "", param: "",
        evidence: r["matcher-name"] || r["template-id"]
      }) + "\n");
    }
    if (bad) process.stderr.write("dast.sh: " + bad + " nuclei output line(s) were not findings in JSON — those were NOT collected.\n");' "$WORK/nuclei.jsonl" | redact_out 300
else
  echo "tool not installed: nuclei ('brew install nuclei') — the template scan did NOT run." >&2
fi

# ffuf (content discovery, quick)
if command -v ffuf >/dev/null 2>&1; then
  # minimal common-paths discovery. -json prints one JSON object per hit (plain -s prints bare
  # words, which the parser cannot read). The evidence uses url + status, not input.FUZZ, which
  # ffuf's -json stream may base64-encode.
  # The exit code is checked on its own: a crash or refused connection prints nothing, which the
  # parser alone would read as "no paths found".
  FFUF_OUT="$(printf '%s\n' admin .git .env backup config api debug graphql wp-admin phpinfo \
    | ffuf -u "$URL/FUZZ" -w /dev/stdin -mc 200,301,401,403 -json 2> "$WORK/ffuf.err")"
  FFUF_RC=$?
  [ "$FFUF_RC" -eq 0 ] || no_scan ffuf "$FFUF_RC" "$WORK/ffuf.err"
  if [ -n "$FFUF_OUT" ]; then
    node -e 'let raw="";process.stdin.on("data",d=>raw+=d);process.stdin.on("end",()=>{
      let bad=0;
      for(const line of raw.split("\n")){
        if(!line.trim())continue; let r;try{r=JSON.parse(line);}catch{bad++;continue;}
        process.stdout.write(JSON.stringify({
          tool:"ffuf",rule:"content-discovery",severity:"low",
          url:r.url||"",method:"GET",param:"",evidence:"Discovered: "+(r.url||"")+(r.status?" (HTTP "+r.status+")":"")
        })+"\n");}
      if(bad) process.stderr.write("dast.sh: "+bad+" ffuf output line(s) were not JSON — those hits were NOT collected.\n");})' <<<"$FFUF_OUT" \
      | node "$SCRIPT_DIR/soft404.mjs" filter "$BASELINE_FILE" | redact_out 300
  fi
else
  echo "tool not installed: ffuf ('brew install ffuf') — content discovery did NOT run." >&2
fi
exit 0
