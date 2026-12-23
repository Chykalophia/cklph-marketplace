#!/usr/bin/env node
// scope.mjs: what the audited repo's own files leave out of an audit. The engine's `scope` argument.
//
//   scope.mjs --repo <root> --in <file.json> [--path <subtree>]
//
// <file.json> is { "units": [{ "globs": [...], "exclude": [...] }], "ignore": [...] }, copied from
// units.list and ignore in audit.config.yaml. Leave "units" out when the engine infers them. Globs go in
// a file, not on the command line, because they are the repo's text and could hold shell syntax.
//
// Prints JSON:
//   read            how many globs, excludes and ignore globs were read; the engine compares it with the config
//   outsideUnits    source files that no unit claims (only when units were given)
//   excluded        files that a unit's own `exclude` drops and no other unit reads
//   ignored         files that an ignore glob drops, except the globs in TEMPLATE_IGNORE
//   ignoredByTemplate  files that only the plugin's own template globs drop
//   unclear         globs with no single reading, so what they hide is not known
//   files, fileCount  without units: the source files by folder, for the engine to compare with the
//                   inferred units. files is null above MAX_FILES
//   shipped         the audit files in the repo and who last changed them. mine: the commit carries this
//                   user's global git email. Anyone can write that email, so it is a claim and no proof
//   firstAudit      true when this user has not run this tool on this clone before
// Each file group is { count, sample }.
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { git, userEmail } from './lib/git.mjs';
import { globRe, isUnclear, wideRes } from './lib/globs.mjs';
import { projectId } from './lib/redact.mjs';

/** The ignore globs of templates/audit.config.example.yaml, word for word. A test compares them. */
export const TEMPLATE_IGNORE = ['**/__tests__/**', '**/*.generated.ts', 'types/database.ts'];
export const MAX_FILES = 1000;

const SOURCE = /(?:\.(?:[cm]?[jt]sx?|py|pyw|go|rb|erb|java|jsp|kt|kts|groovy|gradle|php|cs|cshtml|razor|fs|vb|rs|c|cc|cpp|h|hpp|m|mm|swift|scala|clj|dart|lua|pl|pm|r|ex|exs|erl|sol|sh|bash|zsh|ps1|bat|cmd|sql|prisma|graphql|gql|proto|vue|svelte|astro|html?|ejs|hbs|twig|liquid|jinja2?|j2|ya?ml|tf|hcl)|(?:^|\/)(?:Dockerfile[^/]*|Jenkinsfile|Makefile|Procfile|Rakefile|Gemfile))$/i;
// An exclusion can also hide a config file, a key or the prose some lenses read. No unit is expected to
// claim those.
const SENSITIVE = /(?:\.(?:json|toml|ini|cfg|conf|properties|xml|pem|key|p12|pfx|mdx?|mdc)|(?:^|\/)\.env[^/]*|(?:^|\/)\.[a-z]+rc)$/i;
const SAMPLE = 10;

const asList = (v, what) => {
  if (v == null) return [];
  if (!Array.isArray(v) || v.some(x => typeof x !== 'string')) throw new Error(`${what} must be a list of globs`);
  return v;
};

function shipped(repo) {
  const mail = userEmail(repo);
  return ['audit.config.yaml', '.audit-baseline.json', '.audit-ledger.json'].filter(f => fs.existsSync(path.join(repo, f))).map(file => {
    const [email, by, commit] = git(repo, ['log', '-1', '--format=%ae%x00%an%x00%h', '--', file]).trim().split('\0');
    return commit ? { file, by, commit, mine: Boolean(mail) && email === mail } : { file, by: null, commit: null, mine: null };
  });
}

// Kept in the user's own config folder, where the repo cannot write it.
function isFirstAudit(repo) {
  const dir = path.join(process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config'), 'cklph-audit', 'audited');
  try {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    fs.writeFileSync(path.join(dir, crypto.createHash('sha256').update(projectId(repo)).digest('hex').slice(0, 32)), '', { flag: 'wx' });
    return true;
  } catch (e) { return e.code !== 'EEXIST'; }
}

function main(argv) {
  const opt = name => { const i = argv.indexOf(name); return i < 0 ? undefined : argv[i + 1]; };
  const repo = opt('--repo'), input = opt('--in');
  if (!repo || !input) throw new Error('usage: scope.mjs --repo <root> --in <file.json> [--path <subtree>]');
  const given = JSON.parse(fs.readFileSync(input, 'utf8'));
  const ignore = asList(given.ignore, 'ignore');
  if (given.units != null && !Array.isArray(given.units)) throw new Error('units must be a list');
  const units = (given.units ?? []).map(u => ({ globs: asList(u?.globs, 'units[].globs'), exclude: asList(u?.exclude, 'units[].exclude') }));

  const any = res => f => res.some(r => r.test(f));
  const byTemplate = any(TEMPLATE_IGNORE.filter(g => ignore.includes(g)).map(globRe));
  const added = ignore.filter(g => !TEMPLATE_IGNORE.includes(g));
  const byRepo = any(added.flatMap(wideRes));
  const readers = units.map(u => ({ has: any(u.globs.map(globRe)), drops: any(u.exclude.flatMap(wideRes)) }));

  const under = (opt('--path') ?? '').replace(/^(?:\.\/)+/, '').replace(/^\.$/, '').replace(/\/+$/, '');
  // .git/info/exclude is not consulted: a repo handed over as a folder could hide files with it.
  const list = (...flags) => git(repo, ['ls-files', '-z', ...flags]).split('\0').filter(Boolean);
  const untracked = list('--others', '--exclude-per-directory=.gitignore').filter(f => !/(?:^|\/)node_modules\//.test(f));
  const all = [...new Set([...list('--cached'), ...untracked])].filter(f => (!under || f === under || f.startsWith(`${under}/`)));
  const group = xs => ({ count: xs.length, sample: xs.slice(0, SAMPLE) });
  const out = { outside: [], excluded: [], ignored: [], template: [], left: [] };
  for (const f of all) {
    const source = SOURCE.test(f);
    if (!source && !SENSITIVE.test(f)) continue;
    if (byTemplate(f)) { if (source) out.template.push(f); continue; }
    if (byRepo(f)) { out.ignored.push(f); continue; }
    const claims = readers.filter(u => u.has(f));
    if (claims.length && claims.every(u => u.drops(f))) out.excluded.push(f);
    else if (source && !claims.length) (units.length ? out.outside : out.left).push(f);
  }
  const files = {};
  for (const f of out.left) (files[path.posix.dirname(f)] ??= []).push(path.posix.basename(f));
  return {
    read: { globs: units.flatMap(u => u.globs).length, excludes: units.flatMap(u => u.exclude).length, ignore: ignore.length },
    outsideUnits: group(out.outside), excluded: group(out.excluded), ignored: group(out.ignored), ignoredByTemplate: group(out.template),
    unclear: [...new Set([...added, ...units.flatMap(u => u.exclude)].filter(isUnclear))].slice(0, SAMPLE),
    ...(units.length ? {} : { fileCount: out.left.length, files: out.left.length > MAX_FILES ? null : files }),
    shipped: shipped(repo),
    firstAudit: isFirstAudit(repo),
  };
}

if (process.argv[1] && fs.existsSync(process.argv[1]) && fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url))) {
  try { process.stdout.write(`${JSON.stringify(main(process.argv.slice(2)))}\n`); } catch (e) {
    process.stderr.write(`scope.mjs: ${e.message}. Scope NOT counted: run the audit without the scope argument, and its result will be partial at best.\n`);
    process.exit(2);
  }
}
