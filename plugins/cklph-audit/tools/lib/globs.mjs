// globs.mjs: one reading of a repo glob for the .mjs tools and the engine.

// BEGIN SHARED GLOBS: workflows/audit.workflow.js holds the same lines, because a workflow script cannot
// import. A test compares the two.
const expandBraces = glob => {
  // Innermost group first. The cap keeps a crafted glob from growing without end, so more than 500
  // entries means that the list is not complete.
  let out = [glob]
  for (let grew = true; grew && out.length <= 500;) {
    grew = false
    const next = []
    for (const g of out) {
      const m = /^(.*?)\{([^{},]*,[^{}]*)\}(.*)$/s.exec(g)
      if (!m) { next.push(g); continue }
      grew = true
      for (const part of m[2].split(',', 501)) next.push(m[1] + part + m[3])
      if (next.length > 500) break
    }
    out = next
  }
  return out
}
// `**` crosses folders, `*` and `?` do not, {a,b} is either one, everything else is literal.
const globRe = glob => {
  const one = g => {
    let re = ''
    for (let i = 0; i < g.length; i++) {
      const c = g[i]
      if (c === '*' && g[i + 1] === '*') { const dir = g[i + 2] === '/'; re += dir ? '(?:.*/)?' : '.*'; i += dir ? 2 : 1 }
      else if (c === '*') re += '[^/]*'
      else if (c === '?') re += '[^/]'
      else re += c.replace(/[.+^${}()|[\]\\]/g, '\\$&')
    }
    return re
  }
  return new RegExp(`^(?:${expandBraces(String(glob).replace(/^(?:\.\/)+/, '')).map(one).join('|')})$`)
}
// END SHARED GLOBS
export { expandBraces, globRe };

/**
 * What an exclusion could hide. A reviewer agent reads the glob too, and may read it more widely than
 * globRe does: a folder name for all it holds, a bare name at any depth, [ab] as either letter.
 */
export function wideRes(glob) {
  const g = String(glob).trim().replace(/^(?:\.?\/)+/, '').replace(/\/+$/, '');
  if (!g) return [];
  const forms = [g, `${g}/**`, ...(g.includes('/') ? [] : [`**/${g}`, `**/${g}/**`])];
  const res = forms.map(globRe);
  if (/\[[^\]]+\]/.test(g)) for (const f of forms) {
    // Each class becomes "any one character", which is wider than the class.
    res.push(globRe(f.replace(/\[[^\]]+\]/g, '?')));
  }
  return res;
}

/**
 * True for syntax that has no single reading here: negation, extended globs, brace ranges, escapes, "..",
 * and a class that holds a bracket. A plain class needs no flag, because wideRes takes both readings.
 */
export function isUnclear(glob) {
  const g = String(glob).trim();
  const flat = expandBraces(g);
  return /^!|[!?+*@]\(|\\|(?:^|\/)\.\.(?:\/|$)|\[[^\]]*\[[:=]|\[[!^]?\]/.test(g) || flat.length > 500 || flat.some(x => /[{}]/.test(x));
}
