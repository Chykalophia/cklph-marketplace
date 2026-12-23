#!/usr/bin/env bash
# Fail when a tracked file holds something shaped like a live credential. Needs only git.
#
#   bash scripts/scan-credentials.sh            scan every tracked file in the working tree
#   bash scripts/scan-credentials.sh --staged   scan the index: what the next commit holds
#   bash scripts/scan-credentials.sh --help
#
# Prints file:line only, because printing the match would copy the secret into a CI log.
# Exit 0 clean, 1 a hit, 2 the scan could not run. It knows the key formats below, not every secret:
# GitHub secret scanning with push protection is the wider net.
set -uo pipefail
case "${1:-}" in
  -h|--help) awk 'NR > 1 && !/^#/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0"; exit 0 ;;
  ""|--staged) ;;
  *) echo "scan-credentials: unknown argument: $1" >&2; exit 2 ;;
esac

# PostHog phc_ project keys are public by design, so they are not matched.
RE='sk-ant-[A-Za-z0-9_-]{20,}|sk-(proj|svcacct|admin)-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{40,}'
RE="$RE|[sr]k_live_[A-Za-z0-9]{16,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}"
RE="$RE|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|-----BEGIN [A-Z ]*PRIVATE KEY-----"

top=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "scan-credentials: not a git checkout" >&2; exit 2; }
args=(-naoE --no-color)
[ "${1:-}" = --staged ] && args+=(--cached)
found=$(git -C "$top" grep "${args[@]}" -e "$RE"); rc=$?
case $rc in
  0) ;;
  1) exit 0 ;;
  *) echo "scan-credentials: FAILED: git grep exited $rc, so nothing was checked" >&2; exit 2 ;;
esac
# AWS's own documentation key is the one value that is safe to keep in a test or an example.
hits=$(printf '%s\n' "$found" | grep -v ':AKIAIOSFODNN7EXAMPLE$' | cut -d: -f1,2 | sort -u)
[ -z "$hits" ] && exit 0
echo "Possible credentials in tracked files (file:line):"
printf '%s\n' "$hits"
exit 1
