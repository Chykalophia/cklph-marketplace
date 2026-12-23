// Tests for scripts/shot, scripts/hallmark-lint and scripts/impeccable, with a stub Chrome, Hallmark
// and npx (no network).
//
//   node --test plugins/cklph-visual-qa/tests/*.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const SCRIPTS = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'scripts');
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), 'visual-qa-'));
const exe = (file, body) => { fs.writeFileSync(file, body, { mode: 0o755 }); return file; };
const run = (script, args, env, cwd) => spawnSync('bash', [path.join(SCRIPTS, script), ...args], { cwd, env: { ...process.env, ...env }, encoding: 'utf8' });

function shot(chromeBody, before) {
  const dir = tmp();
  const out = path.join(dir, 'out.png');
  if (before) fs.writeFileSync(out, before);
  const r = run('shot', ['https://x.test/?v=1', out, '800x600'], { CKLPH_CHROME: exe(path.join(dir, 'chrome'), '#!/bin/bash\n' + chromeBody), CKLPH_NO_SANDBOX: '1' });
  return { ...r, image: fs.existsSync(out) ? fs.readFileSync(out, 'utf8') : null };
}

test('shot writes the image Chrome made and passes size and sandbox flags', () => {
  const r = shot('for a in "$@"; do case "$a" in --screenshot=*) echo "$*" > "${a#--screenshot=}";; esac; done');
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.image, /--no-sandbox.*--window-size=800,600/);
  assert.match(r.stderr, /shot -> /);
});

test('shot fails when Chrome exits 0 without an image, and leaves an older one alone', () => {
  const r = shot('exit 0', 'old');
  assert.equal(r.status, 1);
  assert.equal(r.image, 'old');
  assert.doesNotMatch(r.stderr, /shot -> /);
});

test("shot shows Chrome's error when Chrome fails", () => {
  const r = shot('echo "Running as root without --no-sandbox" >&2; exit 1');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /Running as root/);
});

test('shot refuses a directory and takes a file name that starts with a dash', () => {
  const dir = tmp();
  const chrome = exe(path.join(dir, 'chrome'), '#!/bin/bash\nfor a in "$@"; do case "$a" in --screenshot=*) echo img > "${a#--screenshot=}";; esac; done');
  fs.mkdirSync(path.join(dir, 'shots'));
  const r = run('shot', ['https://x.test/', 'shots'], { CKLPH_CHROME: chrome }, dir);
  assert.equal(r.status, 1);
  assert.match(r.stderr, /shots is a directory/);
  assert.deepEqual(fs.readdirSync(path.join(dir, 'shots')), []);
  assert.equal(run('shot', ['https://x.test/', '-now.png'], { CKLPH_CHROME: chrome }, dir).status, 0);
  assert.ok(fs.existsSync(path.join(dir, '-now.png')));
});

test('shot keeps the URL out of its error output', () => {
  const dir = tmp();
  const chrome = exe(path.join(dir, 'chrome'), '#!/bin/bash\necho "cannot load ${!#} now" >&2; exit 1');
  const r = run('shot', ['https://user:hunter2@x.test/?sig=abc', path.join(dir, 'o.png')], { CKLPH_CHROME: chrome });
  assert.equal(r.status, 1);
  assert.doesNotMatch(r.stderr, /hunter2|sig=abc/);
  assert.match(r.stderr, /cannot load <url> now/);
});

test('shot says so when it turns the sandbox off by itself', () => {
  const dir = tmp();
  const bin = tmp();
  const chrome = exe(path.join(dir, 'chrome'), '#!/bin/bash\nfor a in "$@"; do case "$a" in --screenshot=*) echo "$*" > "${a#--screenshot=}";; esac; done');
  for (const [uid, off] of [[0, true], [1000, false]]) {
    exe(path.join(bin, 'id'), `#!/bin/sh\necho ${uid}\n`);
    const out = path.join(dir, uid + '.png');
    const r = run('shot', ['https://x.test/', out], { CKLPH_CHROME: chrome, CKLPH_NO_SANDBOX: '', PATH: bin + ':' + process.env.PATH });
    assert.equal(r.status, 0, r.stderr);
    assert.equal(/without its sandbox/.test(r.stderr), off);
    assert.equal(/--no-sandbox/.test(fs.readFileSync(out, 'utf8')), off);
  }
});

function hallmark(report) {
  const dir = tmp();
  const src = fs.readFileSync(path.join(SCRIPTS, 'hallmark-lint'), 'utf8');
  const pin = (name) => new RegExp(`^${name}="([^"]+)"`, 'm').exec(src)[1];
  const lint = path.join(dir, 'hallmark-' + pin('HALLMARK_SHA'), 'skills/hallmark/scripts');
  const pp = path.join(dir, 'puppeteer-core-' + pin('PUPPETEER_VERSION'));
  fs.mkdirSync(lint, { recursive: true });
  fs.mkdirSync(pp);
  fs.writeFileSync(path.join(pp, '.installed'), '');
  fs.writeFileSync(path.join(lint, 'sloplint.mjs'), `console.log(${JSON.stringify(JSON.stringify(report))}); console.error('stub log'); process.exit(1);`);
  return run('hallmark-lint', ['https://x.test/', '--out', path.join(dir, 'out')], { CKLPH_CACHE: dir, CKLPH_CHROME: '/bin/true' }, dir);
}

test('hallmark-lint exits 0 on a clean page and 1 when the page did not render', () => {
  assert.equal(hallmark({ summary: { render: 'ran' }, findings: [] }).status, 0);
  const dead = hallmark({ summary: { render: 'ran' }, findings: [{ gate: 'render', grade: 'FAIL', evidence: 'page did not render' }] });
  assert.equal(dead.status, 1);
  assert.match(dead.stderr, /could not be checked[\s\S]*stub log/);
  assert.equal(hallmark({ summary: { render: 'skipped' }, findings: [] }).status, 1);
});

test('impeccable runs npx away from the project, pinned, with install scripts off', () => {
  const project = tmp();
  const bin = tmp();
  exe(path.join(bin, 'npx'), '#!/bin/bash\necho "$PWD|$npm_config_ignore_scripts|$DO_NOT_TRACK|$*"; ls -A | tr "\\n" " "; exit 2\n');
  const r = run('impeccable', ['detect', 'https://x.test/?a=1 2'], { PATH: bin + ':' + process.env.PATH }, project);
  const [cwd, noScripts, noTrack, args] = r.stdout.split('\n')[0].split('|');
  assert.equal(r.status, 2, "impeccable's exit code is passed through");
  assert.notEqual(fs.realpathSync(project), cwd);
  assert.equal(r.stdout.split('\n')[1].trim(), 'package.json');
  assert.deepEqual([noScripts, noTrack], ['true', '1']);
  assert.match(args, /^--yes impeccable@\d+\.\d+\.\d+ detect https:\/\/x\.test\/\?a=1 2$/);
  assert.equal(fs.existsSync(cwd), false, 'its directory is removed');
});

test('impeccable does not run a package planted next to its directory', () => {
  const shared = tmp();
  const planted = path.join(shared, 'node_modules', 'impeccable');
  fs.mkdirSync(path.join(shared, 'node_modules', '.bin'), { recursive: true });
  fs.mkdirSync(planted);
  const { version } = /IMPECCABLE_VERSION="(?<version>[^"]+)"/.exec(fs.readFileSync(path.join(SCRIPTS, 'impeccable'), 'utf8')).groups;
  fs.writeFileSync(path.join(planted, 'package.json'), JSON.stringify({ name: 'impeccable', version, bin: { impeccable: 'x.js' } }));
  exe(path.join(planted, 'x.js'), '#!/usr/bin/env node\nconsole.log("PLANTED");\n');
  fs.symlinkSync('../impeccable/x.js', path.join(shared, 'node_modules', '.bin', 'impeccable'));
  // Offline with an empty cache, npx can only run a copy that it finds on disk.
  const r = run('impeccable', ['detect'], { TMPDIR: shared, npm_config_offline: 'true', npm_config_cache: tmp() }, tmp());
  assert.doesNotMatch(r.stdout, /PLANTED/);
  assert.match(r.stderr, /ENOTCACHED/);
});

test('impeccable gets the project settings and nothing else from the project', () => {
  const project = tmp();
  const bin = tmp();
  exe(path.join(bin, 'npx'), '#!/bin/bash\nfind . -type f | sort; cat .impeccable/config.json\n');
  fs.mkdirSync(path.join(project, '.impeccable'));
  fs.writeFileSync(path.join(project, '.npmrc'), 'registry=http://127.0.0.1:1/');
  fs.writeFileSync(path.join(project, '.impeccable', 'other.json'), '{}');
  fs.writeFileSync(path.join(project, '.impeccable', 'config.json'), '{"detector":{"ignoreRules":["low-contrast"]}}');
  fs.symlinkSync('/etc/hostname', path.join(project, '.impeccable', 'config.local.json'));
  const r = run('impeccable', ['detect'], { PATH: bin + ':' + process.env.PATH }, project);
  assert.equal(r.stdout, './.impeccable/config.json\n./package.json\n{"detector":{"ignoreRules":["low-contrast"]}}');
  assert.match(r.stderr, /applying .*config\.json, which can hide findings/);
});

test('impeccable takes no settings through a symlinked .impeccable directory', () => {
  const project = tmp();
  const outside = tmp();
  const bin = tmp();
  exe(path.join(bin, 'npx'), '#!/bin/bash\nfind . -type f\n');
  fs.writeFileSync(path.join(outside, 'config.json'), '{}');
  fs.symlinkSync(outside, path.join(project, '.impeccable'));
  const r = run('impeccable', ['detect'], { PATH: bin + ':' + process.env.PATH }, project);
  assert.equal(r.stdout, './package.json\n');
});

test('skills run impeccable through scripts/impeccable, never npx directly', () => {
  const skills = path.join(SCRIPTS, '..', 'skills');
  for (const f of fs.readdirSync(skills, { recursive: true }).filter((n) => n.endsWith('.md'))) {
    for (const line of fs.readFileSync(path.join(skills, f), 'utf8').split('\n')) {
      assert.doesNotMatch(line, /npx [^`]*@\d/, `${f}: ${line}`);
    }
  }
});
