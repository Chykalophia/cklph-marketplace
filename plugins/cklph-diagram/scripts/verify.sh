#!/usr/bin/env bash
# The whole gate, in one command. CI runs exactly this — nothing extra lives in
# the workflow file, so a green CI badge means the same thing as a green local
# run.
#
#   ./scripts/verify.sh
#
# For every brand marked `live` in the registry: audit its tokens in both modes,
# render the proof diagrams, and lint the output. Then confirm that every brand
# marked `stub` is still correctly refused.
set -euo pipefail

cd "$(dirname "$0")/.."

# Keep the tree clean: a verification run should not leave __pycache__ behind.
export PYTHONDONTWRITEBYTECODE=1

# Run against the bundled registry only. A machine with real client brands in
# ~/.config/cklph-diagram/brands must get the same answer as CI, so point the
# local brands directory at an empty one for the whole run.
CKLPH_DIAGRAM_BRANDS="$(mktemp -d)"
export CKLPH_DIAGRAM_BRANDS
trap 'rm -rf "$CKLPH_DIAGRAM_BRANDS"' EXIT

BRANDS_DIR="skills/diagram/references/brands"
OUT="${OUT:-out}"
fail=0

live_brands() {
  for f in "$BRANDS_DIR"/*.md; do
    slug="$(basename "$f" .md)"
    [ "$slug" = "_template" ] && continue
    if grep -qE '^status:[[:space:]]*live[[:space:]]*$' "$f"; then echo "$slug"; fi
  done
}

stub_brands() {
  for f in "$BRANDS_DIR"/*.md; do
    slug="$(basename "$f" .md)"
    [ "$slug" = "_template" ] && continue
    if grep -qE '^status:[[:space:]]*stub[[:space:]]*$' "$f"; then echo "$slug"; fi
  done
}

echo "=============================================="
echo " 1. Brand token audit (WCAG AA, both modes)"
echo "=============================================="
for slug in $(live_brands); do
  for mode in light dark; do
    if ! python3 scripts/brand-tokens.py "$slug" --check --mode "$mode"; then
      fail=1
    fi
  done
done

echo
echo "Theme fallback palettes (WCAG AA, every theme file):"
python3 scripts/check-themes.py || fail=1

echo
echo "=============================================="
echo " 2. Render proof diagrams"
echo "=============================================="
mkdir -p "$OUT"
for slug in $(live_brands); do
  for mode in light dark; do
    python3 scripts/build-examples.py --brand "$slug" --mode "$mode" --out "$OUT" >/dev/null \
      || { echo "FAILED to render $slug/$mode"; fail=1; }
    python3 scripts/build-planning-examples.py --brand "$slug" --mode "$mode" --out "$OUT" >/dev/null 2>&1 \
      || { echo "FAILED to render planning types $slug/$mode"; fail=1; }
  done
  echo "rendered $slug (light + dark)"
done

echo
echo "=============================================="
echo " 3. Full check of every rendered diagram"
echo "=============================================="
# check.py is the gate an author runs on one diagram: source -> embed -> match
# -> a11y -> safety -> browser. The browser gate needs Chrome; a run without it
# fails unless ALLOW_NO_BROWSER=1 says so on purpose -- a skipped gate is never
# reported as a pass.
browser_flag=""
if [ "${ALLOW_NO_BROWSER:-0}" = "1" ]; then browser_flag="--no-browser"; fi
for f in "$OUT"/*.html; do
  if python3 scripts/check.py "$f" $browser_flag >"$OUT/.check.log" 2>&1; then
    echo "ok   $(basename "$f")"
  else
    cat "$OUT/.check.log"; fail=1
  fi
done
rm -f "$OUT/.check.log"

echo
echo "=============================================="
echo " 4. SVG export of rendered output"
echo "=============================================="
# verify-export.py asserts that a standalone SVG keeps the brand's tokens and
# fonts once it leaves the HTML.
python3 scripts/verify-export.py "$OUT"/*.html | tail -1
python3 scripts/verify-export.py "$OUT"/*.html >/dev/null || fail=1

echo
echo "=============================================="
echo " 4a. Line styles bake by adding, never editing"
echo "=============================================="
# verify-bake.py bakes every line style into rendered output and proves the
# source comes back byte for byte once the additions are stripped, with no new
# lint finding. Chrome is required unless ALLOW_NO_BROWSER=1 says so on purpose.
bake_flag=""
if [ "${ALLOW_NO_BROWSER:-0}" = "1" ]; then bake_flag="--no-browser"; fi
bake_files=$(ls "$OUT"/architecture-cklph-light.html "$OUT"/timeline-cklph-light.html "$OUT"/quadrant-cklph-dark.html 2>/dev/null)
if bake_log=$(python3 scripts/verify-bake.py $bake_flag $bake_files 2>&1); then
  echo "$bake_log" | tail -1
else
  echo "$bake_log"; fail=1
fi

echo
echo "=============================================="
echo " 4a2. Planning types keep their data contracts"
echo "=============================================="
# Sitemap, wireframe, accountability, scope tiers and scope boundary each make
# claims check.py cannot read (one root, one owner per outcome, cumulative
# tiers). The verifier reads them from the embedded source; its test proves
# every rule fails on a planted defect.
python3 scripts/verify-planning.py --all --out "$OUT" | tail -1
python3 scripts/verify-planning.py --all --out "$OUT" >/dev/null || fail=1
python3 scripts/test-verify-planning.py 2>/dev/null | tail -1
python3 scripts/test-verify-planning.py >/dev/null 2>&1 || fail=1

echo
echo "=============================================="
echo " 4b. The checker has teeth (planted defects)"
echo "=============================================="
# Every defect class check.py claims to catch, planted one at a time into a
# passing fixture, must fail at the right gate; the clean fixture must pass.
test_flag=""
if [ "${ALLOW_NO_BROWSER:-0}" = "1" ]; then test_flag="--static"; fi
python3 scripts/test-check.py $test_flag | tail -1
python3 scripts/test-check.py $test_flag >/dev/null || fail=1
# The same for lint-a11y.py, rule by rule, with what it must still accept.
if out="$(python3 scripts/test-lint.py 2>&1)"; then echo "$out" | tail -1; else echo "$out" | grep '^FAIL' || true; echo "$out" | tail -1; fail=1; fi

echo
echo "=============================================="
echo " 4c. Authoring tools: scaffold, layout, export"
echo "=============================================="
# Each tool asserted by what it produces or refuses: scaffold keeps a drawing
# across re-runs, layout reproduces a hand layout, export writes the right
# PNG size and a GIF/MP4 that actually animates.
python3 scripts/test-tools.py $test_flag | tail -1
python3 scripts/test-tools.py $test_flag >/dev/null || fail=1
# Hostile pages against the safety checker, then against page_guard.py with the
# checker switched off.
if out="$(python3 scripts/test-page-guard.py $test_flag 2>&1)"; then echo "$out" | tail -1; else echo "$out" | grep '^FAIL' || true; echo "$out" | tail -1; fail=1; fi
# The importers read files that other people made, so their limits and their
# refusals are tested as well as their output.
if out="$(python3 scripts/test-extractors.py 2>&1)"; then echo "$out" | tail -1; else echo "$out" | grep '^FAIL' || true; echo "$out" | tail -1; fail=1; fi

echo
echo "=============================================="
echo " 5. Shipped templates and inherited examples"
echo "=============================================="
ASSETS="skills/diagram/assets"
# The templates are the copy path for every new diagram, so they must lint clean
# in the brand they ship with. template-full.html is excluded: its baked-in
# sample diagram has labels below the 12px floor (FORK-NOTES.md), and SKILL.md
# §10 says to replace its SVG body wholesale. template-terminal.html is not tokenized by
# design.
python3 scripts/lint-a11y.py "$ASSETS/template.html" "$ASSETS/template-motion.html" --brand _default --mode light --template | tail -1 || fail=1
python3 scripts/lint-a11y.py "$ASSETS/template.html" "$ASSETS/template-motion.html" --brand _default --mode light --template >/dev/null || fail=1
python3 scripts/lint-a11y.py "$ASSETS/template-dark.html" --brand _default --mode dark --template >/dev/null || { echo "template-dark.html fails lint"; fail=1; }
python3 scripts/self_check.py "$ASSETS"/template*.html >/dev/null || { echo "a template fails self-check"; fail=1; }
python3 scripts/verify-motion.py --shipped >/dev/null || { echo "motion contract failed"; fail=1; }
python3 scripts/verify-geometry.py --all | tail -1
python3 scripts/verify-geometry.py --all >/dev/null || fail=1
# Upstream's per-type verifiers. They check the data contracts (running totals,
# area-not-radius, rank permutations, conserved flow) of the inherited examples,
# which are still in upstream's skin -- several hardcode its palette, so they do
# not apply to brand-rendered output until Phase 2 re-renders those examples.
for v in beeswarm bubble bump marimekko polar ridgeline sankey slopegraph streamgraph treemap waterfall block-registry; do
  # verify-polar checks its shipped files by default and has no --all flag.
  flag="--all"; [ "$v" = polar ] && flag=""
  python3 "scripts/verify-$v.py" $flag >/dev/null 2>&1 || { echo "FAIL verify-$v"; fail=1; continue; }
  echo "ok   verify-$v"
done
for v in dumbbell heatmap; do
  python3 "scripts/verify-$v.py" >/dev/null 2>&1 || { echo "FAIL verify-$v"; fail=1; continue; }
  echo "ok   verify-$v"
done
# The shipped examples and gallery pages do not pass the brand lint, but their
# text contrast is held at AA. Only a browser can measure it, so a run without Chrome says so.
if [ "${ALLOW_NO_BROWSER:-0}" = "1" ]; then
  echo "SKIPPED verify-contrast (ALLOW_NO_BROWSER=1): shipped pages were not measured"
elif out="$(python3 scripts/verify-contrast.py 2>&1)"; then
  echo "ok   verify-contrast: $(echo "$out" | tail -1)"
else
  echo "$out"; fail=1
fi

echo
echo "=============================================="
echo " 6. Refusal path (the client-safety guardrail)"
echo "=============================================="
# A project marker (.cklph-diagram) that is malformed, hostile, or names a stub
# must refuse too -- never fall back to the house brand.
if out="$(python3 scripts/test-brand-marker.py 2>&1)"; then echo "$out" | tail -1; else echo "$out" | grep -A1 '^FAIL' || true; echo "$out" | tail -1; fail=1; fi
# Client brands live in a local directory outside the skill, so an update
# cannot delete them. A brand defined twice, or an override that points
# nowhere, must refuse rather than pick a file by search order.
if out="$(python3 scripts/test-brands-dir.py 2>&1)"; then echo "$out" | tail -1; else echo "$out" | grep -A1 '^FAIL' || true; echo "$out" | tail -1; fail=1; fi
# In the plugin the skill is cklph-diagram:diagram; a loose install and the
# claude.ai bundle keep the full name cklph-diagram.
if out="$(python3 scripts/test-skill-name.py 2>&1)"; then echo "$out" | tail -1; else echo "$out" | grep -A1 '^FAIL' || true; echo "$out" | tail -1; fail=1; fi
# A stub brand MUST refuse. If one ever renders, a client deliverable is one
# command away from shipping in house colours — that is a hard failure, and it
# is why this check asserts the non-zero exit rather than trusting the message.
for slug in $(stub_brands); do
  if python3 scripts/build-examples.py --brand "$slug" --out "$OUT" >/dev/null 2>&1; then
    echo "FAIL: stub brand '$slug' rendered instead of refusing"
    fail=1
  else
    echo "ok   '$slug' correctly refused"
  fi
done

echo
if [ "$fail" -ne 0 ]; then
  echo "VERIFY FAILED"
  exit 1
fi
echo "VERIFY PASSED"
