#!/usr/bin/env node
// scope.mjs: what the audited repo's own files leave out of an audit. The engine's `scope` argument.
//
//   scope.mjs --repo <root> --in <file.json> [--path <subtree>]
//
// <file.json> is { "units": [globs of every unit], "ignore": [ignore globs] } from audit.config.yaml.
// Leave "units" out when the engine infers them. Globs go in a file, not on the command line, because
// they are the repo's text and could hold shell syntax.
// Prints { outsideUnits, ignored: { count, sample }, shipped: [{ file, by, commit, mine }] } as JSON.
// Only source, template and infrastructure files are counted. `shipped` lists the audit files that sit
// in the repo; `mine` says whether the last commit to one has this user's global git email.
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { git, globRe, trackedFiles } from './ledger.mjs';

const SOURCE = /(?:\.(?:[cm]?[jt]sx?|py|go|rb|java|kt|kts|php|cs|rs|c|cc|cpp|h|hpp|m|swift|scala|ex|exs|sh|bash|ps1|sql|vue|svelte|astro|html|liquid|ya?ml|tf|hcl)|(?:^|\/)Dockerfile[^/]*)$/i;
const SAMPLE = 10;

function shipped(repo) {
  const mail = spawnSync('git', ['config', '--global', 'user.email'], { encoding: 'utf8' }).stdout?.trim();
  return ['audit.config.yaml', '.audit-baseline.json', '.audit-ledger.json'].filter(f => fs.existsSync(path.join(repo, f))).map(file => {
    const [email, by, commit] = git(repo, ['log', '-1', '--format=%ae%x00%an%x00%h', '--', file]).trim().split('\0');
    return commit ? { file, by, commit, mine: Boolean(mail) && email === mail } : { file, by: null, commit: null, mine: null };
  });
}

try {
  const argv = process.argv.slice(2);
  const opt = name => { const i = argv.indexOf(name); return i < 0 ? undefined : argv[i + 1]; };
  const repo = opt('--repo'), input = opt('--in');
  if (!repo || !input) throw new Error('usage: scope.mjs --repo <root> --in <file.json> [--path <subtree>]');
  const { units, ignore } = JSON.parse(fs.readFileSync(input, 'utf8'));
  const under = (opt('--path') ?? '').replace(/^(?:\.\/)+/, '').replace(/^\.$/, '').replace(/\/+$/, '');
  const matcher = globs => { const res = (globs ?? []).map(g => globRe(String(g).replace(/^\.\//, ''))); return f => res.some(r => r.test(f)); };
  const isIgnored = matcher(ignore), inUnit = matcher(units);
  const files = trackedFiles(repo).filter(f => SOURCE.test(f) && (!under || f === under || f.startsWith(`${under}/`)));
  const group = xs => ({ count: xs.length, sample: xs.slice(0, SAMPLE) });
  process.stdout.write(`${JSON.stringify({
    outsideUnits: group(units?.length ? files.filter(f => !isIgnored(f) && !inUnit(f)) : []),
    ignored: group(files.filter(isIgnored)),
    shipped: shipped(repo),
  })}\n`);
} catch (e) {
  process.stderr.write(`scope.mjs: ${e.message}. Scope NOT counted: run the audit without the scope argument.\n`);
  process.exit(2);
}
