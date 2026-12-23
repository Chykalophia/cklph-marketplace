# Pre-Delivery QA Checklist

Never present a report or HTML deliverable without running these. A single rendering bug erodes trust in the whole document.

## Structure & syntax
- **Tag balance:** counts match for the major containers.
  ```bash
  f=report.html
  echo "section $(grep -o '<section' "$f"|wc -l)/$(grep -o '</section>' "$f"|wc -l)"
  echo "div $(grep -o '<div' "$f"|wc -l)/$(grep -o '</div>' "$f"|wc -l)"
  echo "script $(grep -o '<script' "$f"|wc -l)/$(grep -o '</script>' "$f"|wc -l)"
  ```
- **No leftover scaffolding:** `grep -c 'INSERT-POINT\|TODO\|PLACEHOLDER' "$f"` should be 0 (if you built with sentinels).
- **Document closes properly:** `tail -c 40 "$f"` ends with `</html>`.
- **JS syntax (if any):** extract the script and check it.
  ```bash
  awk '/<script>/{f=1;next}/<\/script>/{f=0}f' "$f" > /tmp/r.js && node --check /tmp/r.js && echo "JS OK"
  ```

## Rendering (catch the visual bugs)
- **Render it.** If a headless browser is available, screenshot it. If not, render the suspect components in an inline preview/widget (note: previews may block non-allowlisted image hosts — that's a false "broken image", not a real bug).
- **Funnel/bar check:** confirm no chart puts text inside a data-width bar (RULE 1). Search for the anti-pattern: bars with text children.
- **Matrix/label check:** confirm no absolute-positioned label clouds (RULE 2); use quadrant grids.
- **Responsive:** shrink to ~375px; every multi-column grid collapses; nothing clips or overflows; sticky/mobile bars appear.
- **Accessibility (WCAG 2.2 AA):** run axe on the page (the axe DevTools browser extension, or axe-core in the browser you render with) and fix every violation. Automated tools find only part of the problems, so also check by hand:
  - Tab through the page: every link and control is reachable, in order, with a visible focus ring, and the sticky nav does not cover the focused item.
  - Zoom to 400% (or 320px wide): text reflows into one column with no sideways scroll, except inside a wide table's own wrapper.
  - Every `<canvas>` and image chart has the same numbers in a table or in text next to it.
  - One `<h1>`, headings in order, `<html lang>` set, a `<title>` that names the report, and link text that makes sense on its own.
  - Text contrast is at least 4.5:1 (3:1 for large text), measured after the client's brand colors go in. Nothing is told by color alone.
- **Dark/light:** if it may be viewed on a dark background, confirm text isn't invisible (don't rely on a transparent container with dark-only text).

## Content integrity
- **Footnote integrity:** every `href="#s-..."` has a matching `id="s-..."`.
  ```bash
  comm -23 <(grep -o 'href="#s-[a-z0-9-]*"' "$f"|sed 's/.*#//;s/"//'|sort -u) \
           <(grep -o 'id="s-[a-z0-9-]*"' "$f"|sed 's/id="//;s/"//'|sort -u)
  ```
  (Output should be empty — refs with no definition.)
- **Links resolve, numbers match (scripted):** run the citation checker on every report.
  ```bash
  python3 ${CLAUDE_PLUGIN_ROOT}/skills/report-information-design/scripts/check_citations.py "$f" --claims "$f.claims.csv"
  ```
  Write a fresh `<report>.claims.csv` next to each report, never a shared `claims.csv`, listing each load-bearing figure in that report as `url,expect` (e.g. the Baymard URL and `70.22`). `cro-verifier` reads the same file. Dead and unreachable links fail the run (exit 1), and so does a link to a private address, which is refused. Behind a proxy, a name that does not resolve on this machine is "not checked" and also fails: open it with WebFetch or by hand. "Blocked" results (paywalls, bot protection) do not fail it but need a WebFetch or human look; label anything still unconfirmed as unverified.
- **Numbers consistent:** the same metric reads the same everywhere (exec summary vs body vs charts).
- **Brand match:** colors/fonts/logo match the subject's real brand, not a generic default.

## Final pass
- Read the executive summary alone — does it deliver 80% of the value?
- Does every recommendation have a "why" + evidence?
- Is the highest-impact action obvious and first?
- Then present the file (and offer a browser screenshot if you couldn't render locally).
