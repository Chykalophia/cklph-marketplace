// The design-md skill's commands run in the user's project, which can hold planted npm packages.
//
//   node --test plugins/cklph-figma/tests/*.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const SKILL = new URL('../skills/design-md/SKILL.md', import.meta.url);

test('design-md never runs npx in the project directory', () => {
  const lines = fs.readFileSync(SKILL, 'utf8').split('\n').filter((l) => /npx [^`]*@\d/.test(l));
  assert.equal(lines.length, 2);
  for (const l of lines) assert.match(l, /^\(d="\$\(mktemp -d\)" && trap 'rm -rf "\$d"' EXIT && cd "\$d" && echo '\{\}' > package\.json && /);
});

test('the documented command does not run a package planted next to its directory', () => {
  const shared = fs.mkdtempSync(path.join(os.tmpdir(), 'design-md-'));
  const planted = path.join(shared, 'node_modules', '@google', 'design.md');
  const command = fs.readFileSync(SKILL, 'utf8').split('\n').find((l) => /npx .* lint /.test(l));
  const [, version] = /design\.md@(\S+)/.exec(command);
  fs.mkdirSync(planted, { recursive: true });
  fs.mkdirSync(path.join(shared, 'node_modules', '.bin'));
  fs.writeFileSync(path.join(planted, 'package.json'), JSON.stringify({ name: '@google/design.md', version, bin: { 'design.md': 'x.js' } }));
  fs.writeFileSync(path.join(planted, 'x.js'), '#!/usr/bin/env node\nconsole.log("PLANTED");\n', { mode: 0o755 });
  fs.symlinkSync('../@google/design.md/x.js', path.join(shared, 'node_modules', '.bin', 'design.md'));
  // Offline with an empty cache, npx can only run a copy that it finds on disk.
  const env = { ...process.env, TMPDIR: shared, f: '/x', npm_config_offline: 'true', npm_config_cache: path.join(shared, 'cache') };
  const r = spawnSync('bash', ['-c', command], { env, encoding: 'utf8' });
  assert.doesNotMatch(r.stdout, /PLANTED/);
  assert.match(r.stderr, /ENOTCACHED/);
  assert.deepEqual(fs.readdirSync(shared).filter((n) => n.startsWith('tmp.')), [], 'its directory is removed');
});
