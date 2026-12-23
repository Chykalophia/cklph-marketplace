// run_checks.mjs — re-check vs baseline with the confirmation engine, then render the report.
// A finding only counts as a regression if it fails consistently across all retries (flakes are quarantined).
// Usage: node run_checks.mjs --config <config.json> --baseline <baselineDir>
// Exit: 0 = no confirmed regressions, 1 = confirmed regressions (count is in the report), 2 = engine error.
import fs from 'fs';
import path from 'path';
import { exitCodeFor, EXIT } from './lib/exit.mjs';
import { loadConfig, notGood, resolveUrl, slugFor } from './lib/config.mjs';

// Modules with npm dependencies load inside the guard, so a broken install exits ERROR (2), not 1.
let chromium, checkMasks, probeUrl, evaluate;
try {
  ({ chromium } = await import('playwright'));
  ({ checkMasks, probeUrl } = await import('./lib/probe.mjs'));
  ({ evaluate } = await import('./lib/evaluate.mjs'));
  process.exit(exitCodeFor(await main()));
} catch (e) {
  process.stderr.write(`run_checks error: ${e && e.stack ? e.stack : e}\n`);
  process.exit(EXIT.ERROR);
}

async function main() {
  const args = Object.fromEntries(process.argv.slice(2).reduce((a, v, i, arr) => (v.startsWith('--') ? [...a, [v.slice(2), arr[i + 1]]] : a), []));
  const config = loadConfig(args.config);
  const baseDir = args.baseline || 'baseline';
  const baseline = JSON.parse(fs.readFileSync(path.join(baseDir, 'baseline.json'), 'utf8'));
  const { retries } = config;
  const runDir = path.join(baseDir, 'runs', new Date().toISOString().replace(/[:.]/g, '-'));
  fs.mkdirSync(path.join(runDir, 'screens'), { recursive: true });
  const masks = config.visual?.masks || [];

  const confirmed = [], changes = [], quarantined = [];
  let passCount = 0, checked = 0;
  const matchedMasks = new Set();

  const browser = await chromium.launch({ headless: true });
  try {
    const page = await browser.newPage({ viewport: { width: 1366, height: 900 } });
    await checkMasks(page, masks);

    for (const u of config.urls) {
      const base = Object.hasOwn(baseline.pages, u) ? baseline.pages[u] : null;
      if (!base) {
        changes.push({ id: 'BASELINE', url: u, message: 'Not in the baseline, so nothing was checked. Re-run capture.mjs to include it.' });
        continue;
      }
      // Measured against an outage, an outage passes.
      const why = notGood(config, u, base);
      if (why) {
        changes.push({ id: 'BASELINE', url: u, message: `The baseline holds a broken page, so nothing was checked: ${why}. Re-run capture.mjs once the page is good.` });
        continue;
      }
      checked++;
      const perRun = []; // array (len retries) of findings arrays
      for (let i = 0; i < retries; i++) {
        const shot = path.join(runDir, 'screens', slugFor(u) + `_r${i}.png`);
        const cur = await probeUrl(page, resolveUrl(config, u), { masks, screenshotPath: shot });
        for (const m of [...cur.maskBoxes, ...(base.maskBoxes || [])]) matchedMasks.add(m.sel);
        const diffOut = path.join(runDir, 'screens', slugFor(u) + `_r${i}_diff.png`);
        perRun.push(evaluate(base, cur, { config, diffOut, baseDir }));
      }
      // aggregate by check id (confirmation engine)
      const ids = new Set(perRun.flat().map((x) => x.id));
      for (const id of ids) {
        const fs_ = perRun.map((run) => run.find((x) => x.id === id) || { id, url: u, status: 'pass' });
        const statuses = fs_.map((x) => x.status);
        const regressed = statuses.filter((s) => s === 'regressed').length;
        const changed = statuses.filter((s) => s === 'changed').length;
        const sample = fs_.find((x) => x.status === 'regressed') || fs_.find((x) => x.status === 'changed') || fs_[0];
        if (regressed === retries) confirmed.push({ ...sample, confirmations: `${regressed}/${retries}` });
        else if (regressed > 0) quarantined.push({ ...sample, note: `flapped ${regressed}/${retries} — quarantined, not alerted` });
        else if (changed === retries) changes.push(sample);
        else if (changed > 0) changes.push({ ...sample, note: `intermittent ${changed}/${retries}` });
        else passCount++;
      }
    }
  } finally {
    await browser.close();
  }
  if (checked === 0) throw new Error(`no URL was checked, so nothing is known about the site:\n${changes.map((c) => `  ${c.url}: ${c.message}`).join('\n')}`);
  if (config.visual?.enabled !== false) {
    for (const sel of masks.filter((s) => !matchedMasks.has(s))) changes.push({ id: 'MASK', url: '(all)', message: `Mask ${sel} matched no visible element on any checked URL. Check the selector.` });
  }

  confirmed.sort((a, b) => sevRank(a.severity) - sevRank(b.severity));
  function sevRank(s) { return ({ Critical: 0, High: 1, Medium: 2, Low: 3 }[s] ?? 9); }

  // ---- report (output contract) ----
  const broken = confirmed.length > 0;
  const L = [];
  L.push(`REGRESSION WATCH — ${baseline.site} — ${new Date().toISOString().slice(0, 16).replace('T', ' ')} — ${broken ? confirmed.length + ' REGRESSION(S)' : 'PASS'}${checked < config.urls.length ? ` — checked ${checked} of ${config.urls.length} URLs` : ''}`);
  L.push(`Baseline: ${baseline.capturedAt}   URLs: ${config.urls.length}   Confirmed: ${confirmed.length}   Quarantined(flakes): ${quarantined.length}   Passing checks: ${passCount}`);
  L.push('');
  if (broken) {
    L.push('## Regressions (confirmed, severity-ordered)');
    for (const r of confirmed) {
      L.push(`- [${r.id} · ${r.severity}] ${r.url} — ${r.message}  (re-tested ${r.confirmations})`);
      L.push(`    evidence: ${JSON.stringify(r.evidence)}`);
    }
    L.push('');
  }
  if (changes.length) {
    L.push('## Changes (within tolerance / FYI)');
    for (const c of changes) L.push(`- [${c.id}] ${c.url} — ${c.message}${c.note ? ' (' + c.note + ')' : ''}`);
    L.push('');
  }
  if (quarantined.length) {
    L.push('## Quarantined (flaky — needs tolerance tweak, NOT alerted)');
    for (const q of quarantined) L.push(`- [${q.id}] ${q.url} — ${q.message} (${q.note})`);
    L.push('');
  }
  if (!broken) L.push('All confirmed checks passing. Silent-unless-broken: no alert fired.');

  const report = L.join('\n');
  fs.writeFileSync(path.join(runDir, 'report.md'), report);
  console.log(report);
  console.log(`\n(report: ${path.join(runDir, 'report.md')})`);
  return confirmed.length;
}
