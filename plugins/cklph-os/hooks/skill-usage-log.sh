#!/bin/bash
# Skill usage log — feeds the `stocktake` skill (STANDARD.md §10, Measure/Prune).
#
# Appends ONE JSON line per skill invocation to ~/.claude/cklph-usage/skills.jsonl:
#   {"ts":"<UTC>","skill":"<plugin:skill>","via":"tool|slash","repo":"<repo folder name>","session":"<id>"}
# The repo is the folder name of $CLAUDE_PROJECT_DIR, else of the payload's cwd, as in gateguard.sh.
# Never logs full paths or prompt text. Nothing leaves the machine.
#
# Payloads, verified empirically on Claude Code 2.1.310 (2026-10-26):
#   PostToolUse, matcher Skill (the model invoked a skill):
#     {"session_id":"…","cwd":"/abs/path","hook_event_name":"PostToolUse","tool_name":"Skill",
#      "tool_input":{"skill":"plugin:skill"},"tool_response":{"success":true,"commandName":"plugin:skill"},…}
#   UserPromptSubmit (the user typed a slash command; this does NOT fire PostToolUse/Skill):
#     {"session_id":"…","cwd":"/abs/path","hook_event_name":"UserPromptSubmit","prompt":"/plugin:skill args\n",…}
#   For prompts we keep only the leading /command token, and only when the prompt starts with "/".
#
# Must never block and never fail loudly: pure bash (no jq), every failure swallowed, exit 0.

{
    INPUT=$(cat)
    LOG_DIR="${CKLPH_USAGE_DIR:-$HOME/.claude/cklph-usage}"

    # A JSON string value, still JSON-escaped: \" and \\ stay as they are, so the value can go
    # straight back into the JSON line below without re-escaping (that would double backslashes).
    field() {
        local re="\"$1\":[[:space:]]*\"((\\\\.|[^\"\\\\])*)\""
        [[ $INPUT =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
    }

    # basename_of PATH: REPO = its last folder. Only a Windows path is cut at a backslash; elsewhere a
    # backslash is part of the name. Safe on JSON-escaped text: neither cut can split an escape there.
    basename_of() {
        local win='^([A-Za-z]:|\\\\)'
        REPO="$1"
        while [[ $REPO == ?*/ || ( $REPO =~ $win && $REPO == *\\ ) ]]; do REPO="${REPO%?}"; done
        REPO="${REPO##*/}"
        [[ $1 =~ $win ]] && REPO="${REPO##*\\}"
    }

    SKILL=""; VIA=""
    case "$(field hook_event_name)" in
        PostToolUse)
            [ "$(field tool_name)" = "Skill" ] && { SKILL=$(field skill); VIA=tool; } ;;
        UserPromptSubmit)
            # The token must end at a space, a JSON escape (\n) or the closing quote, so a prompt
            # that starts with a path (/Users/me/shot.png …) is not logged as a skill "Users".
            [[ $INPUT =~ \"prompt\":\"/([A-Za-z0-9_.:-]+)([[:space:]\\\"]) ]] && { SKILL="${BASH_REMATCH[1]}"; VIA=slash; } ;;
    esac

    if [ -n "$SKILL" ]; then
        # Values from field() are still JSON-escaped, so they are written as-is. The environment
        # variable is not, so its name is escaped here; control characters are dropped.
        if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then
            basename_of "${CLAUDE_PROJECT_DIR%/}"
            REPO="${REPO//[[:cntrl:]]/}"; REPO="${REPO//\\/\\\\}"; REPO="${REPO//\"/\\\"}"
        else
            basename_of "$(field cwd)"
        fi
        mkdir -p "$LOG_DIR"
        printf '{"ts":"%s","skill":"%s","via":"%s","repo":"%s","session":"%s"}\n' \
            "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$SKILL" "$VIA" "$REPO" "$(field session_id)" \
            >> "$LOG_DIR/skills.jsonl"
    fi
} 2>/dev/null || true
exit 0
