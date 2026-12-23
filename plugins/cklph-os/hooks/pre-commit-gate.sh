#!/bin/bash
# Pre-Commit Quality Gate for Claude Code — LAYER 0 (automatic)
#
# Runs when Claude attempts a git commit via the Bash tool.
# Checks: TypeScript, ESLint, Semgrep custom rules — against the CURRENT project.
# Exit 2 = block the tool call. Exit 0 = allow it.
#
# The ESLint warning budget is CKLPH_ESLINT_MAX_WARNINGS (default 0). Semgrep runs only when the
# repo has a .semgrep/ rules dir. A tool that is not installed locally skips its check.
#
# WHAT IS CHECKED
#   The hook runs before the call does, so a commit that stages in the same call (`git add … &&
#   git commit`, `commit -a`, `commit <path>`) is checked against a temporary index: a copy of the
#   real one with those same adds replayed into it. The real index and object store are not touched.
#   Only the literal words of `git add` are replayed; the user's shell text is never run. When the
#   adds can't be replayed that way, or another git command in the call changes the index (reset,
#   rm, merge --squash, checkout <ref> -- <path>, …), the gate blocks and asks for staging in a call
#   of its own. It also blocks a call it cannot read: awk failed, or an open quote or $( ) at the end.
#
# TRUST
#   This gate runs the project's own tsc, eslint and eslint config, on purpose: they are the
#   project's checks. In a repo you do not trust, that is code from the repo running as you.
#
# LIMITS (a matcher, not a sandbox)
#   - Commits hidden in scripts, aliases, variables ($CMD), `su -c`, `env -S` or `ssh` are not seen.
#   - Files changed by an earlier command in the same call (a formatter, `cat > f`, `git checkout -- f`)
#     are checked as they are before the call.
#   - tsc reads the whole project from the working tree, not the staged content.

set -uo pipefail

# Prints one field of the payload. jq, else python3 (stdlib json), as the sibling gates do.
if command -v jq >/dev/null 2>&1; then
    field() { printf '%s' "$INPUT" | jq -r "$1 // empty | strings" 2>/dev/null; }
elif command -v python3 >/dev/null 2>&1; then
    field() {
        printf '%s' "$INPUT" | python3 -I -c '
import json, sys
try:
    v = json.load(sys.stdin)
    for k in sys.argv[1].strip(".").split("."):
        v = v.get(k) if isinstance(v, dict) else None
    sys.stdout.write(v if isinstance(v, str) else "")
except Exception:
    pass
' "$1" 2>/dev/null
    }
else
    echo "pre-commit-gate: neither jq nor python3 found; skipping quality gate" >&2
    exit 0
fi

INPUT=$(cat 2>/dev/null || true)
COMMAND=$(field .tool_input.command)
[[ $COMMAND == *commit* ]] || exit 0
# The tokenizer marks its output with \033 to \037, so input may not contain them.
case "$COMMAND" in *[$'\033\034\035\036\037']*) COMMAND=$(printf '%s' "$COMMAND" | tr '\033\034\035\036\037' '_____') ;; esac

# Fail CLOSED when the repo or its future index can't be worked out without running the shell,
# rather than quietly checking something else and letting the commit through.
unresolved() {
    echo "pre-commit-gate: BLOCKED: can't tell which repo this commits to ($1); cd into it first, then git commit" >&2
    exit 2
}
unstaged() {
    echo "pre-commit-gate: BLOCKED: can't tell what this commit will hold ($1). Stage in one call, then run git commit in the next." >&2
    exit 2
}
unread() {
    echo "pre-commit-gate: BLOCKED: this command could not be read ($1)" >&2
    exit 2
}

case "$0" in */*) TOKENIZER="${0%/*}/lib/shell-tokenizer.awk" ;; *) TOKENIZER="lib/shell-tokenizer.awk" ;; esac
if [ ! -r "$TOKENIZER" ]; then
    echo "pre-commit-gate: BLOCKED: $TOKENIZER is missing, so this command cannot be read. Reinstall the cklph-os plugin." >&2
    exit 2
fi

US=$'\037'; GS=$'\035'
ASSIGN_RE='^[A-Za-z_][A-Za-z0-9_]*\+?='
REDIR_RE='^[0-9]*[<>]'; BARE_REDIR_RE='^[0-9]*[<>]+[&|]?$'
SHELL_C_RE='^-[A-Za-z]*c[A-Za-z]*$'
WALK_RE='git.*(add|stage|commit|reset|rm|mv|read-tree|update-index|stash|merge|pull|cherry-pick|revert|apply|restore|checkout)'

# The walk below follows the call command by command and fills these in.
DIR=$(field .cwd)              # where the next command runs
[ -n "$DIR" ] && [ -d "$DIR" ] || DIR="$PWD"
LOST=""                        # why DIR is unknown, or empty
COMMIT_DIR=""; COMMITS=0
ADD_DIRS=(); ADD_ARGS=()       # adds to replay: folder, and arguments joined by \037
BAD_DIRS=(); BAD_WHY=()        # index changes that can't be replayed: folder ("" if unknown), and why
NADD=0; NBAD=0                 # how many of each came before the last commit; later ones don't matter
STDIN_SHELL=0                  # a shell that reads its script from stdin was seen

cannot() {   # cannot WHY: the index changes in DIR, in a way the replay can't follow
    local d="$DIR"
    [ -n "$LOST" ] && d=""
    BAD_DIRS+=("$d"); BAD_WHY+=("$1")
}
# One word -> path in $WP, with a leading ~, $HOME or $(git rev-parse --show-toplevel) filled in.
# Fails on any other expansion. The tokenizer writes a quoted $ or ` as a mark, so 'app/$id.tsx' is
# a plain path.
word_path() {
    local s="$1" top='$(git rev-parse --show-toplevel)'
    WP=""
    if [[ $s == "$top"* ]]; then
        s="${s#"$top"}"
        [ -z "$LOST" ] && top=$(cd "$DIR" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null) || return 1
        s="$top$s"
    fi
    case "$s" in \~|\~/*) s="$HOME${s#\~}" ;; esac
    s="${s//\$\{HOME\}/$HOME}"
    while [[ $s =~ ^(.*)\$HOME([^A-Za-z0-9_].*)?$ ]]; do s="${BASH_REMATCH[1]}$HOME${BASH_REMATCH[2]}"; done
    [[ $s == *[\$\`]* ]] && return 1
    s="${s//$'\034'/\$}"; s="${s//$'\033'/\`}"
    WP="$s"
}
enter() {   # move DIR to the folder named by one word
    if ! word_path "$1"; then LOST="'$1' needs the shell to expand it"; return; fi
    case "$WP" in /*) DIR="$WP"; LOST="" ;; *) DIR="$DIR/$WP" ;; esac
}
queue_add() {   # queue_add ARG...: replay `git add ARG...` in DIR
    local x joined="" p
    for x in "$@"; do
        case "$x" in
            -p|--patch|-i|--interactive|-e|--edit|--pathspec-from-file*) cannot "git add $x" ;;
            *\{*,*\}*) cannot "'$x' needs the shell to expand it" ;;
        esac
        if word_path "$x"; then p="$WP"; else cannot "'$x' needs the shell to expand it"; p="$x"; fi
        joined="$joined$US$p"
    done
    [ -n "$LOST" ] && cannot "$LOST"
    ADD_DIRS+=("$DIR"); ADD_ARGS+=("${joined#"$US"}")
}
found_commit() {
    local d
    COMMITS=$((COMMITS + 1))
    [ -n "$LOST" ] && unresolved "$LOST"
    d=$(cd "$DIR" 2>/dev/null && pwd -P) || unresolved "'$DIR' is not a directory"
    if [ -n "$COMMIT_DIR" ] && [ "$COMMIT_DIR" != "$d" ]; then
        echo "pre-commit-gate: BLOCKED: this call commits from more than one folder; run each commit in its own call" >&2
        exit 2
    fi
    COMMIT_DIR="$d"
    NADD=${#ADD_DIRS[@]}; NBAD=${#BAD_DIRS[@]}
}

# Does this git subcommand, with its arguments, change the index? add and commit are replayed instead.
changes_index() {   # changes_index SUB ARG...
    local sub="$1" a refs=0 paths=0 eo=0 made=0 patch=0 first=""
    shift
    case "$sub" in
        reset|rm|mv|read-tree|update-index) return 0 ;;
        stash) case "${1:-}" in list|show|drop|clear|create|store) return 1 ;; esac; return 0 ;;
        submodule) [ "${1:-}" = add ]; return ;;
        merge|pull) for a in "$@"; do case "$a" in --sq*|--no-c*) return 0 ;; esac; done ;;
        cherry-pick|revert) for a in "$@"; do case "$a" in --no-c*) return 0 ;; --*) ;; -*n*) return 0 ;; esac; done ;;
        apply) for a in "$@"; do case "$a" in --index|--cached|--3way|-3) return 0 ;; esac; done ;;
        restore) for a in "$@"; do case "$a" in --) break ;; --st*) return 0 ;; --*) ;; -*S*) return 0 ;; esac; done ;;
        checkout)
            # Paths taken from a commit are staged. Paths alone come from the index and leave it as it is.
            while [ $# -gt 0 ]; do
                a="$1"; shift
                if [ "$eo" = 1 ]; then paths=$((paths + 1)); continue; fi
                case "$a" in
                    --) eo=1 ;;
                    -b|-B|--orphan) made=1; [ $# -gt 0 ] && shift ;;
                    -p|--patch) patch=1 ;;
                    -*) ;;
                    *) refs=$((refs + 1)); [ -n "$first" ] || first="$a" ;;
                esac
            done
            [ "$refs" -gt 0 ] || return 1
            [ "$paths" -gt 0 ] || [ "$patch" = 1 ] && return 0
            # checkout A B: B is a path from the commit A, or both are paths.
            [ "$refs" -gt 1 ] && [ "$made" = 0 ] || return 1
            [ -n "$LOST" ] || (cd "$DIR" 2>/dev/null && git rev-parse -q --verify "$first^{commit}" >/dev/null 2>&1)
            return ;;
    esac
    return 1
}

# git, with its words in the caller's `w` from index $1 on.
git_command() {
    local i=$(($1 + 1)) n=${#w[@]} save="$DIR" save_lost="$LOST" sub a q all=0 eo=0 args=()
    while [ "$i" -lt "$n" ]; do
        case "${w[$i]}" in
            -C) enter "${w[$((i + 1))]:-}"; i=$((i + 2)) ;;
            --git-dir|--git-dir=*|--work-tree|--work-tree=*) LOST="--git-dir/--work-tree"; i=$((i + 1))
                [[ ${w[$((i - 1))]} == *=* ]] || i=$((i + 1)) ;;
            -c|--namespace|--exec-path|--super-prefix|--config-env|--attr-source) i=$((i + 2)) ;;
            -*) i=$((i + 1)) ;;
            *) break ;;
        esac
    done
    sub="${w[$i]:-}"; i=$((i + 1))
    case "$sub" in
        add|stage) queue_add ${w[@]+"${w[@]:$i}"} ;;
        commit)
            # -a stages every tracked change; -i, -o or a bare path stages those paths.
            while [ "$i" -lt "$n" ]; do
                a="${w[$i]}"; i=$((i + 1))
                if [ "$eo" = 1 ]; then args+=("$a"); continue; fi
                case "$a" in
                    --) eo=1 ;;
                    --all) all=1 ;;
                    --patch|--interactive|--pathspec-from-file|--pathspec-from-file=*) cannot "git commit $a" ;;
                    --*=*) ;;
                    # These take the next word. git accepts any unique start of a long option (--mess).
                    --m*|--fil*|--fix*|--au*|--da*|--te*|--tr*|--reu*|--ree*|--sq*|--cl*) i=$((i + 1)) ;;
                    --*) ;;
                    -?*) for ((q = 1; q < ${#a}; q++)); do
                             case "${a:$q:1}" in
                                 a) all=1 ;;
                                 p) cannot "git commit -p" ;;
                                 [mFCct]) [ "$q" -eq $((${#a} - 1)) ] && i=$((i + 1)); break ;;
                                 [uS]) break ;;   # an attached value only
                             esac
                         done ;;
                    *) args+=("$a") ;;
                esac
            done
            [ "$all" = 1 ] && queue_add -u :/
            [ ${#args[@]} -gt 0 ] && queue_add -- "${args[@]}"
            found_commit ;;
        *) changes_index "$sub" ${w[@]+"${w[@]:$i}"} && cannot "git $sub in the same call" ;;
    esac
    DIR="$save"; LOST="$save_lost"
}

one_command() {   # $1 = one tokenized command, $2 = depth
    local -a raw w=()
    local i j n a cmd inner
    IFS="$US" read -r -a raw <<< "$1"
    n=${#raw[@]}
    for ((i = 0; i < n; i++)); do
        if [[ ${raw[$i]} =~ $REDIR_RE ]]; then
            [[ ${raw[$i]} =~ $BARE_REDIR_RE || ${raw[$i]} == '<<<' ]] && i=$((i + 1))
            continue
        fi
        w+=("${raw[$i]}")
    done
    n=${#w[@]}; i=0
    while [ "$i" -lt "$n" ]; do
        case "${w[$i]}" in
            GIT_DIR=*|GIT_WORK_TREE=*|GIT_INDEX_FILE=*) [ $((i + 1)) -lt "$n" ] && LOST="${w[$i]%%=*} is set" ;;
            if|then|else|elif|do|while|until|'!'|'{'|'}') ;;
            *) [[ ${w[$i]} =~ $ASSIGN_RE ]] || break ;;
        esac
        i=$((i + 1))
    done
    [ "$i" -lt "$n" ] || return 0
    cmd="${w[$i]##*/}"
    case "$cmd" in
        # A wrapper runs the rest: go on from the git or shell it names, past its own options.
        sudo|doas|env|command|builtin|exec|time|nohup|nice|timeout|stdbuf|ionice|setsid|caffeinate|xargs)
            for ((j = i + 1; j < n; j++)); do
                case "${w[$j]}" in -C|--chdir|--chdir=*|-D) [[ $cmd =~ ^(env|sudo)$ ]] && LOST="$cmd ${w[$j]}" ;; esac
                case "${w[$j]##*/}" in git|bash|sh|zsh|dash|eval) break ;; esac
            done
            while [ "${w[$((j + 1))]:-}" = git ]; do j=$((j + 1)); done   # sudo -u git git commit
            [ "$j" -lt "$n" ] || return 0
            # xargs adds paths that are not in the text.
            [ "$cmd" = xargs ] && [[ ${w[$((j + 1))]:-} =~ ^(add|stage)$ ]] && cannot "xargs git add"
            i=$j; cmd="${w[$i]##*/}" ;;
    esac
    case "$cmd" in
        find)
            for ((j = i + 1; j < n - 1; j++)); do
                [ "${w[$j]##*/}" = git ] && [[ ${w[$((j + 1))]} =~ ^(add|stage|rm)$ ]] && cannot "find -exec git ${w[$((j + 1))]}"
            done ;;
        cd|pushd)
            for ((j = i + 1; j < n; j++)); do [[ ${w[$j]} == -?* ]] || break; done
            if [ "$j" -ge "$n" ]; then enter "~"
            elif [ "${w[$j]}" = - ] || [ $((j + 1)) -lt "$n" ]; then LOST="a cd target it can't read without running the shell"
            else enter "${w[$j]}"; fi ;;
        popd) LOST="popd" ;;
        eval) inner=""; for ((j = i + 1; j < n; j++)); do inner="$inner ${w[$j]}"; done
            walk "$inner" $(($2 + 1)) ;;
        bash|sh|zsh|dash)
            for ((j = i + 1; j < n; j++)); do
                if [[ ${w[$j]} =~ $SHELL_C_RE ]]; then
                    a="${w[$j]//[!oO]/}"; j=$((j + 1 + ${#a}))
                    while [[ ${w[$j]:-} == [-+]?* ]]; do case "${w[$j]}" in [-+]*[oO]) j=$((j + 1)) ;; esac; j=$((j + 1)); done
                    nested "${w[$j]:-}" "$2"; return 0
                fi
            done
            [ $((i + 1)) -ge "$n" ] || [[ ${w[$((n - 1))]} == -* ]] && STDIN_SHELL=1 ;;
        git) git_command "$i" ;;
    esac
}
nested() {   # a shell of its own: its cd ends with it
    local save="$DIR" save_lost="$LOST"
    walk "$1" $(($2 + 1))
    DIR="$save"; LOST="$save_lost"
}
walk() {   # $1 = shell text, $2 = depth
    # Text that names no git command changes_index or git_command acts on needs no tokenizer run.
    [[ $2 -eq 0 || $1 =~ $WALK_RE ]] || return 0
    if [ "$2" -gt 3 ]; then
        [[ $1 == *commit* ]] && unresolved "a command nested more than 3 levels deep"
        return 0
    fi
    local line text="$1" segs ended=""
    local -a stack=()
    # Back to source text: a word's marks are $, ` and newline.
    case "$text" in *[$'\033\034\036']*) text=$(printf '%s' "$text" | tr '\033\034\036' '`$\n') ;; esac
    segs=$(printf '%s\n' "$text" | awk -v PAREN=1 -v SUBS=1 -f "$TOKENIZER")
    while IFS= read -r line; do
        case "$line" in
            '') ;;
            "$GS$GS"*) ended="${line#"$GS$GS"}" ;;
            "$GS"*) nested "${line#"$GS"}" "$2" ;;   # $( ) and `...`: out=$(git commit …)
            '(') stack+=("$DIR$US$LOST") ;;
            ')') if [ ${#stack[@]} -gt 0 ]; then
                     DIR="${stack[${#stack[@]}-1]}"; LOST="${DIR#*"$US"}"; DIR="${DIR%%"$US"*}"
                     unset 'stack[${#stack[@]}-1]'
                 fi ;;
            *) one_command "$line" "$2" ;;
        esac
    done <<< "$segs"
    case "$ended" in
        END) ;;
        OPEN) unread "it ends inside an open quote or \$( ). Close it. If it is closed, write the message to a file and use git commit -F" ;;
        *) unread "awk failed. Check that awk works, and reinstall the cklph-os plugin if it does" ;;
    esac
}
walk "$COMMAND" 0
# A script fed to a shell on stdin (bash <<EOF) is not tokenized, so match its text instead.
if [ "$COMMITS" = 0 ] && [ "$STDIN_SHELL" = 1 ] \
    && [[ ${COMMAND//$'\n'/;} =~ (^|[\;\&\|\(])[[:space:]]*([^[:space:]\;\&\|]*/)?git([[:space:]]+-[^\;\&\|]*)?[[:space:]]+commit([[:space:]]|$) ]]; then
    cannot "the commit is in a script on stdin"
    found_commit
fi
[ "$COMMITS" -gt 0 ] || exit 0
cd "$COMMIT_DIR" || unresolved "'$COMMIT_DIR' is not a directory"

# Skip merge commits — CI is the right gate for release merges (dev -> staging -> main),
# not this hook. MERGE_HEAD exists during an in-progress merge and is cleared on commit.
# This avoids the gate failing on the thousands of unchanged-but-restaged files a merge
# can produce (e.g. after a tree-wide formatter change).
if git rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
    echo "pre-commit-gate: skipping merge commit — CI is the gate for merges"
    exit 0
fi

TOP=$(git rev-parse --show-toplevel 2>/dev/null || pwd)

# One private report file per run (fixed /tmp names collided across concurrent sessions).
GATE_LOG=$(mktemp "${TMPDIR:-/tmp}/cklph-gate.XXXXXX") || GATE_LOG=/dev/null
NEXT=""   # temporary index and object store, set only when this call stages something itself
trap '[ "$GATE_LOG" != /dev/null ] && rm -f "$GATE_LOG"; [ -n "$NEXT" ] && rm -rf "$NEXT"' EXIT

# git at the repo top (a pathspec like *.ts only matches below the folder git runs in), reading the
# index this commit will use.
index_env() {
    if [ -n "$NEXT" ]; then
        GIT_INDEX_FILE="$NEXT/index" GIT_OBJECT_DIRECTORY="$NEXT/objects" \
            GIT_ALTERNATE_OBJECT_DIRECTORIES="$OBJECTS${GIT_ALTERNATE_OBJECT_DIRECTORIES:+:$GIT_ALTERNATE_OBJECT_DIRECTORIES}" "$@"
    else
        "$@"
    fi
}
# Paths this commit adds or changes, NUL-separated. --no-renames: a renamed file is an added file here,
# so its new content is checked too.
staged() { index_env git -C "$TOP" diff --cached --no-renames --diff-filter=ACMT -z --name-only -- "$@" 2>/dev/null; }

for ((k = 0; k < NBAD; k++)); do
    # A change in some other repo does not change this commit.
    [ -d "${BAD_DIRS[$k]}" ] && [ "$(cd "${BAD_DIRS[$k]}" && git rev-parse --show-toplevel 2>/dev/null)" != "$TOP" ] && continue
    unstaged "${BAD_WHY[$k]}"
done
if [ "$NADD" -gt 0 ]; then
    OBJECTS=$(cd "$(git rev-parse --git-path objects 2>/dev/null)" 2>/dev/null && pwd -P) \
        || unstaged "'$COMMIT_DIR' is not a git repository yet"
    NEXT=$(mktemp -d "${TMPDIR:-/tmp}/cklph-gate-index.XXXXXX") && mkdir "$NEXT/objects" || unstaged "no temporary folder"
    REAL_INDEX=$(git rev-parse --git-path index)
    # -p keeps the timestamp, which git compares with each file's to notice a same-second edit.
    if [ -f "$REAL_INDEX" ]; then cp -p "$REAL_INDEX" "$NEXT/index" || unstaged "the index could not be copied"; fi
    for ((k = 0; k < NADD; k++)); do
        d="${ADD_DIRS[$k]}"
        [ -d "$d" ] || unstaged "'$d' does not exist yet"
        # An add in some other repo does not change this commit.
        [ "$(cd "$d" && git rev-parse --show-toplevel 2>/dev/null)" = "$TOP" ] || continue
        IFS="$US" read -r -a args <<< "${ADD_ARGS[$k]}"
        (cd "$d" && index_env git -c core.hooksPath=/dev/null -c core.fsmonitor=false -c core.splitIndex=false add ${args[@]+"${args[@]}"}) > "$GATE_LOG" 2>&1 \
            || unstaged "git add ${args[*]-} fails before the call runs: $(head -1 "$GATE_LOG")"
    done
fi

# Safety net for unusually large stages (bulk reformats, mass refactors).
# The gate's value is incremental quality on dev commits; on 500+ file stages it's
# slower than useful AND can trip on files eslint would normally ignore via its own
# discovery + ignore rules (we pass files explicitly here, which bypasses .eslintignore).
# Trust CI for bulk changes.
STAGED_COUNT=$(staged . | tr -dc '\0' | wc -c | tr -d ' ')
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

# Staged TS/TSX files (presence check). Reused by ESLint and Semgrep below.
HAS_STAGED=$(staged '*.ts' '*.tsx' | tr '\0' '\n')
READ_FILES=0   # set when a check below reads staged files from the working tree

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
# -z gives raw paths: without it git quotes and escapes a name like café.test.ts, which then matches
# neither is_test_path nor the raw path tsc prints.
STAGED_TESTS=""; TESTS_ONLY=0; CODE_COUNT=0
while IFS= read -r -d '' f; do
    CODE_COUNT=$((CODE_COUNT + 1))
    if is_test_path "$f"; then STAGED_TESTS="$STAGED_TESTS$f"$'\n'; else TESTS_ONLY=2; fi
done < <(index_env git -C "$TOP" diff --cached -z --name-only -- '*.ts' '*.tsx' '*.mts' '*.cts' '*.js' '*.jsx' '*.mjs' '*.cjs' 2>/dev/null)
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
        has_eslint_config "$TOP/$d" && { printf '%s' "$d"; return 0; }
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
    done < <(staged '*.ts' '*.tsx')
    [ "$NO_CONFIG" -gt 0 ] && echo "SKIP: $NO_CONFIG staged file(s) outside any ESLint config"
    while IFS= read -r root; do
        [ -z "$root" ] && continue
        label="$root"; [ "$root" = "." ] && label="repo root"
        if ! bin=$(local_bin eslint "$TOP/$root"); then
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
        # The output is captured whole: piped into grep -q, a --help still printing dies of SIGPIPE
        # and pipefail reads that as "no such flag".
        if is_flat_config "$TOP/$root"; then
            help=$(cd "$TOP/$root" && "$bin" --help 2>/dev/null)
            [[ $help == *--no-warn-ignored* ]] && args+=(--no-warn-ignored)
        fi
        READ_FILES=1
        if ! awk -F'\t' -v r="$root" '$1 == r { print $2 }' "$ROOTS_LIST" \
            | while IFS= read -r f; do printf '%s\0' "${f#"$prefix"}"; done \
            | (cd "$TOP/$root" && xargs -0 "$bin" "${args[@]}") > "$GATE_LOG" 2>&1; then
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
if command -v semgrep >/dev/null 2>&1 && [ -d "$TOP/.semgrep" ] && [ -n "$HAS_STAGED" ]; then
    READ_FILES=1
    if ! staged '*.ts' '*.tsx' \
        | (cd "$TOP" && xargs -0 semgrep scan --config .semgrep/ --severity ERROR --quiet --error) > "$GATE_LOG" 2>&1; then
        echo "FAIL: Semgrep ERROR-level findings" >&2
        tail -10 "$GATE_LOG" >&2
        FAILURES=$((FAILURES + 1))
    else
        echo "PASS: Semgrep"
    fi
elif ! command -v semgrep >/dev/null 2>&1; then
    echo "SKIP: Semgrep not installed"
elif [ ! -d "$TOP/.semgrep" ]; then
    echo "SKIP: no .semgrep/ config in this repo"
else
    echo "SKIP: No staged .ts/.tsx files for Semgrep"
fi

# ESLint and Semgrep read files from disk. Where disk and the commit differ, their answer is about the
# wrong version, so it can't count as a pass.
if [ "$READ_FILES" = 1 ]; then
    while IFS= read -r -d '' f; do
        if [[ $'\n'"$HAS_STAGED"$'\n' == *$'\n'"$f"$'\n'* ]]; then
            echo "FAIL: $f has changes that are not staged, so the checks read a different version than the commit holds. Stage it fully, or stash the rest (git stash push --keep-index)." >&2
            FAILURES=$((FAILURES + 1))
        fi
    done < <(index_env git -C "$TOP" diff -z --name-only -- '*.ts' '*.tsx' 2>/dev/null)
fi

# 4. cklph skill description sanity — colon-space inside a frontmatter description value re-parses
#    as a nested YAML key and breaks plugin loading.
echo "--- Skill Description Sanity ---"
STAGED_SKILLS=$(staged '*SKILL.md' | tr '\0' '\n')
if [ -n "$STAGED_SKILLS" ]; then
    DESC_BAD=0
    while IFS= read -r f; do
        [ -z "$f" ] && continue
        # Pull the description value (line after `description:`), check for ": " (colon-space).
        # The staged blob, not the file on disk: `:path` is read from the repo top wherever this runs.
        if ! index_env git show ":$f" > "$GATE_LOG" 2>/dev/null; then
            echo "FAIL: could not read the staged $f, so its description was not checked" >&2
            DESC_BAD=1; continue
        fi
        desc_val=$(awk '/^description:/{sub(/^description:[ ]*/, ""); print; exit}' "$GATE_LOG")
        # A quoted scalar may contain ": " (valid YAML); only a plain scalar re-parses as a key.
        # Skip it only when the quote is closed on the same line (optionally followed by a
        # comment): an unterminated quote is broken frontmatter and falls through to the check.
        desc_val="${desc_val%"${desc_val##*[![:space:]]}"}"
        case "$desc_val" in
            \"*\"|\'*\'|\"*\"[[:space:]]#*|\'*\'[[:space:]]#*) continue ;;
        esac
        if [[ $desc_val == *': '* ]]; then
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
    [ "$NADD" -gt 0 ] && echo "The files were read as they are now. If this call deletes or rewrites one before it stages, do that and the staging in one call, then run git commit in the next." >&2
    exit 2
fi

if [ "${STAGED_COUNT:-0}" = 0 ]; then
    echo "No added or changed file is staged, so no file was checked. Commit allowed."
else
    echo "All checks passed. Commit allowed."
fi
exit 0
