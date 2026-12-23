#!/bin/bash
# Start a Ralph loop for the goal skill with fixed defaults.
#
# Usage: goal-start.sh [--max-iterations N] PROMPT...
#        goal-start.sh [--max-iterations N] <<'CKLPH_GOAL_PROMPT_END'   (stdin, literal; pick another end line if the prompt has it)
#
# Runs the official ralph-loop plugin's setup script with --completion-promise DONE and
# --max-iterations N (default 20). Run it from the session's working directory: Ralph's Stop
# hook reads .claude/ralph-loop.local.md relative to that directory.
#
# Exit 0 = loop started, 1 = cannot start (the message says why), 2 = usage error.

set -euo pipefail

RALPH_KEY="ralph-loop@claude-plugins-official"
PROMISE="DONE"
MAX=20
PROMPT=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --max-iterations)
            [[ $# -ge 2 ]] || { echo "goal: --max-iterations needs a number" >&2; exit 2; }
            MAX="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)
            PROMPT+=("$1"); shift ;;
    esac
done

if [[ ${#PROMPT[@]} -eq 0 ]] && [[ ! -t 0 ]]; then
    PROMPT=("$(cat)")
fi

if [[ ! "$MAX" =~ ^[1-9][0-9]*$ ]]; then
    echo "goal: --max-iterations must be a whole number above 0 (got '$MAX')" >&2
    exit 2
fi
if [[ ${#PROMPT[@]} -eq 0 ]] || [[ "${PROMPT[*]}" =~ ^[[:space:]]*$ ]]; then
    echo "goal: no task given" >&2
    exit 2
fi

command -v jq >/dev/null || { echo "goal: jq is required (Ralph's Stop hook needs it too)" >&2; exit 1; }

CONFIG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
REGISTRY="$CONFIG/plugins/installed_plugins.json"
INSTALL_HINT="Install it with: claude plugin install $RALPH_KEY"

[[ -f "$REGISTRY" ]] || { echo "goal: no plugin registry at $REGISTRY. $INSTALL_HINT" >&2; exit 1; }

# User-scope installs, plus project- or local-scope installs made for this directory.
SETUP=""
while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    if [[ -f "$path/scripts/setup-ralph-loop.sh" ]]; then SETUP="$path/scripts/setup-ralph-loop.sh"; break; fi
done < <(jq -r --arg k "$RALPH_KEY" --arg here "$PWD" '.plugins[$k] // [] | .[]
    | select((.scope // "user") == "user" or .projectPath == $here) | .installPath // empty' "$REGISTRY")

if [[ -z "$SETUP" ]]; then
    echo "goal: $RALPH_KEY is not installed for this directory. $INSTALL_HINT" >&2
    exit 1
fi

# A disabled plugin's Stop hook never runs, so the loop would silently do nothing. The first scope
# that sets the key wins: managed, then local, then project, then user. Unset everywhere is off.
case "$(uname -s)" in
    Darwin) DEFAULT_MANAGED="/Library/Application Support/ClaudeCode/managed-settings.json" ;;
    *)      DEFAULT_MANAGED="/etc/claude-code/managed-settings.json" ;;
esac
ENABLED="unset"; WHERE=""
for f in "${GOAL_MANAGED_SETTINGS:-$DEFAULT_MANAGED}" .claude/settings.local.json .claude/settings.json "$CONFIG/settings.json"; do
    [[ -f "$f" ]] || continue
    v=$(jq -r --arg k "$RALPH_KEY" '.enabledPlugins[$k] | if . == null then "unset" else tostring end' "$f" 2>/dev/null || echo unset)
    if [[ "$v" != "unset" ]]; then ENABLED="$v"; WHERE="$f"; break; fi
done
if [[ "$ENABLED" != "true" ]]; then
    if [[ "$ENABLED" == "unset" ]]; then
        echo "goal: $RALPH_KEY is not enabled in any settings scope, so its Stop hook will not run. Enable it with: claude plugin enable $RALPH_KEY" >&2
    else
        echo "goal: $RALPH_KEY is disabled in $WHERE, so its Stop hook will not run. Enable it with: claude plugin enable $RALPH_KEY" >&2
    fi
    exit 1
fi

# The state file is per project and Ralph's setup overwrites it. Hold a lock from the ownership
# check until setup has written it, so two starts cannot both see the directory as free.
mkdir -p .claude
STATE=".claude/ralph-loop.local.md"
LOCK=".claude/ralph-loop.goal.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
    if [[ -n "$(find "$LOCK" -maxdepth 0 -mmin +1 2>/dev/null)" ]]; then
        # Rename, then look again: two starters can both see the old lock, and only the rename says
        # which one holds it. If the slower one renamed the lock the faster one has just taken, it
        # puts a lock back and gives way.
        STALE="$LOCK.stale.$$"
        if mv "$LOCK" "$STALE" 2>/dev/null; then
            FRESH=""
            [[ -n "$(find "$STALE" -maxdepth 0 -mmin +1 2>/dev/null)" ]] || FRESH=1
            [[ -z "$FRESH" ]] || mkdir "$LOCK" 2>/dev/null || true
            rmdir "$STALE" 2>/dev/null || true
            [[ -z "$FRESH" ]] || { echo "goal: another goal is starting in this directory; try again" >&2; exit 1; }
        fi
        mkdir "$LOCK" 2>/dev/null || { echo "goal: another goal is starting in this directory; try again" >&2; exit 1; }
    else
        echo "goal: another goal is starting in this directory; try again" >&2
        exit 1
    fi
fi
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT

if [[ -f "$STATE" ]]; then
    OWNER=$(sed -n '/^---$/,/^---$/{ /^session_id:/{ s/^session_id: *//; p; }; }' "$STATE")
    if [[ -z "$OWNER" ]]; then
        echo "goal: $STATE exists with no session id, so it may be a live loop from another session. Delete it if no loop is running." >&2
        exit 1
    fi
    if [[ "$OWNER" != "${CLAUDE_CODE_SESSION_ID:-}" ]]; then
        echo "goal: another session ($OWNER) has a Ralph loop running in this directory. Finish or cancel it first (/cancel-ralph in that session), or delete $STATE if that session has ended." >&2
        exit 1
    fi
fi

bash "$SETUP" "${PROMPT[@]}" --completion-promise "$PROMISE" --max-iterations "$MAX"
