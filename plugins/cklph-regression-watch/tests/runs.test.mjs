// Runs capture.mjs and run_checks.mjs on local pages: what makes a baseline valid, and what a run
// may call checked. Needs `npm install` + `npx playwright install chromium`, like the self-test.
// Run: npm test   (node --test tests/*.test.mjs)
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const scripts = fileURLToPath(new URL('../skills/monitor/scripts/', import.meta.url));
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rw-runs-'));
test.after(() => fs.rmSync(tmp, { recursive: true, force: true }));

// One site, whose pages each test sets. Each page is { status, body }.
let pages = {};
const server = http.createServer((req, res) => {
  const p = pages[req.url] || { status: 404, body: 'none' };
  res.writeHead(p.status || 200, { 'content-type': 'text/html' });
  res.end(p.body);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
test.after(() => server.close());
const baseUrl = `http://127.0.0.1:${server.address().port}`;

let n = 0;
function site(config) {
  const dir = path.join(tmp, String(++n));
  fs.mkdirSync(dir);
  const file = path.join(dir, 'config.json');
  const base = path.join(dir, 'baseline');
  const write = (c) => fs.writeFileSync(file, JSON.stringify({ site: 't', baseUrl, retries: 2, visual: { enabled: false }, ...c }));
  const run = (script, args) => new Promise((done) => {
    let out = '';
    const p = spawn(process.execPath, [path.join(scripts, script), '--config', file, ...args]);
    p.stdout.on('data', (d) => { out += d; });
    p.stderr.on('data', (d) => { out += d; });
    p.on('close', (code) => done({ code, out }));
  });
  write(config);
  return { dir, base, write, capture: () => run('capture.mjs', ['--out', base]), check: () => run('run_checks.mjs', ['--baseline', base]) };
}
const block = (color, h = 900) => `<title>t</title><body style="margin:0"><div style="height:${h}px;background:${color}"></div>`;

test('URLs that differ only in punctuation keep their own screenshots', async () => {
  pages = { '/a-b': { body: block('#000') }, '/a_b': { body: block('#fff') } };
  const s = site({ urls: ['/a-b', '/a_b'], visual: { enabled: true } });
  assert.equal((await s.capture()).code, 0);
  assert.equal(fs.readdirSync(path.join(s.base, 'screens')).length, 2);
  const r = await s.check();
  assert.equal(r.code, 0, r.out);
});

test('a failed re-capture leaves the old baseline whole', async () => {
  pages = { '/a': { body: block('#000') }, '/b': { body: block('#000') } };
  const s = site({ urls: ['/a', '/b'], visual: { enabled: true } });
  assert.equal((await s.capture()).code, 0);
  const files = () => fs.readdirSync(s.base, { recursive: true }).sort().filter((f) => fs.statSync(path.join(s.base, f)).isFile())
    .map((f) => f + ':' + fs.readFileSync(path.join(s.base, f)).toString('base64'));
  const before = files();
  fs.mkdirSync(path.join(s.base, 'runs', 'r1'), { recursive: true });
  pages = { '/a': { body: block('#fff') }, '/b': { status: 500, body: 'down' } };
  const r = await s.capture();
  assert.equal(r.code, 2, r.out);
  assert.match(r.out, /\/b: status 500/);
  assert.deepEqual(files(), before);
  assert.deepEqual(fs.readdirSync(s.dir).sort(), ['baseline', 'config.json'], 'no temporary directory is left');
  pages['/b'] = { body: block('#fff') };
  assert.equal((await s.capture()).code, 0);
  assert.notDeepEqual(files(), before);
  assert.ok(fs.existsSync(path.join(s.base, 'runs', 'r1')), 'past runs are kept');
});

test('an error page or an unreachable site is no baseline, whatever the visual setting', async () => {
  pages = { '/down': { status: 503, body: 'down' } };
  assert.equal((await site({ urls: ['/down'] }).capture()).code, 2);
  const dead = site({ urls: ['/'], baseUrl: 'http://127.0.0.1:1' });
  assert.equal((await dead.capture()).code, 2);
  assert.equal(fs.existsSync(dead.base), false);
});

test('expectedStatus allows a deliberate error status, and a worse one is still a regression', async () => {
  pages = { '/gone': { status: 410, body: 'gone' } };
  const s = site({ urls: ['/gone'], expectedStatus: { '/gone': 410 } });
  assert.equal((await s.capture()).code, 0);
  assert.equal((await s.check()).code, 0);
  pages = { '/gone': { status: 500, body: 'down' } };
  const r = await s.check();
  assert.equal(r.code, 1, r.out);
  assert.match(r.out, /AV1 · Critical.*410 → 500/);
});

test('a run that checked nothing is an error, and a partial run says so', async () => {
  pages = { '/a': { body: 'a' }, '/b': { body: 'b' } };
  const s = site({ urls: ['/a'] });
  assert.equal((await s.capture()).code, 0);
  s.write({ urls: ['/b'] });
  const none = await s.check();
  assert.equal(none.code, 2, none.out);
  assert.doesNotMatch(none.out, /PASS/);
  s.write({ urls: ['/a', '/b'] });
  const some = await s.check();
  assert.equal(some.code, 0, some.out);
  assert.match(some.out, /PASS — checked 1 of 2 URLs/);
});

test('a baseline that already holds an error page is not a pass', async () => {
  pages = { '/a': { body: 'a' } };
  const s = site({ urls: ['/a'] });
  assert.equal((await s.capture()).code, 0);
  const f = path.join(s.base, 'baseline.json');
  const b = JSON.parse(fs.readFileSync(f, 'utf8'));
  b.pages['/a'].status = 500;
  fs.writeFileSync(f, JSON.stringify(b));
  const r = await s.check();
  assert.equal(r.code, 2, r.out);
  assert.match(r.out, /baseline holds a broken page/);
});

test('a config that would switch off alerts is an error', async () => {
  pages = { '/a': { body: 'a' } };
  const s = site({ urls: ['/a'] });
  assert.equal((await s.capture()).code, 0);
  for (const bad of [{ retries: '3' }, { retries: 2.5 }, { retries: -1 }, { retries: 0 }, { retries: 1 }, { urls: [] }, { urls: '/a' },
    { visual: { tolerancePct: '1' } }, { visual: { tolerancePct: -1 } }, { visual: { tolerancePct: 100 } }, { visual: { masks: '#x' } }, { expectedStatus: { '/typo': 404 } },
    { baseUrl: undefined, baseURL: baseUrl }, { baseUrl: undefined }, { baseUrl: '' }, { baseUrl: 5 }, { retires: 5 }]) {
    s.write({ urls: ['/a'], ...bad });
    const r = await s.check();
    assert.equal(r.code, 2, JSON.stringify(bad) + r.out);
    assert.match(r.out, /invalid config/, JSON.stringify(bad));
  }
});

test('the error for retries 1 and tolerance 100 says what to use instead', async () => {
  const { loadConfig } = await import('../skills/monitor/scripts/lib/config.mjs');
  const file = path.join(tmp, 'limits.json');
  const load = (c) => { fs.writeFileSync(file, JSON.stringify({ baseUrl, urls: ['/'], ...c })); return loadConfig(file); };
  assert.throws(() => load({ retries: 1 }), /at least 2.*3 is the default/);
  assert.throws(() => load({ visual: { tolerancePct: 100 } }), /below 100.*visual\.enabled to false/);
  assert.equal(load({ retries: 2, visual: { tolerancePct: 99.9 } }).retries, 2);
});

test('an entry without a leading slash stays on the configured host', async () => {
  const { resolveUrl } = await import('../skills/monitor/scripts/lib/config.mjs');
  for (const [base, u, want] of [
    ['https://site.example', 'pricing', 'https://site.example/pricing'],
    ['https://site.example/', 'pricing', 'https://site.example/pricing'],
    ['https://site.example/app', '/pricing', 'https://site.example/app/pricing'],
    ['https://site.example', '?p=2', 'https://site.example?p=2'],
    ['https://site.example/?p=', '2', 'https://site.example/?p=2'],
    ['https://site.example', 'https://other.example/', 'https://other.example/'],
  ]) assert.equal(resolveUrl({ baseUrl: base }, u), want);
});

test('a screenshot name holds no login or query, and different URLs still get different names', async () => {
  const { slugFor } = await import('../skills/monitor/scripts/lib/config.mjs');
  const a = slugFor('https://user:hunter2@site.example/pricing?token=abc#frag');
  assert.match(a, /^https_site_example_pricing-[0-9a-f]{8}$/);
  assert.notEqual(a, slugFor('https://user:hunter2@site.example/pricing?token=abd#frag'));
  assert.match(slugFor('?token=abc'), /^page-[0-9a-f]{8}$/);
});

test('a baseline taken under other screenshot names still gets its visual check', async () => {
  pages = { '/a?x=1': { body: block('#000') } };
  const s = site({ urls: ['/a?x=1'], visual: { enabled: true } });
  assert.equal((await s.capture()).code, 0);
  const f = path.join(s.base, 'baseline.json');
  const b = JSON.parse(fs.readFileSync(f, 'utf8'));
  const shot = b.pages['/a?x=1'].screenshotPath;
  b.pages['/a?x=1'].screenshotPath = 'screens/_a_x_1-older.png';
  fs.renameSync(path.join(s.base, shot), path.join(s.base, 'screens/_a_x_1-older.png'));
  fs.writeFileSync(f, JSON.stringify(b));
  assert.equal((await s.check()).code, 0);
  pages = { '/a?x=1': { body: block('#fff') } };
  const r = await s.check();
  assert.equal(r.code, 1, r.out);
  assert.match(r.out, /VR1 · High.*Visual diff/);
});

test('a URL named like an Object.prototype property is an ordinary URL', async () => {
  pages = { '/constructor': { body: 'a' } };
  const s = site({ urls: ['constructor'] });
  const c = await s.capture();
  assert.equal(c.code, 0, c.out);
  assert.equal((await s.check()).code, 0);
  s.write({ urls: ['constructor', 'toString'] });
  assert.match((await s.check()).out, /toString — Not in the baseline/);
});

test('the shipped example and a note are valid, and a folder on this machine is no page', async () => {
  const { loadConfig, notGood } = await import('../skills/monitor/scripts/lib/config.mjs');
  for (const f of ['config.example.json', 'config.fixture-demo.json']) assert.ok(loadConfig(fileURLToPath(new URL(`../${f}`, import.meta.url))));
  assert.match(notGood({ expectedStatus: {} }, '/', { status: 0 }), /folder/);
  const s = site({ urls: ['./'], baseUrl: tmp + path.sep });
  const r = await s.capture();
  assert.equal(r.code, 2, r.out);
  assert.equal(fs.existsSync(s.base), false);
});

test('a baseline directory on another disk can be captured again', { skip: !fs.existsSync('/dev/shm') && 'needs a second file system' }, async () => {
  pages = { '/a': { body: block('#000') } };
  const s = site({ urls: ['/a'], visual: { enabled: true } });
  const other = fs.mkdtempSync('/dev/shm/rw-');
  try {
    assert.notEqual(fs.statSync(other).dev, fs.statSync(s.dir).dev, 'the test needs two file systems');
    fs.symlinkSync(other, s.base);
    for (const _ of [1, 2]) {
      const r = await s.capture();
      assert.equal(r.code, 0, r.out);
    }
    assert.deepEqual(fs.readdirSync(other).sort(), ['baseline.json', 'screens']);
    assert.ok(fs.lstatSync(s.base).isSymbolicLink());
  } finally {
    fs.rmSync(other, { recursive: true, force: true });
  }
});

test('every match of a mask is masked, an absent one costs no wait and is named, a broken one is an error', async () => {
  const body = (c) => `<title>t</title><body style="margin:0;background:#fff">${`<div class="dyn" style="height:200px;margin:20px;background:${c}"></div>`.repeat(3)}`;
  pages = { '/m': { body: body('#000') } };
  const s = site({ urls: ['/m'], visual: { enabled: true, masks: ['.dyn', '#nowhere'] } });
  const start = Date.now();
  assert.equal((await s.capture()).code, 0);
  assert.ok(Date.now() - start < 20000, `capture waited ${Date.now() - start} ms for a selector the page lacks`);
  pages = { '/m': { body: body('#fff') } };
  const r = await s.check();
  assert.equal(r.code, 0, r.out);
  assert.match(r.out, /\[MASK\].*#nowhere/);
  assert.doesNotMatch(r.out, /\[MASK\].*\.dyn/);
  s.write({ urls: ['/m'], visual: { enabled: true, masks: ['#x['] } });
  for (const bad of [await s.check(), await s.capture()]) {
    assert.equal(bad.code, 2, bad.out);
    assert.match(bad.out, /"#x\[" is not a valid selector/);
  }
});
