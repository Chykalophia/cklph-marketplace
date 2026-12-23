#!/usr/bin/env bash
# Install the cklph-diagram skill, or package it for upload.
#
#   ./install.sh                 install to ~/.claude/skills/cklph-diagram
#   ./install.sh --bundle        build cklph-diagram.skill for claude.ai upload
#   ./install.sh --dir <path>    install somewhere else
#   ./install.sh --uninstall     remove an installed copy; refuses while it holds
#                                brand files or fonts that exist nowhere else
#   ./install.sh --uninstall --delete-brands
#                                remove it and those files too
#   ./install.sh --brands-from installed|repo
#                                which copy wins when a brand file differs
#
# Client brands are git-ignored and can be onboarded straight into the
# installed copy, so a reinstall never deletes one: brand files that exist only
# in the installed copy are carried over, and a brand file that differs between
# the two copies stops the install until --brands-from says which one wins. A
# bundle never contains them: it carries the four shipped brand files only.
#
# The skill folder is self-contained: SKILL.md, references/ (including the brand
# registry) and scripts/ all travel together, so the brand gate and the a11y
# lint work from an installed copy with no repo present.
set -euo pipefail

CALLER_DIR="$PWD"
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cd "$(dirname "$0")"

# Every python3 call below imports colorlib, which writes a __pycache__ next to
# the source. The install prunes those after copying, but the final "does the
# installed copy work?" check runs inside $DEST and would recreate one. Suppress
# bytecode instead of racing the cleanup.
export PYTHONDONTWRITEBYTECODE=1

SRC="skills/diagram"
# In the plugin the skill is cklph-diagram:diagram, so SKILL.md says
# `name: diagram`. A loose install or a claude.ai upload has no plugin
# namespace, so it keeps the full name. That way it still replaces the
# cklph-diagram skill that is already installed or uploaded.
NAME="cklph-diagram"
set_name() { sed -i.bak "1,/^---\$/ s/^name: .*/name: ${NAME}/" "$1/SKILL.md" && rm -f "$1/SKILL.md.bak"; }
DEST="${HOME}/.claude/skills/${NAME}"
MODE="install"
BRANDS_FROM=""
DELETE_BRANDS=""

while [ $# -gt 0 ]; do
  case "$1" in
    --bundle)    MODE="bundle"; shift ;;
    --uninstall) MODE="uninstall"; shift ;;
    --delete-brands) DELETE_BRANDS=1; shift ;;
    --dir)
      # A relative path means the directory the command was typed in, not this
      # script's folder.
      case "${2:-}" in
        '') echo "--dir takes a path" >&2; exit 2 ;;
        /*) DEST="$2/${NAME}" ;;
        *)  DEST="$CALLER_DIR/$2/${NAME}" ;;
      esac
      shift 2 ;;
    --brands-from)
      case "${2:-}" in installed|repo) BRANDS_FROM="$2" ;; *) echo "--brands-from takes 'installed' or 'repo'" >&2; exit 2 ;; esac
      shift 2 ;;
    -h|--help)   awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$SELF"; exit 0 ;;
    *)           echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

if [ -n "$DELETE_BRANDS" ] && [ "$MODE" != "uninstall" ]; then
  echo "--delete-brands only goes with --uninstall" >&2; exit 2
fi

[ -f "$SRC/SKILL.md" ] || { echo "run this from the repo root" >&2; exit 1; }

# Never install a skill whose own brand registry does not pass. An installed
# copy that fails AA is worse than no copy: it looks authoritative.
preflight() {
  echo "Validating SKILL.md frontmatter..."
  python3 - "$SRC/SKILL.md" << 'PYCHK' || exit 1
import re, sys, pathlib
# Frontmatter limits are enforced at upload time. Catching them here turns a
# rejected upload into a one-line local error.
LIMITS = {"name": 64, "description": 1024}
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
parts = text.split("---", 2)
if len(parts) < 3:
    sys.exit("FAILED: SKILL.md has no YAML frontmatter")
fm = parts[1]
bad = False
for field, limit in LIMITS.items():
    m = re.search(rf"^{field}:\s*(.+?)(?=\n[a-z_]+:|\Z)", fm, re.S | re.M)
    if not m:
        print(f"FAILED: frontmatter is missing '{field}'")
        bad = True
        continue
    value = m.group(1).strip()
    if len(value) > limit:
        print(f"FAILED: '{field}' is {len(value)} chars, limit is {limit} "
              f"(over by {len(value) - limit})")
        bad = True
    else:
        print(f"  {field}: {len(value)}/{limit}")
if bad:
    sys.exit(1)
PYCHK

  echo "Checking the brand registry before installing..."
  local listing slug mode
  if ! listing="$(python3 "$SRC/scripts/brand-tokens.py" --list)"; then
    echo "FAILED: the brand registry will not load. Not installing." >&2
    exit 1
  fi
  for slug in $(printf '%s\n' "$listing" | awk '$1=="live"{print $2}'); do
    for mode in light dark; do
      python3 "$SRC/scripts/brand-tokens.py" "$slug" --check --mode "$mode" >/dev/null \
        || { echo "FAILED: brand '$slug' does not pass AA in $mode mode. Not installing." >&2; exit 1; }
    done
  done
  echo "  registry ok"
}

# True when $2 is byte-identical to some committed version of repo path $1:
# the installed file is just out of date, so the repo's version can replace it.
# A file matching no committed version was edited in place, and stops the install.
# --follow walks back through the 3.7.0 move from skills/cklph-diagram/, so a
# copy installed before the move still counts as an older committed version.
was_committed() {
  git -C "$(dirname "$1")" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  [ -n "$(git -C "$(dirname "$1")" ls-files "$(basename "$1")")" ] || return 1
  local line h=""
  while IFS= read -r line; do
    case "$line" in
      '>'*) h="${line#>}" ;;
      '')   ;;
      *)    if git -C "$(dirname "$1")" show "${h}:${line}" 2>/dev/null | cmp -s - "$2"; then return 0; fi ;;
    esac
  done < <(git -C "$(dirname "$1")" log --follow --format='>%H' --name-only -- "$(basename "$1")")
  return 1
}

# One line per file in the installed brands folder $1, as "<state> <path>":
#   only     the repo has no such file
#   differ   the repo's file differs, and this one was edited in place
#   stale    an older committed version of the repo's file
#   same     identical to the repo's file
brand_files() {
  local ib="$1" rb="$SRC/references/brands" f rel state
  [ -d "$ib" ] || return 0
  while IFS= read -r f; do
    rel="${f#"$ib"/}"
    if [ ! -e "$rb/$rel" ]; then state=only
    elif cmp -s "$f" "$rb/$rel"; then state=same
    elif was_committed "$rb/$rel" "$f"; then state=stale
    else state=differ
    fi
    printf '%s %s\n' "$state" "$rel"
  done < <(find "$ib" \( -type f -o -type l \) ! -name .DS_Store | sort)
}

# The paths that brand_files put in state $1, from the listing on stdin.
in_state() { sed -n "s/^$1 //p"; }

LOCAL_BRANDS="${CKLPH_DIAGRAM_BRANDS:-${XDG_CONFIG_HOME:-$HOME/.config}/cklph-diagram/brands}"
SHIPPED_BRANDS="_default.md _template.md _example-stub.md cklph.md"

[ "$MODE" = "uninstall" ] || preflight

case "$MODE" in
  uninstall)
    if [ ! -d "$DEST" ]; then echo "nothing at $DEST"; exit 0; fi
    ib="$DEST/references/brands"
    # Client brands and licensed fonts are git-ignored, so the installed copy can
    # be the only one. A file saved unchanged in the local brands directory is safe.
    unsaved="$(brand_files "$ib" | { grep -E '^(only|differ) ' || true; } | while IFS= read -r line; do
      rel="${line#* }"
      cmp -s "$ib/$rel" "$LOCAL_BRANDS/$rel" || printf '%s\n' "$rel"
    done)"
    if [ -n "$unsaved" ] && [ -z "$DELETE_BRANDS" ]; then
      echo "REFUSED: $DEST holds brand files that exist nowhere else:" >&2
      printf '%s\n' "$unsaved" | sed 's/^/  /' >&2
      echo "Copy the ones you need from" >&2
      echo "  $ib" >&2
      echo "to the local brands directory, which no install or uninstall touches:" >&2
      echo "  $LOCAL_BRANDS" >&2
      echo "then rerun. To delete them for good, rerun with --uninstall --delete-brands." >&2
      exit 1
    fi
    rm -rf "$DEST"
    echo "removed $DEST"
    if [ -n "$unsaved" ]; then
      echo "deleted with it:"
      printf '%s\n' "$unsaved" | sed 's/^/  /'
    fi
    ;;

  bundle)
    # A .skill file is a zip with the skill directory at its root.
    OUT="${NAME}.skill"
    rm -f "$OUT"
    tmp="$(mktemp -d)"
    # The bundle leaves this machine. In a checkout it is built from tracked files,
    # so nothing git-ignored gets in. A copy without git has no such list.
    if [ -n "$(git ls-files -- "$SRC/SKILL.md" 2>/dev/null)" ]; then
      git ls-files -z -- "$SRC" > "$tmp/files"
      while IFS= read -r -d '' f; do
        [ -e "$f" ] || continue
        to="$tmp/${NAME}/${f#"$SRC"/}"
        mkdir -p "$(dirname "$to")"
        cp -p "$f" "$to"
      done < "$tmp/files"
      rm -f "$tmp/files"
    else
      cp -R "$SRC" "$tmp/${NAME}"
      find "$tmp" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true
    fi
    staged_brands="$tmp/${NAME}/references/brands"
    rm -rf "$staged_brands"
    mkdir -p "$staged_brands"
    for b in $SHIPPED_BRANDS; do cp -p "$SRC/references/brands/$b" "$staged_brands/$b"; done
    left_out="$(brand_files "$SRC/references/brands" | while IFS= read -r line; do
      [ -e "$staged_brands/${line#* }" ] || printf '%s\n' "${line#* }"
    done)"
    if [ -n "$left_out" ]; then
      echo "Left out of the bundle (client brands and licensed fonts stay on this machine):"
      printf '%s\n' "$left_out" | sed 's/^/  /'
    fi
    set_name "$tmp/${NAME}"
    # claude.ai rejects an upload with more than 200 files. The inherited
    # example diagrams ship in three variants (light, dark, full) and are layout
    # reading only, never the copy path, so the bundle keeps one per type: the
    # light example, and only the first example of a type that has two. Every
    # template, reference and script still ships.
    find "$tmp/${NAME}/assets" \( -name 'example-*-dark.html' -o -name 'example-*-full.html' \) -delete
    for second in high-level-vertical loop-terminal quadrant-consultant sequence-oauth \
                  state-lifecycle tree-block-decomposition; do
      rm -f "$tmp/${NAME}/assets/example-$second.html"
    done
    MAX_FILES=200
    count="$(find "$tmp/${NAME}" -type f | wc -l | tr -d ' ')"
    if [ "$count" -gt "$MAX_FILES" ]; then
      echo "FAILED: bundle has $count files; claude.ai accepts at most $MAX_FILES." >&2
      rm -rf "$tmp"; exit 1
    fi
    ( cd "$tmp" && zip -qr "$OLDPWD/$OUT" "$NAME" )
    rm -rf "$tmp"
    echo "built $OUT ($(du -h "$OUT" | cut -f1), $count files, limit $MAX_FILES)"
    echo "Upload it in claude.ai under Settings > Capabilities > Skills."
    ;;

  install)
    keep=""
    kept_only=""
    stale=""
    if [ -d "$DEST" ]; then
      ib="$DEST/references/brands"
      rb="$SRC/references/brands"
      states="$(brand_files "$ib")"
      kept_only="$(printf '%s\n' "$states" | in_state only)"
      differ="$(printf '%s\n' "$states" | in_state differ)"
      stale="$(printf '%s\n' "$states" | in_state stale)"
      if [ -n "$differ" ] && [ -z "$BRANDS_FROM" ]; then
        echo "REFUSED: these brand files differ between the installed copy and the repo:" >&2
        while IFS= read -r b; do echo "  $b   (diff \"$ib/$b\" \"$rb/$b\")" >&2; done <<< "$differ"
        echo "Reinstalling would overwrite one of them. Compare, then rerun with" >&2
        echo "  --brands-from installed   (keep the installed copy's version)" >&2
        echo "  --brands-from repo        (use the repo's version)" >&2
        exit 1
      fi
      keep="$(mktemp -d)"
      carry="$kept_only"
      if [ "$BRANDS_FROM" = "installed" ]; then carry="$carry"$'\n'"$differ"; fi
      while IFS= read -r b; do
        [ -n "$b" ] || continue
        mkdir -p "$keep/$(dirname "$b")"
        cp -p "$ib/$b" "$keep/$b"
      done <<< "$carry"
      echo "Replacing existing install at $DEST"
      rm -rf "$DEST"
    fi
    mkdir -p "$(dirname "$DEST")"
    cp -R "$SRC" "$DEST"
    set_name "$DEST"
    find "$DEST" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true
    if [ -n "$keep" ]; then
      cp -Rp "$keep/." "$DEST/references/brands/"
      rm -rf "$keep"
      if [ -n "$stale" ]; then
        echo "Updated brand(s) that were an older committed version: $(tr '\n' ' ' <<< "$stale")"
      fi
      if [ -n "$kept_only" ]; then
        echo "Kept brand(s) that exist only in the installed copy: $(tr '\n' ' ' <<< "$kept_only")"
        echo "  Move them to the local brands directory, which no install or plugin"
        echo "  update touches (see references/brand-onboarding.md):"
        echo "  mkdir -p \"$LOCAL_BRANDS/fonts\""
        echo "  mv \"$DEST/references/brands/<client>.md\" \"$LOCAL_BRANDS/\""
        echo "  mv \"$DEST/references/brands/fonts/<slug>\" \"$LOCAL_BRANDS/fonts/\"   # licensed fonts"
      fi
    fi

    # Prove the installed copy stands on its own, with no repo in sight.
    if ( cd "$DEST" && python3 scripts/brand-tokens.py --list >/dev/null 2>&1 ); then
      echo "installed to $DEST"
      echo
      ( cd "$DEST" && python3 scripts/brand-tokens.py --list )
      echo
      echo "Ask Claude for a diagram to use it:"
      echo "  \"architecture diagram of the ingest pipeline\""
      echo
      echo "To add a client brand, copy references/brands/_template.md to"
      echo "$LOCAL_BRANDS/<slug>.md and run brand onboarding."
      echo "See references/brand-onboarding.md."
    else
      echo "FAILED: the installed copy cannot load its own registry." >&2
      exit 1
    fi
    ;;
esac
