#!/bin/bash
# Start a Ralph loop for the goal skill with fixed defaults.
#
# Usage: goal-start.sh [--max-iterations N] PROMPT...
#
# Finds the installed ralph-loop plugin through the plugin registry and runs its setup script with
# --completion-promise DONE and --max-iterations N (default 20). Run it from the session's working
# directory: Ralph's Stop hook reads .claude/ralph-loop.local.md relative to that directory.
#
# Exit 0 = loop started, 1 = Ralph missing, disabled or busy, 2 = usage error.

set -euo pipefail

PROMISE="DONE"
MAX=20
PROMPT=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --max-iterations)
            [[ $# -ge 2 ]] || { echo "goal: --max-iterations needs a number" >&2; exit 2; }
            MAX="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)
            PROMPT+=("$1"); shift ;;
    esac
done

if [[ ! "$MAX" =~ ^[1-9][0-9]*$ ]]; then
    echo "goal: --max-iterations must be a whole number above 0 (got '$MAX')" >&2
    exit 2
fi
if [[ ${#PROMPT[@]} -eq 0 ]] || [[ -z "${PROMPT[*]// /}" ]]; then
    echo "goal: no task given" >&2
    exit 2
fi

command -v jq >/dev/null || { echo "goal: jq is required (Ralph's Stop hook needs it too)" >&2; exit 1; }

CONFIG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
REGISTRY="$CONFIG/plugins/installed_plugins.json"
INSTALL_HINT="Install it with: claude plugin install ralph-loop@claude-plugins-official"

[[ -f "$REGISTRY" ]] || { echo "goal: no plugin registry at $REGISTRY. $INSTALL_HINT" >&2; exit 1; }

# One "key<TAB>installPath" line per installed ralph-loop entry, in registry order.
ENTRIES=$(jq -r '.plugins // {} | to_entries[]
    | select(.key | startswith("ralph-loop@"))
    | .key as $k | (.value[]?.installPath // empty) | "\($k)\t\(.)"' "$REGISTRY")

KEY=""; SETUP=""
while IFS=$'\t' read -r k path; do
    [[ -n "$k" ]] || continue
    if [[ -f "$path/scripts/setup-ralph-loop.sh" ]]; then KEY="$k"; SETUP="$path/scripts/setup-ralph-loop.sh"; break; fi
done <<< "$ENTRIES"

if [[ -z "$SETUP" ]]; then
    echo "goal: the ralph-loop plugin is not installed. $INSTALL_HINT" >&2
    exit 1
fi

# A disabled plugin's Stop hook never runs, so the loop would silently do nothing.
SETTINGS="$CONFIG/settings.json"
if [[ -f "$SETTINGS" ]]; then
    ENABLED=$(jq -r --arg k "$KEY" '.enabledPlugins[$k] | if . == null then "unset" else tostring end' "$SETTINGS")
    if [[ "$ENABLED" == "false" ]]; then
        echo "goal: $KEY is disabled, so its Stop hook will not run. Enable it with: claude plugin enable $KEY" >&2
        exit 1
    fi
fi

# The state file is per project; overwriting another session's file would hijack its loop.
STATE=".claude/ralph-loop.local.md"
if [[ -f "$STATE" ]]; then
    OWNER=$(sed -n '/^---$/,/^---$/{ /^session_id:/{ s/^session_id: *//; p; }; }' "$STATE")
    if [[ -n "$OWNER" ]] && [[ "$OWNER" != "${CLAUDE_CODE_SESSION_ID:-}" ]]; then
        echo "goal: another session ($OWNER) has a Ralph loop running in this directory. Finish or cancel it first (/cancel-ralph in that session), or delete $STATE if that session has ended." >&2
        exit 1
    fi
fi

exec "$SETUP" "${PROMPT[@]}" --completion-promise "$PROMISE" --max-iterations "$MAX"
