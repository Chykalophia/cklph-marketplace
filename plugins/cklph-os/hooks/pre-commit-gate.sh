#!/bin/bash
# Pre-Commit Quality Gate for Claude Code — LAYER 0 (automatic)
#
# Runs when Claude attempts a git commit via the Bash tool.
# Checks: TypeScript, ESLint, Semgrep custom rules — against the CURRENT project.
# Exit 2 = block the tool call. Exit 0 = allow it.
#
# The ESLint warning budget is CKLPH_ESLINT_MAX_WARNINGS (default 0). Semgrep runs only when the
# repo has a .semgrep/ rules dir. A tool that is not installed locally skips its check.

set -uo pipefail

# jq is required to read the tool payload. If it's missing we cannot gate — fail OPEN
# with a loud warning rather than silently blocking every commit on this machine.
if ! command -v jq >/dev/null 2>&1; then
    echo "pre-commit-gate: jq not found — skipping quality gate" >&2
    exit 0
fi

INPUT=$(cat 2>/dev/null || true)
COMMAND=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)

# Only intercept git commit commands. "git commit" counts when it starts the command or follows a
# separator (; && || | ( newline), optionally behind VAR=value prefixes, an absolute path to git,
# and git's global options (-C <dir>, -c <k=v>, --git-dir <dir>, --no-pager, …), whose values may
# be quoted ("dir with spaces", k="a b"), so `cd repo && git commit` and `git -C repo commit` are
# gated too.
#
# Limits (a matcher, not a shell parser): a "(" or ";" inside a quoted argument still counts as a
# separator, so `printf '(git commit -m x'` runs the gate needlessly (false run, never a bypass;
# stripping quoted text first would hide `bash -c '…; git commit'`). Backslash-escaped quotes,
# pushd, and commits hidden in scripts or variables ($CMD) are not seen.
VAL='(\$\([^)]*\)|`[^`]*`|"[^"]*"|'\''[^'\'']*'\''|\\.|[^[:space:];&|"'\''\\])+'   # one shell word
GIT_OPTS="([[:space:]]+(-[Cc][[:space:]]+$VAL|--(git-dir|work-tree|namespace|exec-path|super-prefix|config-env)[[:space:]]+$VAL|--[a-z-]+(=$VAL)?|-[pP]))*"
COMMIT_RE="(^|[;&|(])[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=($VAL)?[[:space:]]+)*([^[:space:];&|]*/)?git${GIT_OPTS}[[:space:]]+commit([[:space:]]|\$)"
ONE_LINE="${COMMAND//$'\n'/;}"   # newline separates commands too
[[ $ONE_LINE =~ $COMMIT_RE ]] || exit 0
INVOCATION="${BASH_REMATCH[0]}"

# Run the checks in the repo being committed, not the session's directory. Start from the payload's
# cwd, apply every `cd <dir>` before the commit, then git's -C options (cumulative, like git).
# Fail CLOSED: if the dir can't be worked out without running the shell ($VAR, $(…), cd -, a cd
# inside a subshell, --git-dir/--work-tree), block and ask for a plain `cd <repo> && git commit`,
# rather than quietly checking the session's repo and letting the commit through.
unresolved() {
    echo "pre-commit-gate: BLOCKED: can't tell which repo this commits to ($1); cd into it first, then git commit" >&2
    exit 2
}
# One shell word as typed -> path in $WP. Handles quotes, a leading ~, $HOME and ${HOME}.
word_path() {
    local s="$1" out="" seg
    WP=""
    if [[ $s == "~" || $s == "~/"* ]]; then out="$HOME"; s="${s:1}"; fi
    while [ -n "$s" ]; do
        if [[ $s =~ ^\'([^\']*)\'(.*)$ ]]; then out="$out${BASH_REMATCH[1]}"; s="${BASH_REMATCH[2]}"; continue; fi
        if [[ $s =~ ^\"([^\"]*)\"(.*)$ ]] || [[ $s =~ ^([^\"\']+)(.*)$ ]]; then
            seg="${BASH_REMATCH[1]}"; s="${BASH_REMATCH[2]}"
        else
            return 1
        fi
        seg="${seg//\$\{HOME\}/$HOME}"
        while [[ $seg =~ ^(.*)\$HOME([^A-Za-z0-9_].*)?$ ]]; do seg="${BASH_REMATCH[1]}$HOME${BASH_REMATCH[2]}"; done
        [[ $seg == *[\$\`\\]* ]] && return 1
        out="$out$seg"
    done
    WP="$out"
}
DIR=$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)
[ -n "$DIR" ] && [ -d "$DIR" ] || DIR="$PWD"
apply_dir() {
    word_path "$1" || unresolved "'$1' needs the shell to expand it"
    case "$WP" in /*) DIR="$WP" ;; *) DIR="$DIR/$WP" ;; esac
}
# cd's before the commit, in order.
PRE="${ONE_LINE%%"$INVOCATION"*}"
REST="$PRE"; SAW_CD=0
CD_RE='(^|[;&|(])[[:space:]]*cd(([[:space:]]+[^;&|()]*)?)([;&|()]|$)'
while [[ $REST =~ $CD_RE ]]; do
    m="${BASH_REMATCH[0]}"; arg="${BASH_REMATCH[2]}"; SAW_CD=1
    REST="${REST#*"$m"}"
    if [[ $arg =~ ^[[:space:]]*$ ]]; then DIR="$HOME"
    elif [[ $arg =~ ^[[:space:]]+($VAL)[[:space:]]*$ ]] && [ "${BASH_REMATCH[1]}" != "-" ]; then apply_dir "${BASH_REMATCH[1]}"
    else unresolved "a cd target it can't read without running the shell"
    fi
done
[ "$SAW_CD" = 1 ] && [[ $PRE == *")"* ]] && unresolved "a cd next to a subshell"
# git's global options on the commit itself.
OPTS_RE="git(${GIT_OPTS})[[:space:]]+commit([[:space:]]|\$)"
[[ $INVOCATION =~ $OPTS_RE ]]
OPTS="${BASH_REMATCH[1]}"
while [[ $OPTS =~ [^[:space:]] ]]; do
    if [[ $OPTS =~ ^[[:space:]]+-C[[:space:]]+($VAL) ]]; then
        m="${BASH_REMATCH[0]}"; apply_dir "${BASH_REMATCH[1]}"
    elif [[ $OPTS =~ ^[[:space:]]+--(git-dir|work-tree)[[:space:]=] ]]; then
        unresolved "--git-dir/--work-tree"
    elif [[ $OPTS =~ ^[[:space:]]+(-c|--(namespace|exec-path|super-prefix|config-env))[[:space:]]+($VAL) ]] \
        || [[ $OPTS =~ ^[[:space:]]+(--[a-z-]+(=($VAL))?|-[pP]) ]]; then
        m="${BASH_REMATCH[0]}"
    else
        break
    fi
    OPTS="${OPTS:${#m}}"
done
cd "$DIR" 2>/dev/null || unresolved "'$DIR' is not a directory"

# Skip merge commits — CI is the right gate for release merges (dev -> staging -> main),
# not this hook. MERGE_HEAD exists during an in-progress merge and is cleared on commit.
# This avoids the gate failing on the thousands of unchanged-but-restaged files a merge
# can produce (e.g. after a tree-wide formatter change).
if git rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
    echo "pre-commit-gate: skipping merge commit — CI is the gate for merges"
    exit 0
fi

# Safety net for unusually large stages (bulk reformats, mass refactors).
# The gate's value is incremental quality on dev commits; on 500+ file stages it's
# slower than useful AND can trip on files eslint would normally ignore via its own
# discovery + ignore rules (we pass files explicitly here, which bypasses .eslintignore).
# Trust CI for bulk changes.
STAGED_COUNT=$(git diff --cached --name-only --diff-filter=ACM 2>/dev/null | wc -l | tr -d ' ')
if [ "${STAGED_COUNT:-0}" -gt 500 ]; then
    echo "pre-commit-gate: skipping — ${STAGED_COUNT} staged files (too many for incremental gate; trusting CI)"
    exit 0
fi

echo "=== PRE-COMMIT QUALITY GATE ==="
FAILURES=0

# Resolve a locally-installed node binary, searching up from $2 (default: the current dir) so a
# hoisted monorepo root counts. Prints the path and returns 0 if found; returns non-zero
# otherwise. Never hits the network: npx would try to install a missing tool, print help and exit
# non-zero, which reads as lint errors and blocks the commit. A missing tool must mean skip.
local_bin() {
    local name="$1" dir="${2:-$PWD}" i=0
    while [ "$i" -lt 6 ]; do
        if [ -x "$dir/node_modules/.bin/$name" ]; then
            printf '%s' "$dir/node_modules/.bin/$name"
            return 0
        fi
        [ "$dir" = "/" ] && break
        dir=$(dirname "$dir")
        i=$((i + 1))
    done
    return 1
}

# One private report file per run (fixed /tmp names collided across concurrent sessions).
GATE_LOG=$(mktemp "${TMPDIR:-/tmp}/cklph-gate.XXXXXX") || GATE_LOG=/dev/null
trap '[ "$GATE_LOG" != /dev/null ] && rm -f "$GATE_LOG"' EXIT

# Staged TS/TSX files (presence check). Reused by ESLint and Semgrep below.
HAS_STAGED=$(git diff --cached --name-only --diff-filter=ACM -- '*.ts' '*.tsx' 2>/dev/null)

# A test file: under a tests/, test/, __tests__/ or __mocks__/ folder, or named *.test.* / *.spec.*
# (a.test.ts, a.spec.tsx, a.test.d.ts).
is_test_path() {
    [[ $1 =~ (^|/)(tests?|__tests__|__mocks__)/ ]] || [[ $1 =~ \.(test|spec)\.(.+\.)?[cm]?[jt]sx?$ ]]
}
# Repo-relative path with . and .. folded away ("a/../b/./c.ts" -> "b/c.ts"). Non-zero if it climbs
# out of the repo.
norm_path() {
    local IFS=/ part parts=() out=()
    read -r -a parts <<< "$1"   # read, not a bare $1, so a * is never globbed; -r keeps a \ as typed
    for part in "${parts[@]}"; do
        case "$part" in
            ''|.) ;;
            ..) [ ${#out[@]} -gt 0 ] || return 1; unset 'out[${#out[@]}-1]' ;;
            *) out+=("$part") ;;
        esac
    done
    [ ${#out[@]} -gt 0 ] || return 1
    printf '%s' "${out[*]}"
}

# A tests-first commit (TDD's red step) stages only tests, for code that does not exist yet, so
# their imports cannot type-check. Every staged code file must be a test for this to apply.
# Listed from the repo top: from a subfolder, git matches a pathspec like *.ts under that folder only.
TOP=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
# -z gives raw paths: without it git quotes and escapes a name like café.test.ts, which then matches
# neither is_test_path nor the raw path tsc prints.
STAGED_TESTS=""; TESTS_ONLY=0; CODE_COUNT=0
while IFS= read -r -d '' f; do
    CODE_COUNT=$((CODE_COUNT + 1))
    if is_test_path "$f"; then STAGED_TESTS="$STAGED_TESTS$f"$'\n'; else TESTS_ONLY=2; fi
done < <(git -C "$TOP" diff --cached -z --name-only -- '*.ts' '*.tsx' '*.mts' '*.cts' '*.js' '*.jsx' '*.mjs' '*.cjs' 2>/dev/null)
# 1 only when at least one code file is staged and every one of them is a test.
if [ "$CODE_COUNT" -gt 0 ] && [ "$TESTS_ONLY" = 0 ]; then TESTS_ONLY=1; else TESTS_ONLY=0; fi

# 1. TypeScript type check — only when this is a TS project AND tsc is installed locally.
#    A missing tsconfig or missing compiler SKIPS (never blocks); the repo's own gate enforces strictly.
#    In a tests-only commit, errors that all sit in the staged test files are reported, not blocked.
#    An error anywhere else, or one with no file (a bad compiler option), still blocks.
echo "--- TypeScript Check ---"
TSC_BIN=$(local_bin tsc || true)
if [ -f tsconfig.json ] && [ -n "$TSC_BIN" ]; then
    if ! "$TSC_BIN" --noEmit --pretty false > "$GATE_LOG" 2>&1; then
        TSC_OTHER=1
        if [ "$TESTS_ONLY" = 1 ]; then
            # tsc prints paths relative to this folder; git prints them relative to the repo root.
            PREFIX=$(git rev-parse --show-prefix 2>/dev/null)
            ERRORS=0; TSC_OTHER=0
            while IFS= read -r line; do
                ERRORS=$((ERRORS + 1))
                if [[ $line =~ ^(.+)\([0-9]+,[0-9]+\):\ error\ TS ]]; then
                    p="${BASH_REMATCH[1]}"
                    case "$p" in "$TOP"/*) p="${p#"$TOP/"}" ;; /*) TSC_OTHER=1; break ;; *) p="$PREFIX$p" ;; esac
                    if p=$(norm_path "$p") && [[ $'\n'"$STAGED_TESTS" == *$'\n'"$p"$'\n'* ]]; then continue; fi
                fi
                TSC_OTHER=1; break
            done < <(grep -E '(^|: )error TS[0-9]+:' "$GATE_LOG")
            [ "$ERRORS" -eq 0 ] && TSC_OTHER=1   # tsc failed without a parsable error: block
        fi
        if [ "$TSC_OTHER" = 0 ]; then
            echo "WARN: tests-first commit: $ERRORS TypeScript error(s), all in the staged test files (allowed)"
            grep -E 'error TS[0-9]+:' "$GATE_LOG" | head -5
            echo "PASS: TypeScript (tests-only commit)"
        else
            echo "FAIL: TypeScript errors found" >&2
            tail -5 "$GATE_LOG" >&2
            FAILURES=$((FAILURES + 1))
        fi
    else
        echo "PASS: TypeScript"
    fi
elif [ ! -f tsconfig.json ]; then
    echo "SKIP: no tsconfig.json (not a TypeScript project)"
else
    echo "SKIP: tsc not installed locally"
fi

# 2. ESLint (staged .ts/.tsx files only).
#    Each file is linted from its lint root: the nearest folder at or above it that holds an ESLint
#    config, so a monorepo whose config lives in frontend/ lints there with paths relative to it.
#    ESLint run from a folder it has no config for fails on every file, which reads as lint errors.
#    A file no config covers, or a lint root with no local eslint, SKIPS (never blocks).
#    Warning budget defaults to 0; per-repo override via CKLPH_ESLINT_MAX_WARNINGS env var.
echo "--- ESLint Check ---"
ESLINT_MAX_WARNINGS="${CKLPH_ESLINT_MAX_WARNINGS:-0}"
REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
has_eslint_config() {
    local d="$1" f
    for f in eslint.config.js eslint.config.mjs eslint.config.cjs eslint.config.ts eslint.config.mts \
        eslint.config.cts .eslintrc .eslintrc.js .eslintrc.cjs .eslintrc.json .eslintrc.yml .eslintrc.yaml; do
        [ -f "$d/$f" ] && return 0
    done
    [ -f "$d/package.json" ] && grep -q '"eslintConfig"' "$d/package.json"
}
is_flat_config() {
    local f
    for f in eslint.config.js eslint.config.mjs eslint.config.cjs eslint.config.ts eslint.config.mts eslint.config.cts; do
        [ -f "$1/$f" ] && return 0
    done
    return 1
}
# Repo-relative path in, repo-relative lint root out ("." for the repo root). Non-zero: no config.
lint_root_for() {
    local d; d=$(dirname "$1")
    while :; do
        has_eslint_config "$REPO_ROOT/$d" && { printf '%s' "$d"; return 0; }
        [ "$d" = "." ] && return 1
        d=$(dirname "$d")
    done
}
if [ -z "$HAS_STAGED" ]; then
    echo "SKIP: No staged .ts/.tsx files"
else
    # git diff prints paths relative to the repo root, wherever the commit runs from.
    ROOTS_LIST=$(mktemp "${TMPDIR:-/tmp}/cklph-gate-roots.XXXXXX")
    NO_CONFIG=0
    while IFS= read -r -d '' f; do
        if r=$(lint_root_for "$f"); then printf '%s\t%s\n' "$r" "$f" >> "$ROOTS_LIST"
        else NO_CONFIG=$((NO_CONFIG + 1)); fi
    done < <(git -C "$REPO_ROOT" diff --cached -z --name-only --diff-filter=ACM -- '*.ts' '*.tsx')
    [ "$NO_CONFIG" -gt 0 ] && echo "SKIP: $NO_CONFIG staged file(s) outside any ESLint config"
    while IFS= read -r root; do
        [ -z "$root" ] && continue
        label="$root"; [ "$root" = "." ] && label="repo root"
        if ! bin=$(local_bin eslint "$REPO_ROOT/$root"); then
            echo "SKIP: eslint not installed locally ($label)"
            continue
        fi
        prefix=""; [ "$root" != "." ] && prefix="$root/"
        # Files are passed by name, so one the config ignores (tests/**, say) still draws a "File
        # ignored because of a matching ignore pattern" warning, which the warning budget turns into
        # a block. --no-warn-ignored silences it, but only flat-config mode on ESLint 8.56+ accepts
        # it: older ESLint, an .eslintrc root, or ESLINT_USE_FLAT_CONFIG=false reject the flag and
        # would fail every commit. So ask the binary itself: its --help, run from the lint root with
        # this environment, lists the flag only in a mode that takes it.
        args=(--max-warnings="$ESLINT_MAX_WARNINGS")
        if is_flat_config "$REPO_ROOT/$root" \
            && (cd "$REPO_ROOT/$root" && "$bin" --help 2>/dev/null) | grep -q -- '--no-warn-ignored'; then
            args+=(--no-warn-ignored)
        fi
        if ! awk -F'\t' -v r="$root" '$1 == r { print $2 }' "$ROOTS_LIST" \
            | while IFS= read -r f; do printf '%s\0' "${f#"$prefix"}"; done \
            | (cd "$REPO_ROOT/$root" && xargs -0 "$bin" "${args[@]}") > "$GATE_LOG" 2>&1; then
            echo "FAIL: ESLint errors found ($label)" >&2
            tail -5 "$GATE_LOG" >&2
            FAILURES=$((FAILURES + 1))
        else
            echo "PASS: ESLint ($label)"
        fi
    done < <(cut -f1 "$ROOTS_LIST" | sort -u)
    rm -f "$ROOTS_LIST"
fi

# 3. Semgrep custom rules (staged files only; requires both semgrep AND a .semgrep/ config dir).
echo "--- Semgrep Check ---"
if command -v semgrep >/dev/null 2>&1 && [ -d .semgrep ] && [ -n "$HAS_STAGED" ]; then
    if ! git diff --cached -z --name-only --diff-filter=ACM -- '*.ts' '*.tsx' \
        | xargs -0 semgrep scan --config .semgrep/ --severity ERROR --quiet --error > "$GATE_LOG" 2>&1; then
        echo "FAIL: Semgrep ERROR-level findings" >&2
        tail -10 "$GATE_LOG" >&2
        FAILURES=$((FAILURES + 1))
    else
        echo "PASS: Semgrep"
    fi
elif ! command -v semgrep >/dev/null 2>&1; then
    echo "SKIP: Semgrep not installed"
elif [ ! -d .semgrep ]; then
    echo "SKIP: no .semgrep/ config in this repo"
else
    echo "SKIP: No staged .ts/.tsx files for Semgrep"
fi

# 4. cklph skill description sanity — colon-space inside a frontmatter description value re-parses
#    as a nested YAML key and breaks plugin loading.
echo "--- Skill Description Sanity ---"
STAGED_SKILLS=$(git diff --cached --name-only --diff-filter=ACM -- '*SKILL.md' 2>/dev/null || true)
if [ -n "$STAGED_SKILLS" ]; then
    DESC_BAD=0
    while IFS= read -r f; do
        [ -z "$f" ] && continue
        # Pull the description value (line after `description:`), check for ": " (colon-space).
        desc_val=$(awk '/^description:/{sub(/^description:[ ]*/, ""); print; exit}' "$f")
        # A quoted scalar may contain ": " (valid YAML); only a plain scalar re-parses as a key.
        # Skip it only when the quote is closed on the same line (optionally followed by a
        # comment): an unterminated quote is broken frontmatter and falls through to the check.
        desc_val="${desc_val%"${desc_val##*[![:space:]]}"}"
        case "$desc_val" in
            \"*\"|\'*\'|\"*\"[[:space:]]#*|\'*\'[[:space:]]#*) continue ;;
        esac
        if printf '%s' "$desc_val" | grep -q ': '; then
            echo "FAIL: $f has colon-space inside description value (breaks YAML loading)" >&2
            DESC_BAD=1
        fi
    done <<< "$STAGED_SKILLS"
    if [ "$DESC_BAD" = "1" ]; then
        FAILURES=$((FAILURES + 1))
    else
        echo "PASS: Skill descriptions clean"
    fi
else
    echo "SKIP: No staged SKILL.md files"
fi

echo "=== GATE COMPLETE ==="

if [ $FAILURES -gt 0 ]; then
    echo "BLOCKED: $FAILURES check(s) failed. Fix issues before committing." >&2
    exit 2
fi

echo "All checks passed. Commit allowed."
exit 0
