// One filter hides secrets in the output of every wrapper. It must catch the common credential shapes,
// keep different secrets apart, leave ordinary code readable, and never print a value it could not hide.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { makeRedactor, sipHash24 } from '../tools/lib/redact.mjs';

const TOOLS = fileURLToPath(new URL('../tools/', import.meta.url));
const KEY = '00112233445566778899aabbccddeeff';
const TAG = /\[REDACTED:[0-9a-f]{8}\]/;
// Joined at run time, so that no scanner reads this file as a leak.
const j = (...parts) => parts.join('');
const AWS = j('AKIA', 'ABCDEFGHIJKLMNOP');

function sandbox(t) {
  const base = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'cklph-redact-')));
  t.after(() => fs.rmSync(base, { recursive: true, force: true }));
  const repo = path.join(base, 'repo'), bin = path.join(base, 'bin');
  fs.mkdirSync(repo); fs.mkdirSync(bin);
  const env = { ...process.env, PATH: `${bin}:${process.env.PATH}`, XDG_CONFIG_HOME: path.join(base, 'config') };
  const run = (tool, args, extra = {}) => spawnSync('/bin/bash', [path.join(TOOLS, tool), ...args], { cwd: base, encoding: 'utf8', env: { ...env, ...extra } });
  const redact = (args, input, extra = {}) => spawnSync(process.execPath, [path.join(TOOLS, 'lib/redact.mjs'), ...args], { cwd: base, encoding: 'utf8', input, env: { ...env, ...extra } });
  const put = (f, body) => { fs.mkdirSync(path.dirname(path.join(repo, f)), { recursive: true }); fs.writeFileSync(path.join(repo, f), body); };
  const stub = (name, body) => fs.writeFileSync(path.join(bin, name), `#!/bin/bash\n${body}\n`, { mode: 0o755 });
  return { base, repo, bin, run, redact, put, stub };
}

test('the hash is SipHash-2-4', () => {
  const bytes = n => Array.from({ length: n }, (_, i) => i);
  const key = bytes(16).map(b => b.toString(16).padStart(2, '0')).join('');
  assert.equal(sipHash24(key, bytes(15)), 'a129ca6149be45e5');   // the example in the SipHash paper
});

test('common credential forms are hidden', () => {
  const redact = makeRedactor(KEY);
  const cases = {
    aws: [AWS, AWS],
    'yaml password': [j('password: hunter2', 'hunter2'), 'hunter2hunter2'],
    'aws secret key': [j('aws_secret_access_key = wJalrXUtnFEMI', '/K7MDENG/bPxRfiCYEXAMPLEKEY'), 'wJalrXUtnFEMI'],
    'compose env': [j('DB_PASSWORD: s3cr3t', 'pass99'), 's3cr3tpass99'],
    'azure key': [j('AccountName=a;AccountKey=', 'Zm9vYmFyYmF6cXV4==;Suffix=x'), 'Zm9vYmFyYmF6cXV4'],
    'slack webhook': [j('https://hooks.slack.com/', 'services/T0000/B0000/abcdefghijkl'), 'abcdefghijkl'],
    basic: [j('Authorization: Basic ', 'dXNlcjpwYXNzd29yZA=='), 'dXNlcjpwYXNzd29yZA'],
    google: [j('GOCSPX-', 'abcdefghij1234567890'), 'abcdefghij1234567890'],
    sendgrid: [j('SG.', 'abcdefghijklmnopqrst.', 'uvwxyzabcdefghijklmnop'), 'abcdefghijklmnopqrst'],
    'quoted with a space': [j('const password = "correct horse', ' battery"'), 'horse'],
    'quoted with a dollar': [j("secret: 'pa$$w0rd", "xyz'"), 'w0rdxyz'],
    'url password': [j('postgres://app:', 'p4ssw0rd@db/x'), 'p4ssw0rd'],
    'private key': [j('-----BEGIN RSA PRIVATE', ' KEY-----\nMIIabc\n-----END RSA PRIVATE KEY-----'), 'MIIabc'],
  };
  for (const [name, [text, secret]] of Object.entries(cases)) {
    const out = redact(text);
    assert.ok(!out.includes(secret), `${name}: ${out}`);
    assert.match(out, TAG, name);
    assert.equal(redact(out), out, `${name}: a second pass changes nothing`);
  }
});

test('ordinary code stays readable', () => {
  const redact = makeRedactor(KEY);
  for (const text of ['const token = await getToken(req);', 'password: string;', 'if (!secret) throw new Error("no secret");', 'const apiKey = process.env.API_KEY;', 'token: ctx.session.token,',
    'headers.set("Authorization", `Bearer ${token}`);', 'SECRET_KEY=${SECRET_KEY}', 'see docs/token: src/auth/token.ts:12', 'tokens: 4096', 'access_key_id'])
    assert.equal(redact(text), text);
});

test('different secrets get different tags, the same secret the same one, and no key means no hash', () => {
  const redact = makeRedactor(KEY);
  const a = redact(AWS), b = redact(j('AKIA', 'ZZZZEFGHIJKLMNOP'));
  assert.notEqual(a, b);
  assert.equal(redact(`x ${AWS}`), `x ${a}`);
  assert.notEqual(makeRedactor(KEY.replace('0', '1'))(AWS), a, 'another project has another tag');
  assert.equal(makeRedactor(undefined)(AWS), '[REDACTED]');
  assert.equal(makeRedactor(KEY, true)(AWS.toLowerCase()), a, 'a lower-cased baseline entry gets the same tag');
});

test('the key is made once, for this user only, and differs per project', t => {
  const s = sandbox(t);
  const key = dir => s.redact(['key', dir]).stdout.trim();
  const other = path.join(s.base, 'other');
  fs.mkdirSync(other);
  const first = key(s.repo);
  assert.match(first, /^[0-9a-f]{32}$/);
  assert.equal(key(s.repo), first);
  assert.notEqual(key(other), first);
  assert.equal(fs.statSync(path.join(s.base, 'config/cklph-audit/redact.key')).mode & 0o777, 0o600);
  assert.deepEqual(fs.readdirSync(path.join(s.base, 'config/cklph-audit')), ['redact.key']);
});

test('an unusable key still hides the secret and says so', t => {
  const s = sandbox(t);
  fs.mkdirSync(path.join(s.base, 'config/cklph-audit'), { recursive: true });
  fs.writeFileSync(path.join(s.base, 'config/cklph-audit/redact.key'), 'broken\n');
  const r = s.redact(['filter', s.repo], `{"snippet":"${AWS}"}\n`);
  assert.equal(r.stdout, '{"snippet":"[REDACTED]"}\n');
  assert.match(r.stderr, /no redaction key/);
});

test('a secret is hidden before the text is cut', t => {
  const s = sandbox(t);
  const r = s.redact(['filter', s.repo, '20'], `${JSON.stringify({ snippet: `0123456789 ${AWS}`, rationale: 'a longer text that is not cut' })}\n`);
  const o = JSON.parse(r.stdout);
  assert.equal(o.snippet.length, 20);
  assert.ok(!o.snippet.includes('AKIA'));
  assert.equal(o.rationale, 'a longer text that is not cut');
});

test('no wrapper prints a secret that it found', t => {
  const s = sandbox(t);
  s.put('src/a.js', `function leak() { try { save("${AWS}"); } catch (e) {} }\nfetchThing("${AWS}");\nconst r = cfg.x || "${AWS}";\n`);
  s.stub('semgrep', `case "$*" in *--help*) exit 0;; esac\necho '{"results":[{"check_id":"r","path":"a.js","start":{"line":1},"extra":{"severity":"ERROR","lines":"k = ${AWS}","message":"m"}}],"errors":[]}'`);
  s.stub('jscpd', `out=""; while [ $# -gt 0 ]; do case "$1" in --output|-o) out="$2";; esac; shift; done; mkdir -p "$out"; echo '{"duplicates":[{"firstFile":{"name":"a.js","start":1,"end":2},"secondFile":{"name":"b.js","start":1,"end":2},"lines":9,"tokens":90,"fragment":"k = ${AWS}"}]}' > "$out/jscpd-report.json"`);
  const RUNS = [['sast.sh', [s.repo]], ['fallbacks.sh', [s.repo]], ['variant-sweep.sh', [s.repo, 'fetchThing']], ['cpg.sh', [s.repo, 'callers', 'fetchThing']], ['dry.sh', [s.repo]]];
  for (const [tool, args] of RUNS) {
    const r = s.run(tool, args);
    assert.match(r.stdout, TAG, `${tool} shows the finding with a tag: ${r.stdout}${r.stderr}`);
    assert.ok(!r.stdout.includes(AWS), `${tool} printed the secret`);
  }
});

test('every wrapper that prints findings sends them through the filter', () => {
  const NONE = { 'safe-git.sh': 'git output, for an agent whose own output is redacted', 'feed-status.sh': 'dates only' };
  for (const f of fs.readdirSync(TOOLS).filter(n => n.endsWith('.sh') && !NONE[n]))
    assert.match(fs.readFileSync(path.join(TOOLS, f), 'utf8'), /\| redact_out\b/, `${f} never calls redact_out`);
});

test('no wrapper prints a secret from the error output of a scanner', t => {
  const s = sandbox(t);
  s.put('package.json', '{}');
  const boom = `echo "${'x'.repeat(290)} ${AWS}" >&2; exit 3`;
  for (const n of ['semgrep', 'gitleaks', 'npx', 'jscpd']) s.stub(n, `case "$*" in *--help*) exit 0;; esac\n${boom}`);
  for (const [tool, args] of [['sast.sh', [s.repo]], ['secrets.sh', [s.repo]], ['deadcode.sh', ['--trust-repo-tools', s.repo]], ['layering.sh', ['--trust-repo-tools', s.repo]], ['dry.sh', [s.repo]]]) {
    const r = s.run(tool, args);
    assert.match(r.stderr, /xxxx \[REDACTED/, `${tool}: ${r.stderr}`);
    assert.ok(!r.stderr.includes('AKIA'), `${tool} printed a secret, or the start of one`);
  }
  const raw = fs.readdirSync(TOOLS).filter(f => f.endsWith('.sh') && /echo "[^\n]*\$\(head -c/.test(fs.readFileSync(path.join(TOOLS, f), 'utf8')));
  assert.deepEqual(raw, [], 'every message quotes a scanner through error_text');
});

test('the tags of the trusted tools belong to the audited repo, not to the folder they start in', t => {
  const s = sandbox(t);
  s.put('package.json', '{}');
  s.put('a.ts', 'x\n');
  s.put('tsconfig.json', '{}');
  const want = s.redact(['filter', s.repo], AWS).stdout;
  assert.match(want, TAG);
  const knip = `{"issues":[{"file":"a.ts","exports":[{"name":"${AWS}","line":1}]}]}`;
  const cruise = `{"modules":[{"source":"a.ts","dependencies":[{"resolved":"${AWS}","rules":[{"name":"r"}]}]}]}`;
  const eslint = `[{"filePath":"a.ts","messages":[{"ruleId":"@typescript-eslint/no-floating-promises","line":1,"message":"${AWS}"}]}]`;
  s.stub('npx', `case "$*" in *knip*) echo '${knip}';; *depcruise*) echo '${cruise}';; *print-config*) echo '{"rules":{"@typescript-eslint/no-floating-promises":[2]}}';; *eslint*) echo '${eslint}';; esac`);
  for (const tool of ['deadcode.sh', 'layering.sh', 'await.sh']) {
    const r = s.run(tool, ['--trust-repo-tools', s.repo]);
    assert.ok(r.stdout.includes(want), `${tool}: ${r.stdout}${r.stderr}`);
  }
});

test('without node, docsdrift.sh hides its tokens', t => {
  const s = sandbox(t);
  s.put('README.md', `see \`x/${AWS}\`\n`);
  const bin = path.join(s.base, 'nonode');
  fs.mkdirSync(bin);
  for (const p of ['git', 'grep', 'sed', 'tr', 'cat']) fs.symlinkSync(spawnSync('/bin/sh', ['-c', `command -v ${p}`], { encoding: 'utf8' }).stdout.trim(), path.join(bin, p));
  const r = s.run('docsdrift.sh', [s.repo, path.join(s.repo, 'README.md')], { PATH: bin });
  assert.ok(!r.stdout.includes(AWS), r.stdout);
  assert.equal(JSON.parse(r.stdout)[0].line, 1, 'the finding itself stays');
});
