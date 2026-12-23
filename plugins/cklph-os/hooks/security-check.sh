#!/bin/bash
# Security Scanner for Claude Code
# Called by Claude Code PostToolUse hook (cklph-os plugin)

set -uo pipefail

case "$0" in */*) LIB="${0%/*}/lib/edit-payload.sh" ;; *) LIB="lib/edit-payload.sh" ;; esac
# shellcheck source=lib/edit-payload.sh
. "$LIB" || { echo "security-check: SKIPPED: $LIB is missing. Reinstall the cklph-os plugin." >&2; exit 2; }
edited_file security-check "$@"

if [[ -z "$FILE_PATH" ]] || [[ ! -f "$FILE_PATH" ]]; then
    exit 0
fi

# How Claude sees the result. On PostToolUse, exit-0 stdout goes to the debug log and exit-0
# stderr is never shown, so plain output would be invisible to Claude. Warnings are
# collected in REPORT and returned as JSON hookSpecificOutput.additionalContext (shown to Claude
# next to the tool result, exit 0, nothing blocked). Without jq (path read via python3 above) the
# fallback is stderr + exit 2, which PostToolUse also shows to Claude (the tool has already run, so
# exit 2 cannot block it either).
WARNINGS=0
REPORT="Security Check: $FILE_PATH"
warn() { REPORT="$REPORT"$'\n'"$1"; WARNINGS=$((WARNINGS + 1)); }

# Check for hardcoded secrets. Patterns use $'…' quoting so a real single quote can sit in the
# bracket class: neither BSD nor GNU grep reads ["\x27] as a quote, so single-quoted secrets
# would slip through. [[:space:]] instead of \s for portability.
# Report LINE NUMBERS only: echoing the matched line would copy the secret into the transcript.
# -a: without it grep prints "Binary file matches" for a file with a NUL byte, and the line number
# is lost. Case-insensitive only where the key name varies in case (API_KEY, Password); AKIA and
# the PEM header are uppercase by spec, so "a private key" in prose is not a hit.
check() {  # check <i|-> <ERE> <label>
    local lines flags=-naE
    [ "$1" = i ] && flags=-naiE
    lines=$(grep "$flags" "$2" "$FILE_PATH" 2>/dev/null | cut -d: -f1 | tr '\n' ' ')
    if [[ -n "$lines" ]]; then
        warn "Warning: Possible hardcoded $3 detected (line ${lines% })"
    fi
}
# Q closes a quoted key ("api_key": "..."); a notebook stores its quotes as \", hence the backslashes.
SP='[[:space:]]*'
Q=$'\\\\?["\']'
IS="($Q)?${SP}[:=]${SP}$Q"
check i "api[_-]?key${IS}[A-Za-z0-9]{20,}" "API key"
check i "password${IS}"$'[^"\']{8,}' "password"
check i "(secret|token)${IS}[A-Za-z0-9_-]{16,}" "secret/token"
check - 'AKIA[0-9A-Z]{16}' "AWS access key (AKIA...)"
check - 'sk-(ant|proj|svcacct|admin)-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{40,}' "Anthropic or OpenAI key (sk-...)"
check - '[sr]k_live_[A-Za-z0-9]{16,}' "Stripe live key"
check - 'gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}' "GitHub token"
check - 'xox[abprs]-[A-Za-z0-9-]{10,}' "Slack token"
check - 'AIza[0-9A-Za-z_-]{35}' "Google API key"
check - 'BEGIN.*PRIVATE KEY' "private key"
# An env file holds bare values. That is the right place for a secret when git ignores the file, and a
# leak waiting to happen when it does not. Example files hold placeholders by design.
case "${FILE_PATH##*/}" in
    *.example|*.sample|*.template|*.dist) ;;
    .env|.env.*|*.env)
        if ! (cd "${FILE_PATH%/*}" 2>/dev/null; git check-ignore -q "${FILE_PATH##*/}" 2>/dev/null); then
            # A value that starts with $ is a reference to another variable, unless a digit follows ($2b$10$...).
            check i '^[[:space:]]*(export[[:space:]]+)?[A-Z0-9_]*(API_?KEY|SECRET|TOKEN|PASSWORD|PRIVATE_KEY)[A-Z0-9_]*=([^[:space:]"$<'"'][^[:space:]\"'<]{7,}|\\\$[0-9][^[:space:]\"'<]{6,})" "value in an env file git does not ignore"
        fi ;;
esac

# Run gitleaks if available (advisory — findings are reported but non-blocking)
if command -v gitleaks >/dev/null 2>&1; then
    GITLEAKS_OUTPUT=$(gitleaks detect --source="$FILE_PATH" --no-git --no-banner --redact 2>&1) || {
        warn "Warning: gitleaks found potential secrets:"$'\n'"$GITLEAKS_OUTPUT"
    }
fi

# Python-specific: run bandit if available. Line and test id only: bandit's default report quotes
# the offending code (B105 prints the hardcoded password itself).
if [[ "$FILE_PATH" =~ \.py$ ]] && command -v bandit >/dev/null 2>&1; then
    BANDIT_OUTPUT=$(bandit -q -f custom --msg-template 'line {line}: {test_id} ({severity})' "$FILE_PATH" 2>&1) || {
        warn "Warning: bandit found security issues:"$'\n'"$BANDIT_OUTPUT"
    }
fi

if [[ $WARNINGS -eq 0 ]]; then
    # Says what ran: a few known patterns, not every secret.
    printf '%s\nPassed: no match for the built-in secret patterns\n' "$REPORT"
    exit 0
fi

REPORT="$REPORT"$'\n'"Found $WARNINGS security warning(s). Advisory: the edit was kept; move the value to an env var or secret store if it is real."
if command -v jq >/dev/null 2>&1; then
    jq -n --arg c "$REPORT" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
    exit 0
fi
printf '%s\n' "$REPORT" >&2
exit 2
