#!/bin/bash
# Next.js Code Quality Enforcer
# Called by Claude Code PostToolUse hook (cklph-os plugin)
# Runs only inside a Next.js project: a parent folder has next.config.* or a `next` dependency.
# Exit 2 = errors, on stderr. Exit 0 = clean, or suggestions as additionalContext JSON. Both reach
# Claude; plain exit-0 stdout on PostToolUse does not.
# NOTE: -e intentionally omitted; grep/arithmetic are expected to return non-zero.

set -uo pipefail

case "$0" in */*) LIB="${0%/*}/lib/edit-payload.sh" ;; *) LIB="lib/edit-payload.sh" ;; esac
# shellcheck source=lib/edit-payload.sh
. "$LIB" || { echo "nextjs-quality-check: SKIPPED: $LIB is missing. Reinstall the cklph-os plugin." >&2; exit 2; }
edited_file nextjs-quality-check "$@"

# No success check: PostToolUse fires only after a tool call succeeds (a failed call fires
# PostToolUseFailure instead), and Write/Edit results carry no `success` field.
if [[ ! "$FILE_PATH" =~ \.(js|jsx|ts|tsx)$ ]]; then
    exit 0
fi

if [[ "$FILE_PATH" =~ node_modules ]]; then
    exit 0
fi

if [[ ! -f "$FILE_PATH" ]]; then
    exit 0
fi

in_next_project() {
    local dir f
    dir=$(cd "$(dirname "$FILE_PATH")" 2>/dev/null && pwd) || return 1
    while :; do
        for f in "$dir"/next.config.*; do [ -f "$f" ] && return 0; done
        # A version after the name, so a script called "next" does not count as the dependency.
        grep -qE '"next"[[:space:]]*:[[:space:]]*"([~^<>=*v0-9]|latest|canary|workspace:|catalog:|npm:|file:|link:)' "$dir/package.json" 2>/dev/null && return 0
        [ "$dir" = / ] && return 1
        dir=$(dirname "$dir")
    done
}
in_next_project || exit 0

ISSUES=0; NOTES=0
REPORT="Next.js Quality Check: $FILE_PATH"
error() { REPORT="$REPORT"$'\n'"Error: $1"; ISSUES=$((ISSUES + 1)); }
note() { REPORT="$REPORT"$'\n'"$1"; NOTES=$((NOTES + 1)); }

# Check if it's an App Router file: an `app/` path segment, not any path containing "app/"
# (webapp/src/x.ts is not App Router code). page and layout are whole file names: homepage.tsx is an
# ordinary component. Regexes in variables for bash 3.2.
APP_RE='(^|/)app/'
PAGE_RE='(^|/)page\.(js|jsx|ts|tsx)$'
LAYOUT_RE='(^|/)layout\.(js|jsx|ts|tsx)$'
# `export { default } from './home'` and `export { Home as default }`; `default as Home` is a named export.
LIST_DEFAULT_RE='export[[:space:]]*\{([^}]*[,[:space:]])?default[[:space:]]*(,[^}]*)?\}'
if [[ "$FILE_PATH" =~ $APP_RE ]]; then
    ONE_LINE=$(tr '\n' ' ' < "$FILE_PATH")
    # A re-export says nothing about the component's own props or metadata.
    REEXPORT=0
    [[ $ONE_LINE =~ ${LIST_DEFAULT_RE}[[:space:]]*from ]] && REEXPORT=1

    if [[ "$FILE_PATH" =~ $PAGE_RE ]]; then
        # Any `export default` shape: function, async function, or arrow function.
        if [[ $ONE_LINE != *'export default'* ]] && ! [[ $ONE_LINE =~ $LIST_DEFAULT_RE ]]; then
            error "Page must have a default export"
        fi

        # SEO metadata suggestion — word-boundary so `metadataKey` doesn't satisfy it.
        if [ "$REEXPORT" = 0 ] && ! grep -qE '\b(metadata|Metadata)\b' "$FILE_PATH" 2>/dev/null; then
            note "Suggestion: Consider adding metadata for SEO"
        fi
    fi

    # Layout component checks — word-boundary so `// pass children through` doesn't satisfy it.
    if [[ "$FILE_PATH" =~ $LAYOUT_RE ]] && [ "$REEXPORT" = 0 ]; then
        if ! grep -qE '\bchildren\b' "$FILE_PATH" 2>/dev/null; then
            error "Layout must accept children prop"
        fi
    fi

    # Word-boundary, so `useStateOf` does not count as an interactive feature.
    if ! grep -q "'use client'\|\"use client\"" "$FILE_PATH" 2>/dev/null \
        && grep -qE '\b(useState|useEffect|onClick|onChange|onSubmit)\b' "$FILE_PATH" 2>/dev/null; then
        error "Interactive features require 'use client' directive"
    fi
fi

if grep -q '<img ' "$FILE_PATH" 2>/dev/null; then
    if ! grep -q 'next/image' "$FILE_PATH" 2>/dev/null; then
        note "Suggestion: Use next/image for optimized images"
    fi
fi

if grep -q '<a href=' "$FILE_PATH" 2>/dev/null; then
    if ! grep -q 'next/link' "$FILE_PATH" 2>/dev/null; then
        # Only suggest for internal links (not http)
        if ! grep -qE '<a href=["'"'"']https?://' "$FILE_PATH" 2>/dev/null; then
            note "Suggestion: Use next/link for internal navigation"
        fi
    fi
fi

# Pages Router deprecation check — word-boundary for safety.
if grep -qE '\b(getServerSideProps|getStaticProps|getInitialProps)\b' "$FILE_PATH" 2>/dev/null; then
    note "Warning: Legacy Pages Router patterns detected"
fi

if [[ $ISSUES -gt 0 ]]; then
    printf '%s\nFailed: Found %s issue(s)\n' "$REPORT" "$ISSUES" >&2
    exit 2
fi
if [[ $NOTES -gt 0 ]]; then
    tell_claude "$REPORT"
    exit 0
fi
printf '%s\nPassed: No issues found\n' "$REPORT"
exit 0
