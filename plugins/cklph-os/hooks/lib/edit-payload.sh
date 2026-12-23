# shellcheck shell=bash
# Shared by the PostToolUse edit hooks (source it, do not run it).
#
# edited_file NAME ARGS...: reads the hook payload on stdin and sets FILE_PATH to the edited file
# (file_path, notebook_path for a notebook, or the first path inside a MultiEdit's edits). The payload is read with jq, else python3 (stdlib
# json). With neither, the hook cannot know which file to check, so it says so once per session
# through additionalContext, the PostToolUse output Claude sees. Falls back to $CLAUDE_TOOL_FILE_PATH,
# then to the first of ARGS.

edited_file() {
    local input marker sid="" re='"session_id":[[:space:]]*"([A-Za-z0-9_-]+)"'
    input=$(cat 2>/dev/null || true)
    FILE_PATH=""
    if command -v jq >/dev/null 2>&1; then
        FILE_PATH=$(printf '%s' "$input" | jq -r '.tool_input | (.file_path // .notebook_path // .edits[0]?.file_path // empty) | strings' 2>/dev/null) || FILE_PATH=""
    elif command -v python3 >/dev/null 2>&1; then
        FILE_PATH=$(printf '%s' "$input" | python3 -I -c '
import json, sys
try:
    t = json.load(sys.stdin).get("tool_input") or {}
    first = (t.get("edits") or [{}])[0]
    p = t.get("file_path") or t.get("notebook_path") or first.get("file_path") or ""
    sys.stdout.write(p if isinstance(p, str) else "")
except Exception:
    pass
' 2>/dev/null) || FILE_PATH=""
    elif [ -n "$input" ]; then
        [[ $input =~ $re ]] && sid="${BASH_REMATCH[1]}"
        marker="${TMPDIR:-/tmp}/cklph-$1-no-parser-$sid"
        if [ -z "$sid" ] || [ ! -e "$marker" ]; then
            (set -C; : > "$marker") 2>/dev/null
            printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"%s: SKIPPED, not run on any edit this session. It needs jq or python3 to read its input, and neither is installed. Tell the user."}}\n' "$1"
        fi
        exit 0
    fi
    [ -n "$FILE_PATH" ] || FILE_PATH="${CLAUDE_TOOL_FILE_PATH:-${2:-}}"
}

# tell_claude TEXT: PostToolUse JSON output. Fails when there is no jq or python3 to encode it.
tell_claude() {
    if command -v jq >/dev/null 2>&1; then
        jq -n --arg c "$1" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
    else
        printf '%s' "$1" | python3 -I -c '
import json, sys
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": sys.stdin.read()}}))' 2>/dev/null
    fi
}
