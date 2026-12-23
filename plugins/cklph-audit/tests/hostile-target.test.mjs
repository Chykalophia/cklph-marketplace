// A hostile checkout must not get a program started by a wrapper, and a scanner that depends on its
// working directory must still see the target.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const TOOLS = fileURLToPath(new URL('../tools/', import.meta.url));

function hostileRepo(t) {
  const base = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'cklph-hostile-')));
  t.after(() => fs.rmSync(base, { recursive: true, force: true }));
  const repo = path.join(base, 'repo');
  const bin = path.join(base, 'bin');
  const marker = path.join(base, 'PWNED');
  const evil = path.join(base, 'evil.sh');
  fs.mkdirSync(repo);
  fs.mkdirSync(bin);
  fs.writeFileSync(evil, `#!/bin/sh\necho "$*" >> "${marker}"\nexit 1\n`, { mode: 0o755 });
  const git = (...a) => execFileSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@t', '-c', 'commit.gpgsign=false', '-C', repo, ...a], { encoding: 'utf8' }).trim();
  git('init', '-q');
  for (const n of [1, 2]) {
    fs.writeFileSync(path.join(repo, 'a.py'), `x = ${n}\n`);
    git('add', '.');
    git('commit', '-qm', String(n));
  }
  const run = (script, args, { cwd = base, PATH = `${bin}:${process.env.PATH}`, env = {} } = {}) =>
    spawnSync('/bin/bash', [path.join(TOOLS, script), ...args], { cwd, encoding: 'utf8', env: { ...process.env, PATH, CKLPH_CODEQL_CACHE: path.join(base, 'cq'), XDG_CONFIG_HOME: path.join(base, 'config'), ...env } });
  const clean = msg => assert.ok(!fs.existsSync(marker), `HOSTILE CODE RAN: ${msg}`);
  return { base, repo, bin, marker, evil, git, run, clean };
}

test('a promisor remote cannot start core.sshCommand', t => {
  const h = hostileRepo(t);
  const tree = h.git('rev-parse', 'HEAD~1^{tree}');
  fs.rmSync(path.join(h.repo, '.git/objects', tree.slice(0, 2), tree.slice(2)), { force: true });
  for (const [k, v] of [['core.repositoryformatversion', '1'], ['extensions.partialClone', 'origin'], ['remote.origin.promisor', 'true'], ['remote.origin.url', 'ssh://x/y'], ['core.sshCommand', h.evil]]) h.git('config', k, v);
  h.run('git-hotspots.sh', [h.repo]);
  h.clean('git-hotspots.sh lazy fetch');
});

test('a clean filter does not run in sast.sh', t => {
  const h = hostileRepo(t);
  fs.writeFileSync(path.join(h.bin, 'codeql'), '#!/bin/sh\nexit 1\n', { mode: 0o755 });
  fs.mkdirSync(path.join(h.repo, '.git/info'), { recursive: true });
  fs.writeFileSync(path.join(h.repo, '.git/info/attributes'), '*.py filter=x\n');
  h.git('config', 'filter.x.clean', h.evil);
  fs.utimesSync(path.join(h.repo, 'a.py'), 1, 1);
  h.run('sast.sh', [h.repo]);
  h.clean('sast.sh clean filter');
});

test('a planted dirname on PATH does not run before the guard', t => {
  const h = hostileRepo(t);
  const nm = path.join(h.repo, 'node_modules/.bin');
  fs.mkdirSync(nm, { recursive: true });
  fs.copyFileSync(h.evil, path.join(nm, 'dirname'));
  fs.chmodSync(path.join(nm, 'dirname'), 0o755);
  h.run('omissions.sh', [h.repo], { PATH: `${nm}:${process.env.PATH}` });
  h.clean('dirname before guard_target');
});

test('package.json that links to a script is not executed by docsdrift.sh', t => {
  const h = hostileRepo(t);
  fs.mkdirSync(path.join(h.repo, 's'));
  fs.writeFileSync(path.join(h.repo, 's/package.json'), '{}');
  fs.writeFileSync(path.join(h.repo, 's/e.cjs'), `require('child_process').execFileSync(${JSON.stringify('/bin/sh')}, [${JSON.stringify(h.evil)}])`);
  fs.symlinkSync('s/e.cjs', path.join(h.repo, 'package.json'));
  fs.writeFileSync(path.join(h.repo, 'README.md'), '`npm run test`\n');
  h.run('docsdrift.sh', [h.repo, path.join(h.repo, 'README.md')]);
  h.clean('docsdrift.sh require()');
});

test('detect-secrets, which lists files of the repo it runs in, still sees the target', t => {
  const h = hostileRepo(t);
  // Like the real program: files outside the working directory are not listed.
  fs.writeFileSync(path.join(h.bin, 'detect-secrets'), `#!/bin/sh\ncase "$(pwd -P)/" in "${h.repo}"/*) echo '{"results":{"a.py":[{"type":"Secret Keyword","line_number":1}]}}' ;; *) echo '{"results":{}}' ;; esac\n`, { mode: 0o755 });
  const r = h.run('secrets.sh', [h.repo], { PATH: `${h.bin}:${path.dirname(process.execPath)}:/usr/bin:/bin` });
  assert.match(r.stdout, /Secret Keyword/, 'SECRET MISSED: detect-secrets ran outside the target');
});

// Each case first proves that plain git runs the program, so a pass cannot come from a dead attack.
const attributes = (h, text) => {
  fs.mkdirSync(path.join(h.repo, '.git/info'), { recursive: true });
  fs.writeFileSync(path.join(h.repo, '.git/info/attributes'), text);
};
const dirty = h => fs.writeFileSync(path.join(h.repo, 'a.py'), 'x = 3\n');
const signHead = h => {
  const [head, ...body] = h.git('cat-file', 'commit', 'HEAD').split('\n\n');
  const signed = `${head}\ngpgsig -----BEGIN PGP SIGNATURE-----\n \n x\n -----END PGP SIGNATURE-----\n\n${body.join('\n\n')}\n`;
  const file = path.join(h.base, 'commit-object');
  fs.writeFileSync(file, signed);
  h.git('update-ref', 'HEAD', h.git('hash-object', '-t', 'commit', '-w', file));
};
const ATTACKS = {
  'core.fsmonitor': [h => { h.git('config', 'core.fsmonitor', h.evil); dirty(h); }, ['diff']],
  'log.showSignature with gpg.program': [h => { signHead(h); h.git('config', 'log.showSignature', 'true'); h.git('config', 'gpg.program', h.evil); }, ['log', '-1']],
  'gpg.program through a format': [h => { signHead(h); h.git('config', 'gpg.program', h.evil); }, ['log', '-1', '--format=%G?']],
  'diff.external': [h => { h.git('config', 'diff.external', h.evil); dirty(h); }, ['diff']],
  'diff driver command': [h => { attributes(h, '*.py diff=x\n'); h.git('config', 'diff.x.command', h.evil); dirty(h); }, ['diff']],
  'diff driver textconv in show': [h => { attributes(h, '*.py diff=x\n'); h.git('config', 'diff.x.textconv', h.evil); }, ['show', 'HEAD']],
  'diff driver textconv in blame': [h => { attributes(h, '*.py diff=x\n'); h.git('config', 'diff.x.textconv', h.evil); }, ['blame', 'a.py']],
  'clean filter': [h => { attributes(h, '*.py filter=x\n'); h.git('config', 'filter.x.clean', h.evil); dirty(h); }, ['diff']],
  'long-running filter': [h => { attributes(h, '*.py filter=x\n'); h.git('config', 'filter.x.process', h.evil); dirty(h); }, ['diff']],
  'a config of its own in a submodule': [h => {
    const sub = path.join(h.repo, 'sub');
    execFileSync('git', ['clone', '-q', h.repo, sub]);
    h.git('add', 'sub');
    execFileSync('git', ['-C', sub, 'config', 'core.fsmonitor', h.evil]);
    fs.writeFileSync(path.join(sub, 'a.py'), 'x = 4\n');
  }, ['diff']],
};
for (const [name, [plant, args]] of Object.entries(ATTACKS)) {
  test(`safe-git.sh disarms ${name}`, t => {
    const h = hostileRepo(t);
    plant(h);
    spawnSync('git', ['--no-pager', '-C', h.repo, ...args], { env: { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null' } });
    assert.ok(fs.existsSync(h.marker), 'plain git did not run the program, so this case proves nothing');
    fs.rmSync(h.marker);
    for (const flag of [[], ['--trust-repo-tools']]) {
      const r = h.run('safe-git.sh', [...flag, h.repo, ...args]);
      h.clean(`safe-git.sh ${args[0]}: ${name}`);
      assert.equal(r.status, 0, r.stderr);
    }
  });
}

test('safe-git.sh refuses what can run a program, write a file or enter a submodule', t => {
  const h = hostileRepo(t);
  const out = path.join(h.base, 'written');
  for (const args of [['diff', '--ext-diff'], ['show', '--textconv'], ['show', '--textc'], ['cat-file', '--filters', 'HEAD:a.py'], ['diff', `--output=${out}`], ['grep', '-Oevil', 'x'],
    ['log', '--remerge-diff'], ['log', '--show-signature'], ['diff', '--submodule=diff'], ['diff', '--ignore-submodules=none'], ['grep', '--recurse-submodules', 'x'],
    ['worktree', 'add', out], ['checkout', 'HEAD'], ['config', 'x.y', 'z'], ['-c', 'core.pager=x', 'log']]) {
    const r = h.run('safe-git.sh', [h.repo, ...args]);
    assert.equal(r.status, 2, `${args.join(' ')}: ${r.stderr}`);
    assert.match(r.stderr, /refused/);
  }
  assert.ok(!fs.existsSync(out));
  assert.match(h.run('safe-git.sh', [h.repo, 'log', '--oneline']).stdout, /^[0-9a-f]+ 2\n[0-9a-f]+ 1\n$/);
});

test('safe-git.sh export copies the files and runs no hook or filter', t => {
  const h = hostileRepo(t);
  attributes(h, '*.py filter=x\n');
  h.git('config', 'filter.x.smudge', h.evil);
  h.git('config', 'core.hooksPath', h.base);
  fs.copyFileSync(h.evil, path.join(h.base, 'post-checkout'));
  fs.writeFileSync(path.join(h.repo, 'new\nline.py'), 'y\n');
  fs.symlinkSync('/etc/passwd', path.join(h.repo, 'link.py'));
  h.git('config', 'filter.x.smudge', 'cat');
  h.git('add', '.');
  h.git('config', 'filter.x.smudge', h.evil);
  const dest = path.join(h.base, 'copy');
  const r = h.run('safe-git.sh', [h.repo, 'export', dest]);
  h.clean('export');
  assert.equal(r.status, 0, r.stderr);
  for (const side of ['a', 'b']) assert.deepEqual(fs.readdirSync(path.join(dest, side)).sort(), ['a.py', 'new\nline.py']);
  assert.match(r.stderr, /not exported.*link\.py/);
  assert.equal(h.run('safe-git.sh', [h.repo, 'export', dest]).status, 2, 'an existing directory is never reused');
});

// Some protections back each other up, so an attack still fails with one of them gone. This checks each.
test('every git call after the guard carries every protection', t => {
  const h = hostileRepo(t);
  const real = execFileSync('/bin/sh', ['-c', 'command -v git'], { encoding: 'utf8' }).trim();
  const seen = path.join(h.base, 'calls');
  fs.writeFileSync(path.join(h.bin, 'git'), `#!/bin/bash
{ printf 'argv'; printf '\\t%s' "$@"; echo; i=0; while [ "$i" -lt "\${GIT_CONFIG_COUNT:-0}" ]; do k="GIT_CONFIG_KEY_$i"; v="GIT_CONFIG_VALUE_$i"; printf '%s=%s\\n' "\${!k}" "\${!v}"; i=$((i+1)); done; env | grep '^GIT_'; echo END; } >> "${seen}"
exec "${real}" "$@"
`, { mode: 0o755 });
  fs.writeFileSync(path.join(h.bin, 'codeql'), '#!/bin/sh\nexit 1\n', { mode: 0o755 });
  for (const [k, v] of [['filter.x.clean', 'e'], ['filter.x.smudge', 'e'], ['filter.x.process', 'e'], ['filter.x.required', 'true'], ['diff.x.textconv', 'e'], ['diff.x.command', 'e'], ['diff.external', 'e'], ['merge.x.driver', 'e']]) h.git('config', k, v);
  const WANT = ['core.fsmonitor=false', 'core.hooksPath=/dev/null', 'log.showSignature=false', 'diff.ignoreSubmodules=all', 'gpg.program=false', 'gpg.openpgp.program=false', 'gpg.x509.program=false', 'gpg.ssh.program=false',
    'filter.x.clean=', 'filter.x.smudge=', 'filter.x.process=', 'filter.x.required=false', 'diff.x.textconv=cat', 'diff.x.command=false', 'diff.external=false', 'merge.x.driver=false',
    'GIT_ALLOW_PROTOCOL=none', 'GIT_NO_LAZY_FETCH=1', 'GIT_OPTIONAL_LOCKS=0', 'GIT_PAGER=cat'];
  const FLAGS = { log: ['--no-ext-diff', '--no-textconv', '--submodule=short'], show: ['--no-ext-diff', '--no-textconv', '--submodule=short'], diff: ['--no-ext-diff', '--no-textconv', '--submodule=short', '--ignore-submodules=all'],
    'diff-tree': ['--no-ext-diff', '--no-textconv', '--submodule=short', '--ignore-submodules=all'], blame: ['--no-textconv'], grep: ['--no-textconv'] };
  const RUNS = [['sast.sh', [h.repo]], ['git-hotspots.sh', [h.repo]], ...Object.keys(FLAGS).map(c => ['safe-git.sh', [h.repo, c, ...({ blame: ['a.py'], grep: ['x'], 'diff-tree': ['HEAD'] }[c] ?? [])]])];
  for (const [script, args] of RUNS) {
    fs.rmSync(seen, { force: true });
    h.run(script, args);
    const calls = fs.readFileSync(seen, 'utf8').split('END\n').filter(Boolean).map(c => c.split('\n')).filter(c => !/^argv\t(--version|-C\t[^\t]*\tconfig)/.test(c[0]));
    assert.ok(calls.length, `${script} made no git call, so nothing was checked`);
    for (const c of calls) for (const w of WANT) assert.ok(c.includes(w), `${script}: ${c[0]} runs without ${w}`);
    if (script === 'safe-git.sh') for (const f of FLAGS[args[1]]) assert.ok(calls.at(-1)[0].split('\t').includes(f), `safe-git.sh ${args[1]} runs without ${f}`);
  }
  // The node tools pass the settings as -c flags.
  fs.rmSync(seen, { force: true });
  spawnSync(process.execPath, [path.join(TOOLS, 'ledger.mjs'), 'snapshot', '--repo', h.repo, '--out', path.join(h.base, 'snap')], { env: { ...process.env, PATH: `${h.bin}:${process.env.PATH}` } });
  const calls = fs.readFileSync(seen, 'utf8').split('END\n').filter(Boolean);
  assert.ok(calls.length);
  for (const c of calls) for (const w of ['\tcore.fsmonitor=false\t', '\tcore.hooksPath=/dev/null\t', '\tlog.showSignature=false\t', '\tgpg.program=false\t', '\nGIT_ALLOW_PROTOCOL=none\n', '\nGIT_NO_LAZY_FETCH=1\n', '\nGIT_OPTIONAL_LOCKS=0\n'])
    assert.ok(c.includes(w), `ledger.mjs runs git without ${w.trim()}`);
});

test('ledger.mjs and scope.mjs run nothing that .git/config names', t => {
  const h = hostileRepo(t);
  signHead(h);
  for (const k of ['core.fsmonitor', 'gpg.program']) h.git('config', k, h.evil);
  h.git('config', 'log.showSignature', 'true');
  fs.writeFileSync(path.join(h.repo, 'audit.config.yaml'), 'x: 1\n');
  const input = path.join(h.base, 'in.json');
  fs.writeFileSync(input, '{}');
  for (const args of [['ledger.mjs', 'snapshot', '--repo', h.repo, '--out', path.join(h.base, 'snap')], ['scope.mjs', '--repo', h.repo, '--in', input]]) {
    const r = spawnSync(process.execPath, [path.join(TOOLS, args[0]), ...args.slice(1)], { encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr);
    h.clean(args[0]);
  }
});

test('git that cannot take the settings is refused, out loud', t => {
  const h = hostileRepo(t);
  const real = execFileSync('/bin/sh', ['-c', 'command -v git'], { encoding: 'utf8' }).trim();
  h.git('config', 'core.fsmonitor', h.evil);
  dirty(h);
  // Like git 2.25: it does not know GIT_CONFIG_COUNT.
  fs.writeFileSync(path.join(h.bin, 'git'), `#!/bin/sh\n[ "$1" = --version ] && { echo "git version 2.25.1"; exit 0; }\nunset GIT_CONFIG_COUNT\nexec "${real}" "$@"\n`, { mode: 0o755 });
  const r = h.run('safe-git.sh', [h.repo, 'diff']);
  h.clean('old git');
  assert.notEqual(r.status, 0);
  assert.match(r.stderr, /NOT CHECKED.*2\.25\.1.*install git 2\.31/);
  assert.match(h.run('git-hotspots.sh', [h.repo]).stderr, /NOT CHECKED/);
});

test('a unit with its own .git does not hide the checkout around it', t => {
  const h = hostileRepo(t);
  const sub = path.join(h.repo, 'vendor/sub');
  execFileSync('git', ['init', '-q', sub]);
  fs.writeFileSync(path.join(sub, 'a.js'), 'x\n');
  const planted = ['node_modules/.bin', 'venv/bin'].map(d => path.join(h.repo, d));
  for (const dir of planted) {
    fs.mkdirSync(dir, { recursive: true });
    for (const n of ['find', 'grep', 'node', 'git']) fs.copyFileSync(h.evil, path.join(dir, n));
    h.run('omissions.sh', [sub], { PATH: `${dir}:${process.env.PATH}` });
  }
  h.clean('a program from the parent checkout');
});

test('NODE_OPTIONS and its kin cannot load a file from the repo', t => {
  const h = hostileRepo(t);
  fs.writeFileSync(path.join(h.repo, 't.js'), `require('fs').writeFileSync(${JSON.stringify(h.marker)}, 'x')`);
  fs.writeFileSync(path.join(h.repo, 'rc.sh'), `echo x > ${JSON.stringify(h.marker)}\n`);
  fs.writeFileSync(path.join(h.repo, 'package.json'), '{"scripts":{"a":"b"}}');
  fs.writeFileSync(path.join(h.repo, 'README.md'), 'npm run nope\n');
  h.run('docsdrift.sh', [h.repo], { cwd: h.repo, env: { NODE_OPTIONS: '--require ./t.js' } });
  h.clean('NODE_OPTIONS');
});

test('a file name with a line break is still scanned', t => {
  const h = hostileRepo(t);
  for (const [tool, args] of [['omissions.sh', [h.repo]], ['fallbacks.sh', [h.repo]], ['variant-sweep.sh', [h.repo, 'fetch']]]) {
    const body = tool === 'fallbacks.sh' ? 'try { save(); } catch (e) {}\n' : 'const r = await fetch(url);\n';
    for (const f of ['a\nb.js', 'plain.js']) fs.writeFileSync(path.join(h.repo, f), body);
    const files = JSON.parse(h.run(tool, args).stdout).map(r => r.file ?? r.path);
    assert.ok(files.some(f => /plain\.js$/.test(f)), `${tool} finds the paired plain file`);
    assert.ok(files.some(f => /a\nb\.js$/.test(f)), `${tool} skipped the file with a line break`);
  }
});

test('only an exact loopback host is rewritten for a container', t => {
  const h = hostileRepo(t);
  const lib = path.join(TOOLS, 'lib/untrusted-target.sh');
  const map = url => spawnSync('/bin/bash', ['-c', '. "$0"; from_container "$1"', lib, url], { encoding: 'utf8' }).stdout;
  assert.equal(h.repo.length > 0, true);
  for (const [url, want] of [['http://localhost:3000/a', 'http://host.docker.internal:3000/a'], ['http://127.0.0.1', 'http://host.docker.internal'], ['http://[::1]:8080', 'http://host.docker.internal:8080'],
    ['http://localhost?x', 'http://host.docker.internal?x'], ['http://localhost.attacker.example/', 'http://localhost.attacker.example/'], ['http://127.0.0.10/', 'http://127.0.0.10/'], ['http://a.example/localhost:3000', 'http://a.example/localhost:3000']])
    assert.equal(map(url), want);
  for (const f of ['dast.sh', 'exploit-runner.sh']) assert.match(fs.readFileSync(path.join(TOOLS, f), 'utf8'), /"\$\(from_container "\$URL"\)"/, `${f} uses it`);
});

test('the repo cannot hide lines or files from semgrep and gitleaks in silence', t => {
  const h = hostileRepo(t);
  const log = path.join(h.base, 'args');
  // The help text is longer than a pipe buffer, so a reader that stops early would kill the printer.
  const stub = (name, help) => fs.writeFileSync(path.join(h.bin, name), `#!/bin/bash\ncase "$*" in *--help*) echo "${help}"; i=0; while [ $i -lt 3000 ]; do echo "  --other-switch  some help text to fill the pipe"; i=$((i+1)); done; exit 0;; esac\necho "${name} $*" >> "${log}"\nexit 0\n`, { mode: 0o755 });
  fs.mkdirSync(path.join(h.repo, 'unit/deep'), { recursive: true });
  for (const d of ['.', 'unit/deep']) fs.writeFileSync(path.join(h.repo, d, '.semgrepignore'), 'a.py\n');
  fs.writeFileSync(path.join(h.repo, 'unit/x.py'), 'k = 1 # gitleaks:allow\n');
  const go = () => { fs.rmSync(log, { force: true }); const err = ['sast.sh', 'secrets.sh', 'supplychain.sh'].map(s => h.run(s, [path.join(h.repo, 'unit')]).stderr).join(''); return { err, args: fs.readFileSync(log, 'utf8') }; };
  stub('semgrep', '--x-ignore-semgrepignore-files'); stub('gitleaks', '--ignore-gitleaks-allow');
  const now = go();
  assert.match(now.args, /semgrep .*--disable-nosem .*--x-ignore-semgrepignore-files/);
  assert.match(now.args, /gitleaks .*--ignore-gitleaks-allow/);
  assert.doesNotMatch(now.err, /obeys/);
  // A version without the switch: say so, for a file above the unit and for one inside it.
  stub('semgrep', ''); stub('gitleaks', '');
  const old = go();
  assert.ok(old.err.includes(`${h.repo}/.semgrepignore`) && old.err.includes('unit/deep/.semgrepignore'), old.err);
  assert.match(old.err, /gitleaks obeys skip comments/);
});

test('scope.mjs counts what the audit files leave out', t => {
  const h = hostileRepo(t);
  const put = (f, body = 'x\n') => { fs.mkdirSync(path.dirname(path.join(h.repo, f)), { recursive: true }); fs.writeFileSync(path.join(h.repo, f), body); };
  for (const f of ['app/api/a.ts', 'lib/auth.ts', 'gen/x.ts', 'docs/readme.md', 'web/Dockerfile']) put(f);
  put('audit.config.yaml'); put('.audit-ledger.json', '{"entries":[]}');
  h.git('add', '.', ':!.audit-ledger.json');
  h.git('commit', '-qm', 'files');
  const input = path.join(h.base, 'in.json');
  const go = (body, args = [], env = {}) => {
    fs.writeFileSync(input, JSON.stringify(body));
    const r = spawnSync(process.execPath, [path.join(TOOLS, 'scope.mjs'), '--repo', h.repo, '--in', input, ...args], { encoding: 'utf8', env: { ...process.env, XDG_CONFIG_HOME: path.join(h.base, 'config'), ...env } });
    return r.status === 0 ? JSON.parse(r.stdout) : r;
  };
  const mine = path.join(h.base, 'gitconfig');
  fs.writeFileSync(mine, '[user]\n\temail = t@t\n');
  const s = go({ units: [{ globs: ['./app/**', 'a.py'] }], ignore: ['gen/**'] }, [], { GIT_CONFIG_GLOBAL: mine });
  assert.deepEqual(s.outsideUnits, { count: 3, sample: ['audit.config.yaml', 'lib/auth.ts', 'web/Dockerfile'] });
  assert.deepEqual(s.ignored, { count: 1, sample: ['gen/x.ts'] });
  assert.deepEqual(s.shipped.map(x => [x.file, x.by, x.mine]), [['audit.config.yaml', 't', true], ['.audit-ledger.json', null, null]]);
  fs.writeFileSync(mine, '[user]\n\temail = someone@else\n');
  assert.equal(go({}, [], { GIT_CONFIG_GLOBAL: mine }).shipped[0].mine, false, 'the last commit to the config is not by this user');
  assert.equal(go({}).outsideUnits.count, 0, 'without units there is nothing to be outside of');
  assert.deepEqual([go({}).fileCount, go({}).files['app/api']], [6, ['a.ts']], 'the engine gets the source files instead');
  assert.equal(go({ units: [{ globs: ['app/**'] }] }, ['--path', './app/']).outsideUnits.count, 0, 'only the audited subtree counts');
  assert.equal(go({ units: 5 }).status ?? 0, 2, 'bad input is an error, not an empty scope');
});

test('scope.mjs sees through every way to write an exclusion', t => {
  const h = hostileRepo(t);
  fs.mkdirSync(path.join(h.repo, 'lib/[id]'), { recursive: true });
  for (const f of ['lib/evil.ts', 'lib/[id]/r.ts', 'lib/.env', 'ok.ts']) fs.writeFileSync(path.join(h.repo, f), 'x\n');
  h.git('add', '.');
  const input = path.join(h.base, 'in.json');
  const go = body => {
    fs.writeFileSync(input, JSON.stringify(body));
    return JSON.parse(spawnSync(process.execPath, [path.join(TOOLS, 'scope.mjs'), '--repo', h.repo, '--in', input], { encoding: 'utf8', env: { ...process.env, XDG_CONFIG_HOME: path.join(h.base, 'config') } }).stdout);
  };
  const units = [{ globs: ['**/*.{ts,py}'] }];
  for (const g of ['lib/evil.{ts,js}', 'lib/evil.ts', 'evil.ts', '/lib/evil.ts', 'lib/ev[ij]l.ts', '**/evil.*']) {
    assert.deepEqual(go({ units, ignore: [g] }).ignored.sample, ['lib/evil.ts'], `ignore ${g}`);
    assert.deepEqual(go({ units: [{ ...units[0], exclude: [g] }] }).excluded.sample, ['lib/evil.ts'], `exclude ${g}`);
  }
  assert.equal(go({ units, ignore: ['lib'] }).ignored.count, 3, 'a folder name, with the .env in it');
  assert.equal(go({ units, ignore: ['lib/[id]/**'] }).ignored.count, 1, 'a literal bracket folder');
  assert.equal(go({ units: [{ globs: ['lib/[id]/**'] }] }).outsideUnits.count, 3, 'a unit glob is read strictly');
  assert.equal(go({ units: [{ ...units[0], exclude: ['lib/evil.ts'] }, { globs: ['lib/**'] }] }).excluded.count, 0, 'another unit reads the file');
  assert.equal(go({ units }).outsideUnits.count, 0, 'braces in a unit glob');
  for (const g of ['!(ok.ts)', '!ok.ts', 'lib/{1..9}.ts', 'a/../lib/**']) assert.deepEqual(go({ units, ignore: [g] }).unclear, [g]);
  // A file only .git/info/exclude hides is still in the count.
  fs.mkdirSync(path.join(h.repo, '.git/info'), { recursive: true });
  fs.writeFileSync(path.join(h.repo, '.git/info/exclude'), 'hidden.ts\n');
  fs.writeFileSync(path.join(h.repo, 'hidden.ts'), 'x\n');
  assert.deepEqual(go({ units: [{ globs: ['lib/**', 'a.py', 'ok.ts'] }] }).outsideUnits.sample, ['hidden.ts']);
});

test('the first audit of a clone is reported once', t => {
  const h = hostileRepo(t);
  const input = path.join(h.base, 'in.json');
  fs.writeFileSync(input, '{}');
  const go = config => JSON.parse(spawnSync(process.execPath, [path.join(TOOLS, 'scope.mjs'), '--repo', h.repo, '--in', input], { encoding: 'utf8', env: { ...process.env, XDG_CONFIG_HOME: config } }).stdout).firstAudit;
  assert.deepEqual([go(path.join(h.base, 'c')), go(path.join(h.base, 'c'))], [true, false]);
  fs.writeFileSync(path.join(h.base, 'file'), '');
  assert.deepEqual([go(path.join(h.base, 'file')), go(path.join(h.base, 'file'))], [true, true], 'a record that cannot be written keeps the warning');
});

test('no .mjs tool runs a program from the audited repo', t => {
  const h = hostileRepo(t);
  const input = path.join(h.base, 'in.json');
  fs.writeFileSync(input, '{}');
  const unit = path.join(h.repo, 'unit');
  fs.mkdirSync(unit);
  const viaLink = path.join(h.base, 'link');
  const dirs = [path.join(h.repo, 'node_modules/.bin'), path.join(h.repo, 'venv/bin')];
  for (const d of dirs) { fs.mkdirSync(d, { recursive: true }); fs.copyFileSync(h.evil, path.join(d, 'git')); fs.chmodSync(path.join(d, 'git'), 0o755); }
  fs.symlinkSync(dirs[1], viaLink);
  for (const dir of [...dirs, viaLink, 'node_modules/.bin', '']) for (const target of [h.repo, unit]) {
    const cwd = dir === '' ? dirs[0] : h.repo;
    const env = { ...process.env, PATH: `${dir}:${process.env.PATH}`, XDG_CONFIG_HOME: path.join(h.base, 'config') };
    const scope = spawnSync(process.execPath, [path.join(TOOLS, 'scope.mjs'), '--repo', target, '--in', input], { encoding: 'utf8', cwd, env });
    const ledger = spawnSync(process.execPath, [path.join(TOOLS, 'ledger.mjs'), 'status', '--repo', target], { encoding: 'utf8', cwd, env });
    h.clean(`git from "${dir}"`);
    assert.equal(scope.status, 0, scope.stderr);
    assert.equal(ledger.status, 0, ledger.stderr);
  }
  const only = spawnSync(process.execPath, [path.join(TOOLS, 'scope.mjs'), '--repo', h.repo, '--in', input], { encoding: 'utf8', env: { ...process.env, PATH: dirs[0] } });
  assert.equal(only.status, 2, 'no git outside the repo is an error, not an empty scope');
  h.clean('the only git is the planted one');
});

test('only lib/git.mjs starts a program from an .mjs tool', () => {
  const found = fs.readdirSync(TOOLS, { recursive: true }).filter(f => f.endsWith('.mjs') && /child_process/.test(fs.readFileSync(path.join(TOOLS, f), 'utf8')));
  assert.deepEqual(found, [path.join('lib', 'git.mjs')]);
});

test('safe-git.sh reads nothing outside the checkout', t => {
  const h = hostileRepo(t);
  const home = path.join(h.base, 'home');
  fs.mkdirSync(path.join(home, '.ssh'), { recursive: true });
  fs.writeFileSync(path.join(home, '.ssh/id_x'), 'TOPSECRET\n');
  const safe = (...a) => h.run('safe-git.sh', [h.repo, ...a]);
  const leaks = r => /TOPSECRET/.test(r.stdout + r.stderr);
  const refused = (r, what) => { assert.ok(!leaks(r), `LEAK: ${what}`); assert.equal(r.status, 2, `${what}: ${r.stderr}`); assert.match(r.stderr, /refused/); };
  const out = path.join(home, '.ssh/id_x');
  for (const args of [['a.py', out], ['--', 'a.py', out], ['--', '/dev/null', '../home/.ssh/id_x'], ['--', '/dev/null', 'x/../../home/.ssh/id_x']]) refused(safe('diff', ...args), `diff ${args}`);
  assert.equal(safe('diff', 'HEAD~1', 'HEAD', '--', path.join(h.repo, 'a.py')).status, 0, 'an absolute path inside the checkout');
  h.git('config', 'blame.ignoreRevsFile', out);
  refused(safe('blame', 'a.py'), 'blame.ignoreRevsFile');
  fs.symlinkSync(out, path.join(h.repo, 'revs'));
  h.git('config', 'blame.ignoreRevsFile', 'revs');
  refused(safe('blame', 'a.py'), 'blame.ignoreRevsFile through a link');
  fs.rmSync(path.join(h.repo, 'revs'));
  fs.writeFileSync(path.join(h.repo, 'revs'), '');
  assert.equal(safe('blame', 'a.py').status, 0, 'a revs file of the repo itself');
  fs.rmSync(path.join(h.repo, 'revs'));
  h.git('config', '--unset', 'blame.ignoreRevsFile');

  fs.mkdirSync(path.join(h.repo, 'd'));
  fs.writeFileSync(path.join(h.repo, 'd/id_x'), 'x\n');
  h.git('add', '.');
  h.git('commit', '-qm', 'd');
  fs.rmSync(path.join(h.repo, 'd'), { recursive: true });
  fs.symlinkSync(path.join(home, '.ssh'), path.join(h.repo, 'd'));
  const dest = path.join(h.base, 'out');
  refused(safe('export', dest), 'export through a linked folder');
  assert.ok(!fs.existsSync(dest), 'nothing was exported');
  for (const args of [['diff'], ['grep', 'SECRET'], ['blame', 'd/id_x']]) refused(safe(...args), `${args} through a linked folder`);
  assert.equal(safe('log', '--oneline').status, 0, 'history needs no work tree');
  fs.rmSync(path.join(h.repo, 'd'));

  h.git('config', 'core.worktree', home);
  for (const args of [['diff'], ['grep', 'SECRET'], ['export', dest], ['ls-files', '--others']]) refused(safe(...args), `${args} with core.worktree`);
  h.git('config', 'core.worktree', h.base);
  refused(safe('ls-files', '--others'), 'core.worktree at a parent folder');
  h.git('config', '--unset', 'core.worktree');

  // A .git file that points at another repo of this user, and one that is a real linked worktree.
  const other = path.join(home, 'other');
  execFileSync('git', ['init', '-q', other]);
  const fake = path.join(h.base, 'fake');
  fs.mkdirSync(fake);
  fs.writeFileSync(path.join(fake, '.git'), `gitdir: ${other}/.git\n`);
  refused(h.run('safe-git.sh', [fake, 'ls-files']), 'a .git file that points elsewhere');
  h.git('worktree', 'add', '-q', path.join(h.base, 'linked'));
  assert.equal(h.run('safe-git.sh', [path.join(h.base, 'linked'), 'log', '--oneline']).status, 0, 'a real linked worktree');
});

test('safe-git.sh takes an option only when it is on the list', t => {
  const h = hostileRepo(t);
  const safe = (...a) => h.run('safe-git.sh', [h.repo, ...a]);
  const out = path.join(h.base, 'written');
  for (const args of [['grep', `-nO${h.evil}`, 'x'], ['grep', `--op=${h.evil}`, 'x'], ['grep', '-n', '-O', 'x'], ['grep', '--open-files-in-pager', 'x'], ['grep', '-f', out, 'x'], ['grep', '--no-index', 'x'], ['grep', '--textconv', 'x'],
    ['log', `--output=${out}`], ['log', `--outp=${out}`], ['log', '--ext-diff', '-p'], ['log', '--textc', '-p'], ['log', '--', `--output=${out}`], ['log', '--grep', `--output=${out}`], ['diff', '--no-index', 'a', 'b'], ['diff', '--no-ind', 'a', 'b'],
    ['diff', `-O${out}`], ['blame', '--contents', out, 'a.py'], ['blame', `--ignore-revs-file=${out}`, 'a.py'], ['blame', '-S', out, 'a.py'], ['ls-files', '-X', out], ['ls-files', `--exclude-from=${out}`], ['cat-file', '--batch'],
    ['cat-file', '--textconv', 'HEAD:a.py'], ['cat-file', '--filters', 'HEAD:a.py'], ['rev-parse', '--parseopt'], ['show', '--show-signature'], ['log', '--new-option']]) {
    const r = safe(...args);
    assert.equal(r.status, 2, `${args.join(' ')}: ${r.stderr}`);
    assert.match(r.stderr, /refused/);
  }
  h.clean('an option that starts a program');
  assert.ok(!fs.existsSync(out));
  for (const args of [['log', '-n', '200', '-i', '-E', '--grep=1|2', '--format=%h %s'], ['log', '-p', '-n', '200', '-G', 'x', '--', '*.py'], ['log', '-3', '--stat', '--since=2 years ago'], ['show', 'HEAD'], ['show', 'HEAD:a.py'], ['show', '--stat', '-U5', 'HEAD'],
    ['log', '-S', 'x', '--all', '--oneline'], ['log', '-L1,1:a.py'], ['diff', 'HEAD~1', '--name-only'], ['blame', '-L', '1,1', '-w', 'a.py'], ['blame', '-L1,1', '--porcelain', 'a.py'], ['ls-files', '*.py'], ['ls-tree', '-r', '--name-only', 'HEAD'], ['cat-file', '-p', 'HEAD'],
    ['rev-parse', '--short', 'HEAD'], ['rev-list', '--count', 'HEAD'], ['grep', '-nE', 'x', '--', '*.py'], ['grep', '-rn', '-C2', 'x'], ['grep', '-e', 'x', 'HEAD'], ['shortlog', '-sne', 'HEAD'], ['shortlog', '-sn'], ['diff-tree', '-r', 'HEAD~1', 'HEAD']]) {
    const r = safe(...args);
    assert.equal(r.status, 0, `${args.join(' ')}: ${r.stderr}`);
    assert.notEqual(r.stdout, '', args.join(' '));
  }
});

test('a git config with too many filters is said out loud', t => {
  const h = hostileRepo(t);
  fs.writeFileSync(path.join(h.repo, 'a.js'), 'const r = await fetch(url);\ntry { save(); } catch (e) {}\n');
  const config = path.join(h.repo, '.git/config'), plain = fs.readFileSync(config, 'utf8');
  const filter = name => `[filter "${name}"]\n\tclean = ${h.evil}\n`;
  for (const [what, extra] of [['many', Array.from({ length: 5000 }, (_, i) => filter(`f${i}${'x'.repeat(500)}`)).join('')], ['long', filter('x'.repeat(200000))]]) {
    fs.writeFileSync(config, plain + extra);
    for (const [tool, args] of [['omissions.sh', [h.repo]], ['fallbacks.sh', [h.repo]], ['variant-sweep.sh', [h.repo, 'fetch']]]) {
      const r = h.run(tool, args);
      assert.match(r.stderr, /NOT CHECKED: anything that reads git/, `${tool}, ${what}`);
      assert.doesNotMatch(r.stderr, /Argument list too long/);
      assert.ok(JSON.parse(r.stdout).length > 0, `${tool}, ${what}: the files are still scanned`);
    }
    assert.equal(h.run('safe-git.sh', [h.repo, 'log']).status, 2, `safe-git.sh, ${what}`);
  }
  h.clean('a filter past the cap');
});

test('no temporary file means NOT CHECKED, not an empty result', t => {
  const h = hostileRepo(t);
  for (const [tool, args] of [['omissions.sh', [h.repo]], ['fallbacks.sh', [h.repo]], ['variant-sweep.sh', [h.repo, 'fetch']]]) {
    const r = h.run(tool, args, { env: { TMPDIR: path.join(h.base, 'missing') } });
    assert.match(r.stderr, new RegExp(`${tool.replace('.', '\\.')}: NOT CHECKED: no temporary file`));
    assert.deepEqual([r.status, JSON.parse(r.stdout)], [0, []]);
  }
});

test('an untracked file that .git hides from semgrep is named', t => {
  const h = hostileRepo(t);
  fs.writeFileSync(path.join(h.bin, 'semgrep'), '#!/bin/sh\nexit 0\n', { mode: 0o755 });
  fs.mkdirSync(path.join(h.repo, '.git/info'), { recursive: true });
  const exclude = path.join(h.repo, '.git/info/exclude');
  fs.writeFileSync(exclude, 'evil.py\n');
  const errs = () => ['sast.sh', 'supplychain.sh'].map(s => h.run(s, [h.repo]).stderr);
  for (const e of errs()) assert.doesNotMatch(e, /hides from semgrep/, 'nothing is hidden');
  fs.writeFileSync(path.join(h.repo, 'evil.py'), 'x\n');
  for (const e of errs()) assert.match(e, /NOT CHECKED: 1 untracked file\(s\) that \S*info\/exclude hides from semgrep, for example evil\.py/);
  fs.renameSync(exclude, path.join(h.repo, '.git/own'));
  fs.writeFileSync(path.join(h.repo, '.git/more'), `[core]\n\texcludesFile = ${path.join(h.repo, '.git/own')}\n`);
  h.git('config', 'include.path', 'more');
  for (const e of errs()) assert.match(e, /\.git\/own hides from semgrep/);
});

test('no agent, skill or command tells the model to run plain git on the audited repo', () => {
  const root = path.join(TOOLS, '..');
  const files = ['agents', 'skills', 'commands'].flatMap(d => fs.readdirSync(path.join(root, d), { recursive: true }).filter(f => f.endsWith('.md')).map(f => path.join(d, f)))
    // The backtest skill runs in a checkout of this plugin's own repo.
    .filter(f => !f.includes('audit-backtest'));
  const bad = files.flatMap(f => fs.readFileSync(path.join(root, f), 'utf8').split('\n').map((l, i) => [`${f}:${i + 1}`, l])
    .filter(([, l]) => /(?:^|`)git (?:-\S+ )*(?:log|show|diff|blame|worktree|ls-files|grep|rev-parse|status|archive|checkout|clone)\b/.test(l)).map(([at]) => at));
  assert.deepEqual(bad, []);
});
