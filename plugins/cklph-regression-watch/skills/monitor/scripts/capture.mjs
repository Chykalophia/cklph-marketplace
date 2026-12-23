// capture.mjs — snapshot a URL set into a versioned baseline (signals + full-page screenshots).
// Usage: node capture.mjs --config <config.json> --out <baselineDir>
// Exit: 0 = baseline written, 2 = nothing written; a baseline already in <baselineDir> is untouched.
import fs from 'fs';
import path from 'path';
import { EXIT } from './lib/exit.mjs';
import { loadConfig, notGood, resolveUrl, slugFor } from './lib/config.mjs';

try {
  await main();
} catch (e) {
  process.stderr.write(`capture error: ${e && e.stack ? e.stack : e}\n`);
  process.exitCode = EXIT.ERROR;
}

async function main() {
  const { chromium } = await import('playwright');
  const { checkMasks, probeUrl } = await import('./lib/probe.mjs');
  const args = Object.fromEntries(process.argv.slice(2).reduce((a, v, i, arr) => (v.startsWith('--') ? [...a, [v.slice(2), arr[i + 1]]] : a), []));
  const config = loadConfig(args.config);
  const outDir = path.resolve(args.out || 'baseline');
  const masks = config.visual?.masks || [];
  // A baseline with no screenshot for a URL would skip VR1 for it on every re-check, silently.
  // When the visual check is on, every URL must have one, or the capture fails.
  const visualOn = config.visual?.enabled !== false;

  // Capture to a temporary directory and swap at the end: a capture that fails halfway must not leave
  // new screenshots next to the old signals. It is inside the baseline directory because the swap is a
  // rename, which needs the same disk, and that directory can be a mount point or a link to another disk.
  const isNew = !fs.existsSync(outDir);
  fs.mkdirSync(outDir, { recursive: true });
  const tmp = path.join(fs.realpathSync(outDir), `.capture-${process.pid}`);
  fs.mkdirSync(path.join(tmp, 'screens'), { recursive: true });
  try {
    const pages = {};
    const problems = [];
    const browser = await chromium.launch({ headless: true });
    try {
      const page = await browser.newPage({ viewport: { width: 1366, height: 900 } });
      await checkMasks(page, masks);
      for (const u of config.urls) {
        const shot = path.join(tmp, 'screens', slugFor(u) + '.png');
        const sig = await probeUrl(page, resolveUrl(config, u), { masks, screenshotPath: shot });
        // Store the screenshot path relative to the baseline dir so the baseline works from any cwd and can be moved.
        if (sig.screenshotPath) sig.screenshotPath = path.relative(tmp, shot);
        pages[u] = sig;
        const why = notGood(config, u, sig);
        if (why) problems.push(`${u}: ${why}`);
        else if (visualOn && !(sig.screenshotPath && fs.existsSync(shot))) problems.push(`${u}: the baseline screenshot could not be written`);
        console.log(`baseline ${u}: status=${sig.status} title=${sig.title ? 'y' : 'n'} canonical=${sig.canonical ? 'y' : 'n'} jsonld=${sig.jsonLdCount} ga4=${sig.analytics.ga4} gtm=${sig.analytics.gtm}`);
      }
    } finally {
      await browser.close();
    }
    if (problems.length) {
      process.stderr.write(`capture failed: ${problems.length} URL(s) gave no known-good state; no baseline was written.\n`);
      for (const p of problems) process.stderr.write(`  ${p}\n`);
      process.exitCode = EXIT.ERROR;
      return;
    }
    const baseline = { site: config.site, capturedAt: new Date().toISOString(), baseUrl: config.baseUrl, pages };
    fs.writeFileSync(path.join(tmp, 'baseline.json'), JSON.stringify(baseline, null, 2));
    const screens = path.join(outDir, 'screens');
    if (fs.existsSync(screens)) fs.renameSync(screens, path.join(tmp, 'old-screens'));
    fs.renameSync(path.join(tmp, 'screens'), screens);
    fs.renameSync(path.join(tmp, 'baseline.json'), path.join(outDir, 'baseline.json'));
    console.log(`\nBaseline written: ${path.join(outDir, 'baseline.json')} (${Object.keys(pages).length} pages)`);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
    if (isNew && fs.readdirSync(outDir).length === 0) fs.rmdirSync(outDir);
  }
}
