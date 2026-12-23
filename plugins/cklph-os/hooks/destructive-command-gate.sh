#!/bin/bash
# Destructive-command gate for Claude Code (cklph-os). PreToolUse hook, matcher: Bash.
#
# Blocks a Bash tool call that would destroy work or data, and names a safer alternative.
# Exit 2 + reason on stderr = block (same convention as pre-commit-gate.sh). Exit 0 = allow.
#
# BLOCKS
#   rm -r / rm -rf          against /, ~, $HOME, ., .., *, $PWD, the repo root (also with /*),
#                           and .* globs, which take .git (also under a root: ~/.*, /.*). Targets
#                           are compared by where they lead, so ../repo, /x/../repo, ${HOME:?}, a
#                           literal cd earlier in the call and any folder above a root count too.
#                           The repo's .git is a root as well
#   git push --force / -f   and +refspec pushes. --force-with-lease alone is allowed.
#   git push --mirror       overwrites AND deletes remote refs to match local
#   git push --prune        deletes remote branches that have no local counterpart
#   git reset --hard
#   git checkout .          (and `git checkout -- .`, `-p .`, `git restore .` without --staged)
#   git clean -f            any forced clean (-f, -fd, -fdx) unless -n / --dry-run is present
#   --no-verify             on any git command; also `git commit -n`
#   DROP TABLE / DROP DATABASE / DROP SCHEMA / TRUNCATE
#                           when a SQL client (psql, mysql, mariadb, sqlite3, `wp db query`, or one
#                           of those as the command inside docker/podman/kubectl exec or run) is a
#                           command in the call
#   wp db drop / wp db reset
#   docker system prune / docker volume prune   (podman too)
#   chmod that makes it world-writable: octal with others' write bit (777, 666, 1777, 0002) or a
#                           symbolic a/o write (a+rwx, go=rwx, o+w)
#   npm|pnpm|yarn|bun publish   unless --dry-run
#   supabase db reset       with --linked, --db-url or --project-ref (remote). Plain reset is local.
#   Command strings are unpacked and checked the same way, up to 3 levels deep: bash/sh/zsh/dash -c
#   (options and -- after -c are skipped, as the shell does), eval, su -c, env -S (also clustered:
#   -iS), npx/npm exec -c, bun exec, watch. Deeper nesting is BLOCKED.
#   Wrappers are seen through, including option values and GNU long-option prefixes: sudo, doas,
#   env, nice, timeout, time, exec, command, builtin, nohup, npx/bunx, npm|pnpm|yarn|bun exec
#   (with a version, as in supabase@latest), `pnpm supabase …` and `npm run supabase -- …`,
#   stdbuf, ionice, chrt, setsid, caffeinate; and shells inside docker/podman/kubectl exec.
#   Shell grammar and redirections in front of a command are skipped (`do git …`, `if …; then …`,
#   `{ …; }`, `! …`, `>/dev/null git …`, `<<< x git …`). git options match by the shortest prefix
#   git accepts (`--h` for reset, `--m` for push), short clusters are read (`commit -nm`) and option
#   VALUES are skipped (`commit -m "- fix"` is not `-n`); wp-cli flags may sit anywhere.
#   Command names match case-insensitively (macOS file systems are, so `GIT reset --hard` runs
#   git), and line continuations are followed the way the shell does.
#
# ESCAPE HATCH
#   A command that starts with the literal prefix `CKLPH_ALLOW_DESTRUCTIVE=1 ` is not checked. The
#   agent writes that prefix, so the gate answers "ask": Claude Code then puts the call to the user
#   (and denies it in a -p run, where nobody can answer). A permission mode or setting may still skip
#   the prompt, so this makes a self-granted bypass harder, not impossible. The bypass
#   shows in the transcript and covers the whole Bash call: everything chained after it with && ; |
#   is exempt too, so never chain other commands onto it. The variable is never read from the
#   environment, so exporting it does nothing. Ask the user before using it.
#
# DOES NOT CATCH (a guard rail against mistakes, not containment of a model that means to get past it)
#   - Anything hidden from the command text: scripts (`./wipe.sh`, `npm run nuke`), aliases,
#     SQL in a file (`psql -f drop.sql`), commands assembled from variables (`$CMD`).
#   - Commands inside $(...) or backticks, and xargs/find -exec/-delete targets.
#   - Names built with ANSI-C quoting ($'\x72m') or parameter expansion. Plain quote-splitting
#     (r""m, g''it, and 'DR'"OP TABLE" anywhere in a call that runs a SQL client) IS caught.
#   - Wrappers not listed above (xargs, parallel, flock, nsenter, ssh host '...'), and option forms
#     no real tool accepts the same way everywhere (`sudo -h host`).
#   - Commands fed to a shell on stdin: `echo '…' | bash`, `bash <<< '…'`, `bash <<'EOF'`.
#   - Brace-expanded command names ({git,reset,--hard}); `coproc`; `{fd}>file` redirections; git
#     aliases defined inline (`git -c alias.n="reset --hard" n`); names spelled with ANSI-C escapes
#     ($'\x72m'); `docker run` options that take a value but are not in the gate's list may be read
#     as the image; `sudo -h host`.
#   - rm glob spellings beyond those above ({*,.*}, ?*, */*, **/*); chmod modes copied from
#     another class (o=u); SQL hidden by comments other than /* */; npm command abbreviations
#     (`npm publ`).
#   - `case` arms, functions defined and called in the same call, and hooks skipped through
#     `git -c core.hooksPath=…`.
#   - rm against other important paths (/etc, ~/.ssh, a sibling repo). Only the roots above. A cd
#     inside ( ) is read as if it lasted, and symlinks are not followed.
#   - Other destructive git: branch -D, stash drop/clear, push --delete, checkout -f, switch
#     --discard-changes, update-ref, filter-branch, and rm of single files or folders inside .git.
#     Publishing through another tool (npx changeset publish, lerna publish, semantic-release). Other data loss: docker compose down -v, kubectl delete,
#     dropdb, DELETE without WHERE, hooks skipped via HUSKY=0 or core.hooksPath.
#   - Non-Bash tools (Write/Edit can still overwrite files; MCP tools can still run SQL).
#   It catches the common accidental forms. The prose rule in security-hardening and AGENTS.md
#   covers the rest, and still applies on surfaces where hooks do not run.
#
# PARSING
#   The payload is JSON with quotes and escapes in it, so it is read with jq, else python3 (stdlib
#   json). If neither exists the gate fails OPEN with a one-line warning, matching pre-commit-gate.
#   The command is then tokenized quote-aware (awk): quoted text stays inside its word, so
#   `echo "git reset --hard"` and `grep "DROP TABLE" migrations/` are not commands and pass.
#   Heredoc bodies are skipped for command detection; one that never closes is read as commands.
#   The tokenizer is lib/shell-tokenizer.awk. The gate BLOCKS if that file is missing, if awk fails,
#   and if the text ends inside an open quote or $( ), where a command can hide.
#   bash 3.2 compatible. Speed: ~25-50 ms for a normal call; ~0.4 s for a 58 KB one; ~3 s for 2000
#   chained commands. Not linear in every shape: each bash -c / eval / env -S string costs one more
#   tokenizer run (~5 ms), so 1000 of them in one call take several seconds; one word of 100 KB+ or
#   tens of thousands of backticks take 10 s+.
#   Past Claude Code's hook timeout a hook does not block. Never use ${var//…} on the whole
#   command here (quadratic in bash 3.2; a 41 KB command once took 164 s), and never fork per word.

set -o pipefail

INPUT=$(cat 2>/dev/null || true)
[ -z "$INPUT" ] && exit 0

if command -v jq >/dev/null 2>&1; then
    CMD=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null) || CMD=""
elif command -v python3 >/dev/null 2>&1; then
    CMD=$(printf '%s' "$INPUT" | python3 -I -c '
import json, sys
try:
    d = json.load(sys.stdin)
    c = (d.get("tool_input") or {}).get("command") or ""
    sys.stdout.write(c if isinstance(c, str) else "")
except Exception:
    pass
' 2>/dev/null) || CMD=""
else
    echo "destructive-command-gate: neither jq nor python3 found; skipping destructive-command check" >&2
    exit 0
fi
[ -z "$CMD" ] && exit 0
# The tokenizer uses \036 and \037 as separators, so input may not contain them.
case "$CMD" in *$'\036'*|*$'\037'*) CMD=$(printf '%s' "$CMD" | tr '\036\037' '__') ;; esac

# Escape hatch: a literal prefix, exempting the whole Bash call (leading whitespace ignored).
TRIMMED="${CMD#"${CMD%%[![:space:]]*}"}"
case "$TRIMMED" in
    "CKLPH_ALLOW_DESTRUCTIVE=1 "*)
        # The agent writes the prefix, so the prefix alone is no approval: have the client ask.
        printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"destructive-command-gate is switched off for this whole call by the CKLPH_ALLOW_DESTRUCTIVE=1 prefix. Approve only if you asked for exactly this command."}}'
        exit 0 ;;
esac

# Fast path: nothing that any rule could match. Matched with quotes, backslashes and newlines
# removed, so a quote-split name (r""m) or a continuation (g\<newline>it) cannot skip the tokenizer,
# which rejoins them. One tr, only when the text has a quote or backslash: bash 3.2's ${var//…} is
# quadratic and took minutes on a 40 KB command.
STRIPPED="$CMD"
case "$CMD" in *[\"\'\\]*) STRIPPED=$(printf '%s' "$CMD" | tr -d '\042\047\134\012') ;; esac
shopt -s nocasematch
if ! [[ $STRIPPED =~ (rm|git|docker|podman|chmod|publish|supabase|wp|no-verify|drop|truncate|eval|-c|-S) ]]; then
    shopt -u nocasematch
    exit 0
fi
shopt -u nocasematch

# The tokenizer ships beside this file. Without it nothing below can be read, so block.
case "$0" in */*) TOKENIZER="${0%/*}/lib/shell-tokenizer.awk" ;; *) TOKENIZER="lib/shell-tokenizer.awk" ;; esac
if [ ! -r "$TOKENIZER" ]; then
    echo "destructive-command-gate: BLOCKED: $TOKENIZER is missing, so this command cannot be checked. Reinstall the cklph-os plugin." >&2
    exit 2
fi

US=$'\037'; GS=$'\035'
REDIR_RE='^[0-9]*[<>]'; BARE_REDIR_RE='^[0-9]*[<>]+[&|]?$'; SHELL_C_RE='^-[A-Za-z]*c[A-Za-z]*$'; ASSIGN_RE='^[A-Za-z_][A-Za-z0-9_]*\+?='
REPO_ROOT=""; REPO_ROOT_DONE=0
SQLRE='(^|[^a-z_])(drop([[:space:]]|/\*[^*]*\*/)+(table|database|schema)|truncate)([^a-z_(]|$)'
CMD_SQL=""   # whether the raw text matches SQLRE: computed once, on first need

# lc VAR TEXT: VAR = TEXT lowercased, in pure bash (a tr fork per capitalised word made 500 segments
# take seconds). TEXT over 1024 characters is returned unchanged: no command name or path we compare
# is that long, and the loop is per character.
UPPER=ABCDEFGHIJKLMNOPQRSTUVWXYZ; LOWER=abcdefghijklmnopqrstuvwxyz
lc() {
    local s="$2" out="" ch k pre
    if [[ $s =~ [A-Z] ]] && [ "${#s}" -le 1024 ]; then
        for ((k = 0; k < ${#s}; k++)); do
            ch="${s:$k:1}"
            # An explicit set, not [A-Z]: in many locales that range also matches lowercase.
            case "$ch" in [ABCDEFGHIJKLMNOPQRSTUVWXYZ]) pre="${UPPER%%"$ch"*}"; ch="${LOWER:${#pre}:1}" ;; esac
            out="$out$ch"
        done
        s="$out"
    fi
    printf -v "$1" '%s' "$s"
}

block() {
    {
        echo "destructive-command-gate: BLOCKED ($1)."
        echo "Safer: $2"
        echo "If the user explicitly wants this exact command, ask them first, then rerun it with the prefix CKLPH_ALLOW_DESTRUCTIVE=1. The prefix exempts the WHOLE tool call, so run the approved command on its own, with nothing chained to it."
    } >&2
    exit 2
}

# Paths compare case-insensitively on macOS, whose file systems are (/users/x is /Users/x).
same_path() {
    [ "$1" = "$2" ] && return 0
    case "${OSTYPE:-}" in darwin*) ;; *) return 1 ;; esac
    local x y; lc x "$1"; lc y "$2"; [ "$x" = "$y" ]
}

# script_after J: sets SCRIPT to what a shell runs for `-c` at index J of the caller's word array
# `w` (bash scoping: the calling check_segment's local). Shells skip options and `--` after -c
# (`bash -c -- '…'`, `bash -c -x '…'`), and -o/-O take a value (`bash -c -o pipefail '…'`).
# Sets a variable rather than echoing (a $( ) fork per -c was slow) and reads `w` in place
# rather than copying it: a copy per -c made `… -c x -c x …` quadratic. Also sets SCRIPT_END, the
# index scanning stopped at, so a caller can resume there instead of rescanning the same options.
script_after() {
    local j=$(( $1 + 1 )) nw=${#w[@]}
    # Each o/O inside the -c cluster takes a value word first (bash -co pipefail '…').
    local cw="${w[$1]}" oo
    case "$cw" in -[!-]*) oo="${cw//[!oO]/}"; j=$((j + ${#oo})) ;; esac
    SCRIPT=""
    while [ "$j" -lt "$nw" ]; do
        case "${w[$j]}" in
            --) SCRIPT="${w[$((j + 1))]:-}"; j=$((j + 1)); break ;;
            [-+]o|[-+]O|[-+]*[oO]) j=$((j + 2)) ;;
            -*|+*) j=$((j + 1)) ;;
            *) SCRIPT="${w[$j]}"; break ;;
        esac
    done
    SCRIPT_END=$j
}

# git accepts any unique prefix of a long option: pfx WORD FULL MIN is true when WORD is at least
# MIN characters and FULL starts with it (pfx --har --hard 4).
pfx() { [ "${#1}" -ge "$3" ] && [[ $2 == "$1"* ]]; }

# fold BASE PATH: FOLDED = PATH joined to the absolute, already folded BASE, with . and .. resolved as
# text. Empty when it cannot be worked out: BASE unknown, or PATH longer than any real path.
fold() {
    local rest="$2" part
    FOLDED="$1"
    [ "${#rest}" -gt 4096 ] && { FOLDED=""; return; }
    case "$rest" in /*) FOLDED="/" ;; esac
    [ -z "$FOLDED" ] && return
    FOLDED="${FOLDED%/}"
    while [ -n "$rest" ]; do
        part="${rest%%/*}"
        case "$rest" in */*) rest="${rest#*/}" ;; *) rest="" ;; esac
        case "$part" in ''|.) ;; ..) FOLDED="${FOLDED%/*}" ;; *) FOLDED="$FOLDED/$part" ;; esac
    done
    [ -n "$FOLDED" ] || FOLDED="/"
}

# load_cwd: VCWD = the directory the call starts in, read from the payload once and only when an rm
# or cd needs it, so an ordinary call pays no extra fork.
VCWD=""; VCWD_DONE=0
load_cwd() {
    [ "$VCWD_DONE" = 1 ] && return
    VCWD_DONE=1
    if command -v jq >/dev/null 2>&1; then
        VCWD=$(printf '%s' "$INPUT" | jq -r '.cwd // empty | strings' 2>/dev/null)
    else
        VCWD=$(printf '%s' "$INPUT" | python3 -I -c '
import json, sys
c = json.load(sys.stdin).get("cwd")
sys.stdout.write(c if isinstance(c, str) else "")' 2>/dev/null)
    fi
    case "$VCWD" in /*) ;; *) VCWD="$PWD" ;; esac
    fold / "${VCWD#/}"; VCWD="$FOLDED"
}

# A path that starts with ~ or one of the variables whose value is known here: EXPANDED = the path
# with it filled in. Any other text is returned as it is.
HEADVAR_RE='^\$(HOME|PWD|CLAUDE_PROJECT_DIR)(/.*)?$'
expand_head() {
    EXPANDED="$1"
    local name="" tail=""
    case "$1" in
        \~|\~/*) name=HOME; tail="${1#\~}" ;;
        *) [[ $1 =~ $HEADVAR_RE ]] && { name="${BASH_REMATCH[1]}"; tail="${BASH_REMATCH[2]}"; } ;;
    esac
    case "$name" in
        HOME) [ -n "${HOME:-}" ] && EXPANDED="${HOME%/}$tail" ;;
        CLAUDE_PROJECT_DIR) [ -n "${CLAUDE_PROJECT_DIR:-}" ] && EXPANDED="${CLAUDE_PROJECT_DIR%/}$tail" ;;
        PWD) EXPANDED=".$tail" ;;
    esac
}

# Does deleting $1 delete the root $2, that is, are they the same directory or is $1 above it?
covers() {
    [ -n "$2" ] || return 1
    local r="${2%/}"
    same_path "$1" "$r" && return 0
    [ "${#1}" -lt "${#r}" ] && [ "${r:${#1}:1}" = / ] && same_path "$1" "${r:0:${#1}}"
}

# Is an rm target one of the roots we refuse to delete recursively?
BRACED_RE='^\$\{(HOME|PWD|CLAUDE_PROJECT_DIR)(%/|:?[-?=][^}]*)?\}(.*)$'
is_root_target() {
    local t="$1"
    # ${HOME:?} and ${HOME:-x} name the same directory as $HOME.
    [[ $t =~ $BRACED_RE ]] && t="\$${BASH_REMATCH[1]}${BASH_REMATCH[3]}"
    case "$t" in ./?*) t="${t#./}" ;; esac
    while [ "${#t}" -gt 1 ] && [ "${t%/}" != "$t" ]; do t="${t%/}"; done     # */ is *
    while [[ $t == *'**'* ]]; do t="${t/\*\*/*}"; done                          # ** is * (zsh: recursive)
    # A dotfile glob under a directory (~/.*, $HOME/.*, /.*) counts as that directory.
    case "$t" in */'.*'|*/'.[!.]*'|*/'.[^.]*'|*/'..?*'|*/'.??*'|*/'.?*'|*/'{.,}*'|*/'{,.}*') t="${t%/*}"; [ -z "$t" ] && return 0 ;; esac
    [ "$t" = "*" ] && return 0
    case "$t" in */\*) t="${t%/\*}"; [ -z "$t" ] && return 0 ;; esac
    while [ "${#t}" -gt 1 ] && [ "${t%/}" != "$t" ]; do t="${t%/}"; done
    case "$t" in
        # Dotfile globs: they take .git and every other hidden file with them.
        '.*'|'.[!.]*'|'.[^.]*'|'..?*'|'.??*'|'.?*'|'{.,}*'|'{,.}*') return 0 ;;
        /|"~"|.|..|'$HOME'|'${HOME}'|'$PWD'|'${PWD}'|'$CLAUDE_PROJECT_DIR'|'${CLAUDE_PROJECT_DIR}'|'$(pwd)'|'`pwd`'|'$(git rev-parse --show-toplevel)') return 0 ;;
    esac
    # Compare where the path leads, not how it is spelled: ../repo, /x/../repo, a cd earlier in the call.
    expand_head "$t"; t="$EXPANDED"
    # Another variable or a $( ) could be anything, and an empty word names nothing.
    case "$t" in ''|*[\$\`]*) return 1 ;; esac
    case "$t" in /*) ;; *) load_cwd ;; esac
    fold "$VCWD" "$t"; t="$FOLDED"
    [ -n "$t" ] || return 1
    [ "$t" = / ] && return 0
    covers "$t" "${HOME:-}" && return 0
    covers "$t" "${CLAUDE_PROJECT_DIR:-}" && return 0
    if [ "$REPO_ROOT_DONE" = 0 ]; then
        REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || true); REPO_ROOT_DONE=1
    fi
    # .git holds every commit that is not pushed yet.
    [ -n "$REPO_ROOT" ] && covers "$t" "$REPO_ROOT/.git" && return 0
    return 1
}

# pm_operand J: sets PM_I to the index of a package manager's first operand at or after J in the
# caller's `w`, past its options, their values and `workspace <name>`. `al` is the manager's name.
pm_operand() {
    PM_I=$1
    while [ "$PM_I" -lt "${#w[@]}" ]; do
        case "$al:${w[$PM_I]}" in
            *:--filter|*:-F|*:-C|*:--dir|*:--cwd|*:--prefix|*:--workspace|npm:-w|yarn:workspace) PM_I=$((PM_I + 2)) ;;
            *:-*) PM_I=$((PM_I + 1)) ;;
            *) return 0 ;;
        esac
    done
}

check_segment() {   # $1 = one simple command (words joined by \037), $2 = recursion depth
    local seg="$1" depth="$2"
    local -a w
    IFS="$US" read -r -a w <<< "$seg"
    local n=${#w[@]} i=0 j a cmd sub wp1="" wp2=""

    # Skip wrappers and env assignments to reach the real command. Options that take a value
    # consume it too, or `sudo -u root rm -rf /` would read `root` as the command and pass.
    #   shortv / longv  options whose value is the next word (long ones match by GNU-style prefix)
    #   strv / strl     options whose value IS a command line (env -S, npx -c): checked like bash -c
    # pkgrun=1 once a package runner is seen: its operand may carry a version (supabase@latest).
    local wrap shortv longv strv strl o ol k2 c2 sv al pkgrun=0
    while [ "$i" -lt "$n" ]; do
        a="${w[$i]}"
        if [[ $a =~ $ASSIGN_RE ]]; then i=$((i + 1)); continue; fi
        lc al "${a##*/}"
        [ "$pkgrun" = 1 ] && al="${al%%@*}"
        # Shell grammar in front of the real command: `do git …`, `then …`, `{ …`, `! …`.
        case "$al" in
            if|then|else|elif|do|while|until|'!'|'{'|'}') i=$((i + 1)); continue ;;
        esac
        # Redirections in front of it: `>/dev/null git …`, `2>&1 git …`, `> out.log git …`.
        if [[ $a =~ $REDIR_RE ]]; then
            [[ $a =~ $BARE_REDIR_RE ]] && i=$((i + 1))   # a bare operator's target is the next word
            i=$((i + 1)); continue
        fi
        # npm / pnpm / yarn / bun exec|dlx|x run a command, the same way npx does. Their own options
        # may come first (pnpm --filter web exec …).
        if [[ $al =~ ^(npm|pnpm|yarn|bun)$ ]]; then
            pm_operand "$((i + 1))"
            if [[ ${w[$PM_I]:-} =~ ^(exec|dlx|x)$ ]]; then
                # bun exec takes a shell SCRIPT, not a command: check its words as a command line.
                if [ "$al" = bun ] && [ "${w[$PM_I]}" = exec ]; then
                    sv=""; for ((j = PM_I + 1; j < n; j++)); do sv="$sv ${w[$j]}"; done
                    check_string "$sv" $((depth + 1)); return 0
                fi
                i=$PM_I; al=npx
            else
                # pnpm, yarn and bun also run a local binary by its bare name (pnpm supabase …), and
                # `run` takes a script or binary name. Only names this gate has rules for matter;
                # `rm` is left out because pnpm rm removes a dependency.
                o="${w[$PM_I]:-}"; [ "$al" = npm ] && o=""
                [[ ${w[$PM_I]:-} =~ ^(run|run-script)$ ]] && { pm_operand "$((PM_I + 1))"; o="${w[$PM_I]:-}"; }
                if [[ $o =~ ^(supabase|git|docker|podman|kubectl|wp|psql|mysql|mariadb|sqlite3|bash|sh|zsh|dash)$ ]]; then
                    i=$PM_I; continue
                fi
            fi
        fi
        case "$al" in
            sudo|doas|command|builtin|exec|time|nohup|nice|env|npx|bunx|timeout|stdbuf|ionice|chrt|setsid|caffeinate|watch)
                case "$al" in npx|bunx) pkgrun=1 ;; esac
                wrap="$al"; shortv=""; longv=""; strv=""; strl=""
                case "$wrap" in
                    sudo) shortv="ugpCDrtUTR"; longv="--user|--group|--prompt|--close-from|--chdir|--role|--type|--other-user|--command-timeout|--chroot|--host" ;;
                    doas) shortv="uCa" ;;
                    env) shortv="uCPLU"; longv="--unset|--chdir"; strv="S"; strl="--split-string" ;;
                    nice) shortv="n"; longv="--adjustment" ;;
                    time) shortv="fo"; longv="--format|--output" ;;
                    exec) shortv="a" ;;
                    npx|bunx) shortv="pw"; longv="--package|--workspace"; strv="c"; strl="--call" ;;
                    timeout) shortv="sk"; longv="--signal|--kill-after" ;;
                    stdbuf) shortv="ioe"; longv="--input|--output|--error" ;;
                    ionice) shortv="cnpPu"; longv="--class|--classdata|--pid|--pgid|--uid" ;;
                    chrt) shortv="TPD"; longv="--sched-runtime|--sched-period|--sched-deadline" ;;
                    caffeinate) shortv="tw" ;;
                    watch) shortv="n"; longv="--interval" ;;
                esac
                i=$((i + 1))
                while [ "$i" -lt "$n" ] && [[ ${w[$i]} == -* ]]; do
                    o="${w[$i]}"; i=$((i + 1))
                    [ "$o" = "--" ] && break
                    sv=""; ol=0
                    case "$o" in
                        --*=*) [ -n "$strl" ] && [[ "|$strl|" == *"|${o%%=*}"* ]] && { sv="${o#*=}"; ol=1; } ;;
                        --*) if [ -n "$strl" ] && [[ "|$strl|" == *"|$o"* ]]; then sv="${w[$i]:-}"; i=$((i + 1)); ol=1
                             elif [ -n "$longv" ] && [[ "|$longv|" == *"|$o"* ]]; then i=$((i + 1)); fi ;;
                        # Short cluster: a value letter at the END takes the next word
                        # (sudo -nu root); anywhere else the value is attached (nice -n10).
                        *) for ((k2 = 1; k2 < ${#o}; k2++)); do
                               c2="${o:$k2:1}"
                               if [ -n "$strv" ] && [ "$c2" = "$strv" ]; then
                                   if [ "$k2" -eq $((${#o} - 1)) ]; then sv="${w[$i]:-}"; i=$((i + 1)); else sv="${o:$((k2 + 1))}"; fi
                                   ol=1; break
                               fi
                               if [[ $shortv == *"$c2"* ]]; then
                                   [ "$k2" -eq $((${#o} - 1)) ] && i=$((i + 1))
                                   break
                               fi
                           done ;;
                    esac
                    if [ "$ol" = 1 ]; then
                        # env splits the string into more env ARGUMENTS (`env -S '-i cmd'`), so
                        # it goes back through env; npx -c hands it to a shell.
                        [ "$wrap" = env ] && sv="env $sv"
                        for ((j = i; j < n; j++)); do sv="$sv ${w[$j]}"; done
                        check_string "$sv" $((depth + 1)); return 0
                    fi
                done
                case "$wrap" in
                    # The first operand is a duration (timeout) or a priority (chrt).
                    timeout|chrt) i=$((i + 1)) ;;
                    # watch runs the rest through sh -c, quoted or not.
                    watch) sv=""; for ((j = i; j < n; j++)); do sv="$sv ${w[$j]}"; done
                           check_string "$sv" $((depth + 1)); return 0 ;;
                esac
                continue ;;
        esac
        if [[ $a =~ $ASSIGN_RE ]]; then i=$((i + 1)); continue; fi
        break
    done
    [ "$i" -ge "$n" ] && return 0
    # Lowercased: macOS file systems are case-insensitive, so `GIT reset --hard` runs git.
    lc cmd "${w[$i]##*/}"
    [ "$pkgrun" = 1 ] && cmd="${cmd%%@*}"
    # git run by another command (xargs git commit --no-verify, find … -exec git … --no-verify).
    if [ "$cmd" != git ]; then
        local sawgit=0
        for ((j = i + 1; j < n; j++)); do
            # Case-insensitive, as above (xargs GIT commit runs git); a glob, not lc, to stay fork- and loop-free.
            [[ ${w[$j]##*/} == [Gg][Ii][Tt] ]] && sawgit=1
            [ "$sawgit" = 1 ] && pfx "${w[$j]}" --no-verify 6 && block "--no-verify skips the repo's git hooks" \
                "fix what the hook reports and commit normally. If the hook itself is broken, say so and ask the user."
        done
    fi

    case "$cmd" in
        # Follow the directory, so a later relative rm target is read from where the shell will be.
        # A target that needs the shell ($VAR, cd -) leaves it unknown.
        cd|pushd|popd)
            load_cwd
            j=$((i + 1))
            while [[ ${w[$j]:-} == -?* ]]; do j=$((j + 1)); done
            if [ "$cmd" = popd ] || [ "${w[$j]:-}" = - ]; then VCWD=""
            else
                a="${w[$j]:-}"
                if [ "$j" -ge "$n" ] || [[ $a =~ $REDIR_RE ]]; then a="~"; fi
                expand_head "$a"
                case "$EXPANDED" in *[\$\`]*) VCWD="" ;; *) fold "$VCWD" "$EXPANDED"; VCWD="$FOLDED" ;; esac
            fi ;;
        su)
            for ((j = i + 1; j < n; j++)); do
                case "${w[$j]}" in
                    -c|-[A-Za-z]*c|--command|--session-command) script_after "$j"; check_string "$SCRIPT" $((depth + 1)); break ;;
                    --command=*|--session-command=*) check_string "${w[$j]#*=}" $((depth + 1)); break ;;
                esac
            done ;;
        bash|sh|zsh|dash)
            for ((j = i + 1; j < n - 1; j++)); do
                if [[ ${w[$j]} =~ $SHELL_C_RE ]]; then script_after "$j"; check_string "$SCRIPT" $((depth + 1)); break; fi
            done ;;
        eval)
            local rest=""
            j=$((i + 1)); [ "${w[$j]:-}" = "--" ] && j=$((j + 1))
            for ((; j < n; j++)); do rest="$rest ${w[$j]}"; done
            check_string "$rest" $((depth + 1)) ;;
        rm)
            local rec=0 endopts=0 hit=""
            local -a targets=()
            for ((j = i + 1; j < n; j++)); do
                a="${w[$j]}"
                if [ "$endopts" = 0 ]; then
                    case "$a" in
                        --) endopts=1; continue ;;
                        --*) pfx "$a" --recursive 3 && rec=1; continue ;;   # GNU rm takes --recur
                        -*) [[ $a == *[rR]* ]] && rec=1; continue ;;
                    esac
                fi
                targets+=("$a")
            done
            # Only a recursive rm resolves its targets: that reads the payload again and runs git.
            if [ "$rec" = 1 ]; then
                for a in ${targets[@]+"${targets[@]}"}; do is_root_target "$a" && { hit="$a"; break; }; done
            fi
            [ "$rec" = 1 ] && [ -n "$hit" ] && block "recursive rm of '$hit', a root, home, repo or .git directory" \
                "name the exact directory to remove (rm -rf ./dist, rm -rf node_modules). To start over in a repo, git stash push -u -m \"...\" keeps it recoverable."
            ;;
        git)
            j=$((i + 1))
            while [ "$j" -lt "$n" ]; do
                case "${w[$j]}" in
                    -C|-c|--git-dir|--work-tree|--namespace|--exec-path|--config-env|--attr-source|--super-prefix|--list-cmds) j=$((j + 2)) ;;
                    -*) j=$((j + 1)) ;;
                    *) break ;;
                esac
            done
            sub="${w[$j]:-}"
            # Value-taking options per subcommand: their value is skipped, never read as flags, so
            # `git commit -m "- fix n+1"` is not `-n`. Short letters (cluster END takes the next word),
            # then long names, matched by prefix of at least 4 characters.
            local k q force=0 mirror=0 prune=0 hard=0 dot=0 staged=0 worktree=0 dry=0 nflag=0 nover=0 stop vlong
            case "$sub" in
                push) stop=o; vlong="--push-option|--receive-pack|--exec|--repo" ;;
                commit) stop=mFCct; vlong="--message|--file|--author|--date|--template|--reuse-message|--reedit-message|--fixup|--squash|--trailer|--cleanup|--pathspec-from-file" ;;
                clean) stop=e; vlong="--exclude" ;;
                grep) stop=efABCm; vlong="--regexp|--file|--max-count|--after-context|--before-context|--context" ;;
                log) stop=SGn; vlong="--grep|--author|--committer|--since|--until|--after|--before|--format|--pretty|--max-count" ;;
                *) stop=""; vlong="" ;;
            esac
            local eo=0
            for ((k = j + 1; k < n; k++)); do
                a="${w[$k]}"
                # After `--` every word is a path: only the `.` check below applies.
                if [ "$eo" = 1 ]; then
                    [ "$sub" = push ] && [[ $a == +* ]] && force=1   # git push -- origin +main still forces
                    case "$sub:$a" in checkout:.|checkout:./|checkout:\*|checkout::/|restore:.|restore:./|restore:\*|restore::/) dot=1 ;; esac
                    continue
                fi
                # Long options by unique prefix, the way git parses them; the minimums are the
                # shortest forms git 2.55 accepts (--h is --hard for reset, --m is --mirror for push).
                case "$a" in
                    --*=*) ;;
                    --) eo=1; continue ;;
                    --*) pfx "$a" --no-verify 6 && nover=1   # git am takes --no-v
                         [ "${#a}" -ge 4 ] && [ -n "$vlong" ] && [[ "|$vlong|" == *"|$a"* ]] && { k=$((k + 1)); continue; }
                         case "$sub" in
                             push) [ "$a" = --force ] && force=1; pfx "$a" --mirror 3 && mirror=1; pfx "$a" --prune 5 && prune=1 ;;
                             reset) pfx "$a" --hard 3 && hard=1 ;;
                             restore) pfx "$a" --staged 4 && staged=1; pfx "$a" --worktree 3 && worktree=1 ;;
                             clean) pfx "$a" --force 3 && force=1; pfx "$a" --dry-run 3 && dry=1 ;;
                         esac ;;
                    # Short clusters: read letters until one that takes a value (its value is the rest).
                    -?*) case "$sub" in
                             push) stop=o ;; commit) stop=mFCct ;; clean) stop=e ;; grep) stop=efABCm ;; log) stop=SGn ;; *) stop="" ;;
                         esac
                         for ((q = 1; q < ${#a}; q++)); do
                             c2="${a:$q:1}"
                             # commit -u<mode> / -S<keyid>: an attached value only, never the next word.
                             [ "$sub" = commit ] && [[ $c2 == [uS] ]] && break
                             if [ -n "$stop" ] && [[ $stop == *"$c2"* ]]; then
                                 [ "$q" -eq $((${#a} - 1)) ] && k=$((k + 1))   # value is the next word
                                 break
                             fi
                             case "$sub:$c2" in
                                 push:f|clean:f) force=1 ;;
                                 clean:n) dry=1 ;;
                                 commit:n) nflag=1 ;;
                                 restore:S) staged=1 ;;
                                 restore:W) worktree=1 ;;
                             esac
                         done ;;
                    +*) [ "$sub" = push ] && force=1 ;;
                esac
                case "$sub:$a" in
                    checkout:.|checkout:./|checkout:\*|checkout::/|restore:.|restore:./|restore:\*|restore::/) dot=1 ;;
                esac
            done
            [ "$nover" = 1 ] && block "--no-verify skips the repo's git hooks" \
                "fix what the hook reports and commit normally. If the hook itself is broken, say so and ask the user."
            case "$sub" in
                push) [ "$prune" = 1 ] && block "git push --prune deletes every remote branch that has no local counterpart" \
                    "delete the one remote branch by name (git push origin --delete <branch>) after checking it is merged."
                    [ "$mirror" = 1 ] && block "git push --mirror overwrites and deletes remote refs to match local" \
                    "push the specific branch (git push origin <branch>); delete a remote branch by name if that is the intent."
                    [ "$force" = 1 ] && block "git push --force overwrites the remote branch" \
                    "git fetch, then git push --force-with-lease, which refuses if someone else pushed since your fetch." ;;
                reset) [ "$hard" = 1 ] && block "git reset --hard discards uncommitted work" \
                    "git stash push -m \"before reset\" first (git stash pop brings it back), or git reset --keep, which refuses to drop local changes." ;;
                checkout) [ "$dot" = 1 ] && block "git checkout . discards every uncommitted change" \
                    "git restore <path> for the specific files, or git stash push -m \"...\" to keep the changes recoverable." ;;
                restore) [ "$dot" = 1 ] && { [ "$staged" = 0 ] || [ "$worktree" = 1 ]; } && block "git restore . discards every uncommitted change" \
                    "git restore <path> for the specific files, or git stash push -m \"...\" to keep the changes recoverable." ;;
                clean) [ "$force" = 1 ] && [ "$dry" = 0 ] && block "git clean -f deletes untracked files for good" \
                    "git clean -n (dry run) to list what would go, then delete the named paths, or git stash push -u -m \"...\" to keep them recoverable." ;;
                commit) [ "$nflag" = 1 ] && block "git commit -n skips the repo's git hooks" \
                    "fix what the hook reports and commit normally. If the hook itself is broken, say so and ask the user." ;;
            esac ;;
        docker|podman|kubectl|docker-compose|podman-compose)
            # --entrypoint sh makes the image's arguments a shell's: docker run --entrypoint sh img -c "…".
            local ep=""
            for ((j = i + 1; j < n; j++)); do
                case "${w[$j]}" in --entrypoint) ep="${w[$((j + 1))]:-}" ;; --entrypoint=*) ep="${w[$j]#*=}" ;; esac
            done
            if [[ ${ep##*/} =~ ^(bash|sh|zsh|dash)$ ]]; then
                # The first -c whose value is a script. docker's own -c (CPU shares) takes a bare
                # number and can come first (docker run -c 256 --entrypoint sh img -c "…").
                for ((j = i + 1; j < n - 1; j++)); do
                    if [[ ${w[$j]} =~ $SHELL_C_RE ]]; then
                        script_after "$j"
                        # Resume after the words just read: rescanning a run of -c -c … was quadratic.
                        if [[ $SCRIPT =~ ^[0-9]+$ ]]; then j=$SCRIPT_END; continue; fi
                        check_string "$SCRIPT" $((depth + 1)); break
                    fi
                done
            fi
            # A shell inside exec runs its -c string: docker exec db sh -c "…", including after other
            # shell options (bash -x -c, -euxo pipefail -c, --rcfile f -c). Each o/O in a short
            # cluster and --rcfile/--init-file take a value word, as in script_after.
            local sk oo
            for ((j = i + 1; j < n - 1; j++)); do
                [[ ${w[$j]##*/} =~ ^(bash|sh|zsh|dash)$ ]] || continue
                for ((sk = j + 1; sk < n; sk++)); do
                    # A bare number after -c is docker's CPU shares, so this "shell" was an option
                    # value (docker run --name bash -c 256 img bash -c …): keep looking. The first
                    # real script is checked and ends the scan, one tokenizer run per segment.
                    if [[ ${w[$sk]} =~ $SHELL_C_RE ]]; then
                        script_after "$sk"; [[ $SCRIPT =~ ^[0-9]+$ ]] && break
                        check_string "$SCRIPT" $((depth + 1)); break 2
                    fi
                    case "${w[$sk]}" in
                        --rcfile|--init-file) sk=$((sk + 1)) ;;
                        --*) ;;
                        [-+]*) oo="${w[$sk]//[!oO]/}"; sk=$((sk + ${#oo})) ;;
                        *) break ;;
                    esac
                done
                # Resume after the words just scanned, so each word is read once: rescanning from
                # every shell-named option value (bash -o bash -o …) was quadratic.
                j=$((sk - 1))
            done
            for ((j = i + 1; j < n - 1; j++)); do
                if [[ ${w[$j]} =~ ^(system|volume)$ ]] && [ "${w[$((j + 1))]}" = "prune" ]; then
                    block "$cmd ${w[$j]} prune deletes every unused image, container, network or volume" \
                        "remove the specific thing (docker image prune, docker rm <name>), and check docker system df first. Volumes hold database data."
                fi
            done ;;
        chmod)
            # World-writable = OTHERS get write: octal whose last digit has the 2 bit (777, 666,
            # 1777, 0002), or a symbolic clause giving a/o write (a+rwx, go=rwx, o+w).
            # Symbolic modes are applied clause by clause, so the NET effect on others' write decides
            # (a+rwx,o-w is fine; o-x+w is not).
            local m cl who rest op perms ww
            local -a cls
            # Only the MODE (first word after the options) is a mode; `chmod 644 2` names a file "2".
            j=$((i + 1))
            while [ "$j" -lt "$n" ] && [[ ${w[$j]} =~ ^(-[RfvhHLPc]+|--.*)$ ]]; do j=$((j + 1)); done
            if [ "$j" -lt "$n" ]; then
                m="${w[$j]}"; ww=0
                if [[ $m =~ ^0*[0-7]?[0-7]?[0-7]?[2367]$ ]]; then ww=1
                elif [[ $m =~ ^[ugoarwxXst,+=-]+$ ]]; then
                    IFS=, read -r -a cls <<< "$m"
                    for cl in "${cls[@]}"; do
                        who="${cl%%[+=-]*}"; rest="${cl#"$who"}"
                        while [ -n "$rest" ]; do
                            op="${rest:0:1}"; rest="${rest:1}"; perms="${rest%%[+=-]*}"; rest="${rest#"$perms"}"
                            [[ $who == *[ao]* ]] || continue
                            case "$op" in
                                +) [[ $perms == *w* ]] && ww=1 ;;
                                -) [[ $perms == *w* ]] && ww=0 ;;
                                =) if [[ $perms == *w* ]]; then ww=1; else ww=0; fi ;;
                            esac
                        done
                    done
                fi
                [ "$ww" = 1 ] && block "chmod $m makes it world-writable" \
                    "chmod 755 for directories or 644 for files, or grant the one user or group that needs it (chown, chmod g+w)."
            fi ;;
        npm|pnpm|yarn|bun)
            # `publish` as the package manager's own subcommand, not a script name (npm run publish).
            local pub=0 dryrun=0 prev=""
            for ((j = i + 1; j < n; j++)); do
                case "${w[$j]}" in
                    --) break ;;
                    -w|--workspace) j=$((j + 1)); continue ;;
                    publish) [[ $prev =~ ^(run|run-script)$ ]] || pub=1 ;;
                    --dry-run|--dry-run=true) dryrun=1 ;;
                esac
                [[ ${w[$j]} == -* ]] || prev="${w[$j]}"
            done
            [ "$pub" = 1 ] && [ "$dryrun" = 0 ] && block "$cmd publish is public and permanent for that version" \
                "$cmd publish --dry-run (or npm pack) to inspect exactly what would ship, then hand the real publish to the user."
            ;;
        supabase)
            local db=0 reset=0 remote=0
            for ((j = i + 1; j < n; j++)); do
                case "${w[$j]}" in
                    db) db=1 ;;
                    reset) [ "$db" = 1 ] && reset=1 ;;
                    --linked|--linked=*|--db-url|--db-url=*|--project-ref|--project-ref=*) remote=1 ;;
                esac
            done
            [ "$reset" = 1 ] && [ "$remote" = 1 ] && block "supabase db reset against a remote project wipes its data" \
                "plain supabase db reset resets the LOCAL stack only. For a remote, write a migration and supabase db push, or use a Supabase branch."
            ;;
        wp)
            # WP-CLI reads --flags and @aliases anywhere, so only the first two other words count:
            # wp --allow-root db reset, wp @staging db drop, wp db --yes reset.
            for ((j = i + 1; j < n; j++)); do
                case "${w[$j]}" in --*|@*) continue ;; esac
                if [ -z "$wp1" ]; then wp1="${w[$j]}"; else wp2="${w[$j]}"; break; fi
            done
            if [ "$wp1" = "db" ] && [[ $wp2 =~ ^(drop|reset)$ ]]; then
                block "wp db $wp2 deletes the WordPress database" \
                    "wp db export backup.sql first, and do it on staging, not the live site."
            fi ;;
    esac

    # SQL: a client is a command here AND the call contains DROP/TRUNCATE. Checked twice: on the raw
    # text (the only place heredoc bodies survive) and on this command's de-quoted words, so
    # quote concatenation ('DR'"OP TABLE") is seen the way the shell will run it.
    local sql=0
    case "$cmd" in
        psql|mysql|mariadb|sqlite3) sql=1 ;;
        wp) [ "$wp1" = "db" ] && [ "$wp2" = "query" ] && sql=1 ;;
        docker|podman|kubectl|docker-compose|podman-compose)
            # Only the command run inside exec/run counts. The first word after their options is the
            # container, image or pod (`docker run -d mysql`, `docker logs mysql` name things, not
            # clients); options that take a value skip it (`--name mysql`).
            local ex=0 tgt=0 exw=
            for ((j = i + 1; j < n; j++)); do
                if [ "$ex" = 0 ]; then [[ ${w[$j]} =~ ^(exec|run)$ ]] && { ex=1; exw="${w[$j]}"; }; continue; fi
                if [ "$tgt" = 0 ]; then
                    case "${w[$j]}" in
                        --) tgt=1 ;;
                        # -l is --label (takes a value) for run; for podman exec it is --latest: there is
                        # then no container word, so the next non-option word is already the command.
                        -l|--label|--latest) if [ "$exw" = run ]; then j=$((j + 1)); else tgt=1; fi ;;
                        -e|--env|--env-file|-u|--user|-w|--workdir|--name|-v|--volume|-p|--publish|--network|-h|--hostname|--entrypoint|--platform|-c|--container|-n|--namespace|--mount|--add-host|--restart|-m|--memory|--cpus|--pull|--log-driver|--log-opt|--cpu-shares|--ulimit|--device|--cap-add|--cap-drop|--dns|--ipc|--pid|--security-opt|--stop-signal|--tmpfs|--gpus) j=$((j + 1)) ;;
                        -*) ;;
                        *) tgt=1 ;;
                    esac
                    continue
                fi
                [[ ${w[$j]##*/} =~ ^(psql|mysql|mariadb|sqlite3)$ ]] && sql=1
            done ;;
    esac
    if [ "$sql" = 1 ]; then
        [ -z "$SEGWORDS" ] && SEGWORDS=$(printf '%s' "$SEGS" | tr '\036\037' '\n ')
        shopt -s nocasematch
        # Both matches are cached: re-scanning the whole call per psql segment was quadratic.
        if [ -z "$CMD_SQL" ]; then CMD_SQL=0; [[ $CMD =~ $SQLRE ]] && CMD_SQL=1; fi
        if [ -z "$SEG_SQL" ]; then SEG_SQL=0; [[ $SEGWORDS =~ $SQLRE ]] && SEG_SQL=1; fi
        if [ "$CMD_SQL" = 1 ] || [ "$SEG_SQL" = 1 ]; then
            shopt -u nocasematch
            block "DROP/TRUNCATE through a SQL client destroys data" \
                "write it as a reviewed migration, take a backup first (pg_dump / wp db export), or run it against a local database (supabase start, then supabase db reset)."
        fi
        shopt -u nocasematch
    fi
    return 0
}

unread() {   # the tokenizer's last line is missing
    echo "destructive-command-gate: BLOCKED: awk failed, so this command could not be checked. Check that awk works, and reinstall the cklph-os plugin if it does." >&2
    exit 2
}
check_string() {   # $1 = command text, $2 = recursion depth
    # Fail CLOSED on depth: silently allowing would let four layers of bash -c hide anything.
    [ "${2:-0}" -gt 3 ] && block "command nested more than 3 levels deep (bash -c / eval / env -S) cannot be checked" \
        "run the inner command directly, so it can be read."
    local ended="" segs segs2="" line text="$1" SEGS SEGWORDS="" SEG_SQL="" cwd0="$VCWD" zr=0
    # No word-based early exit here, unlike the top level: a nested string can hold just the SQL
    # client (`echo 'DROP TABLE t' | bash -c 'psql db'`), and the DROP check needs to see it.
    # A newline inside quotes reaches here as \036; a nested shell needs it back to see its own
    # line continuations (bash -c 'g\<newline>it …').
    case "$text" in *$'\036'*) text=$(printf '%s' "$text" | tr '\036' '\n') ;; esac
    segs=$(printf '%s\n' "$text" | awk -f "$TOKENIZER")
    # A heredoc inside $( ) can end at `EOF)` in bash but not in zsh: check both readings.
    case "$text" in *'$('*'<<'*) zr=1; segs2=$(printf '%s\n' "$text" | awk -v ZR=1 -f "$TOKENIZER") ;; esac
    # Every command's de-quoted words, for the SQL check: `echo 'DR''OP TABLE x' | psql` only reads
    # as DROP once the quotes are gone, and the SQL sits in the segment BEFORE the client. Built
    # lazily (tr, never ${var//…}: quadratic in bash 3.2) and only when a SQL client is present.
    # bash scopes `local` dynamically, so check_segment sees this string's copies.
    SEGS="$segs"$'\n'"$segs2"
    while IFS= read -r line; do
        case "$line" in ''|"$GS$GS"*) ended="$line" ;; *) check_segment "$line" "${2:-0}" ;; esac
    done <<< "$segs"
    case "$ended" in
        "$GS${GS}END") ;;
        "$GS${GS}OPEN") block "it ends inside an open quote or \$( ), so what follows that point cannot be read" \
            "close the quote or \$( ). If it is closed, put that part in a script file or a call of its own." ;;
        *) unread ;;
    esac
    if [ "$zr" = 1 ] && [ "$segs2" != "$segs" ]; then
        VCWD="$cwd0"   # the second reading starts from the same directory as the first
        ended=""
        while IFS= read -r line; do
            case "$line" in ''|"$GS$GS"*) ended="$line" ;; *) check_segment "$line" "${2:-0}" ;; esac
        done <<< "$segs2"
        [ -n "$ended" ] || unread
    fi
    [ "${2:-0}" -gt 0 ] && VCWD="$cwd0"   # a nested shell's cd ends with it
    return 0
}

check_string "$CMD" 0
exit 0
