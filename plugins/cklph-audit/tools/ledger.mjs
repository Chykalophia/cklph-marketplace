#!/usr/bin/env node
// ledger.mjs: the tested-clean ledger, kept next to .audit-baseline.json.
//
//   ledger.mjs snapshot --repo <root> --out <file>
//   ledger.mjs record --repo <root> --result <engine-return.json> --snapshot <file> [--max-bytes N]
//   ledger.mjs status --repo <root> [--lenses a,b] [--globs 'src/**,app/**'] [--json]
//   ledger.mjs plan   --repo <root> --lenses a,b
//
// The baseline says which findings were accepted. The ledger says what was reviewed and found clean:
// one entry per (lens, file) with the file's git blob hash, the commit and the date. A file is
// covered for a lens while its current content hashes to the recorded blob; any edit uncovers it.
// `snapshot` runs before the audit and notes the commit and the hash of every file as the reviewers
// will read it. `record` needs it: a file edited while the audit ran was not reviewed in its new form,
// so only files that still match the snapshot are recorded.
// `record` reads the `ledger` block of the engine's return value: clean files are upserted and files
// with a surviving finding are removed. `status` reports covered, changed and untested files.
// `plan` prints the covered files per lens as JSON, the engine's `coveredClean` argument.
//
// Size is capped: when .audit-ledger.json would exceed --max-bytes (default 1 MB), its oldest
// entries move to .audit-ledger.1.json, which is held to the same cap by dropping its oldest.
// A ledger that exists but cannot be read stops the command (exit 2): writing over it would erase it.
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

export const LEDGER = '.audit-ledger.json';
export const ROTATED = '.audit-ledger.1.json';
export const DEFAULT_MAX_BYTES = 1024 * 1024;
const MIN_MAX_BYTES = 1024;

const key = e => `${e.lens}::${e.file}`;
const norm = f => String(f ?? '').replace(/^\.\//, '');
const empty = () => ({ version: 1, entries: [] });

/** Serialized form, one entry per line so a diff of the committed file stays readable. */
export function serialize(ledger) {
  const lines = ledger.entries.map(e => `    ${JSON.stringify(e)}`);
  return `{\n  "version": ${ledger.version ?? 1},\n  "entries": [${lines.length ? `\n${lines.join(',\n')}\n  ` : ''}]\n}\n`;
}

/** Apply one engine run: drop entries for files that are not clean, upsert the clean ones. */
export function applyRun(ledger, run, { commit, date, blobOf }) {
  const byKey = new Map((ledger?.entries ?? []).map(e => [key(e), e]));
  for (const d of run?.dirty ?? []) byKey.delete(key({ lens: d.lens, file: norm(d.file) }));
  for (const t of run?.tested ?? []) {
    if (t.toolFailed) continue;
    for (const raw of t.clean ?? []) {
      const file = norm(raw);
      const blob = blobOf(file);
      if (!blob) continue;
      byKey.delete(key({ lens: t.lens, file }));
      byKey.set(key({ lens: t.lens, file }), { lens: t.lens, file, unit: t.unit, blob, commit, date });
    }
  }
  return { version: 1, entries: [...byKey.values()] };
}

/** Cap both files at maxBytes. Oldest entries (by date, then position) leave first. */
export function rotate(active, rotated, maxBytes = DEFAULT_MAX_BYTES) {
  const order = es => es.map((e, i) => ({ e, i })).sort((a, b) => String(a.e.date).localeCompare(String(b.e.date)) || a.i - b.i).map(x => x.e);
  // serialize() is a fixed frame plus one `    <json>` line per entry, joined by ",\n"
  const lineBytes = e => Buffer.byteLength(`    ${JSON.stringify(e)}`) + 2;
  const trimOldest = es => {
    let size = Buffer.byteLength(serialize({ version: 1, entries: es }));
    let drop = 0;
    while (drop < es.length && size > maxBytes) size -= lineBytes(es[drop++]);
    let rest = es.slice(drop);
    while (rest.length && Buffer.byteLength(serialize({ version: 1, entries: rest })) > maxBytes) rest = rest.slice(1);
    return { kept: rest, dropped: es.slice(0, es.length - rest.length) };
  };
  const { kept, dropped } = trimOldest(order(active.entries));
  const keptKeys = new Set(kept.map(key));
  const droppedKeys = new Set(dropped.map(key));
  const older = (rotated?.entries ?? []).filter(e => !keptKeys.has(key(e)) && !droppedKeys.has(key(e)));
  const { kept: old } = trimOldest(order([...older, ...dropped]));
  return {
    active: { version: 1, entries: active.entries.filter(e => keptKeys.has(key(e))) },
    rotated: { version: 1, entries: old },
  };
}

/** Per lens: covered (blob unchanged), changed (edited or deleted since), untested (never clean). */
export function status(ledger, current, lenses) {
  const cur = new Map(current.map(c => [norm(c.file), c.blob]));
  const lensList = lenses?.length ? lenses : [...new Set(ledger.entries.map(e => e.lens))].sort();
  const out = {};
  for (const lens of lensList) {
    const entries = ledger.entries.filter(e => e.lens === lens);
    const seen = new Set(entries.map(e => e.file));
    const covered = [];
    const changed = [];
    for (const e of entries) (cur.get(e.file) === e.blob ? covered : changed).push(e.file);
    out[lens] = {
      covered: covered.sort(),
      changed: changed.sort(),
      untested: [...cur.keys()].filter(f => !seen.has(f)).sort(),
      lastClean: entries.reduce((m, e) => (String(e.date) > m ? String(e.date) : m), ''),
    };
  }
  return out;
}

/** The engine's coveredClean argument: per lens, the files still covered. */
export function plan(ledger, current, lenses) {
  return Object.fromEntries(Object.entries(status(ledger, current, lenses)).map(([l, s]) => [l, s.covered]));
}

/** A repo glob as an anchored RegExp: `**` crosses folders, `*` and `?` do not. */
export function globRe(glob) {
  let re = '';
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i];
    if (c === '*' && glob[i + 1] === '*') { re += glob[i + 2] === '/' ? '(?:.*/)?' : '.*'; i += glob[i + 2] === '/' ? 2 : 1; }
    else if (c === '*') re += '[^/]*';
    else if (c === '?') re += '[^/]';
    else re += c.replace(/[.+^${}()|[\]\\]/g, '\\$&');
  }
  return new RegExp(`^${re}$`);
}

// .git/config in the audited repo can name programs for each of these, and a missing object would be
// fetched through a command it names.
const SAFE = ['core.fsmonitor=false', 'core.hooksPath=/dev/null', 'log.showSignature=false', 'gpg.program=false'].flatMap(c => ['-c', c]);

/** Read-only git on the audited repo. Throws when git fails. */
export function git(repo, args, input) {
  const env = { ...process.env, GIT_ALLOW_PROTOCOL: 'none', GIT_NO_LAZY_FETCH: '1', GIT_OPTIONAL_LOCKS: '0' };
  const r = spawnSync('git', [...SAFE, '-C', repo, ...args], { encoding: 'utf8', env, input, maxBuffer: 256 * 1024 * 1024 });
  if (r.status !== 0) throw new Error(`git ${args[0]} failed: ${(r.stderr || '').trim()}`);
  return r.stdout;
}

/** Blob hashes of the working-tree content of `files` (missing files map to null). */
export function hashFiles(repo, files) {
  // --stdin-paths reads one path per line, so a name with a line break cannot be hashed.
  const present = files.filter(f => !/[\r\n]/.test(f) && fs.existsSync(path.join(repo, f)) && fs.statSync(path.join(repo, f)).isFile());
  const out = new Map(files.map(f => [f, null]));
  if (!present.length) return out;
  const hashes = git(repo, ['hash-object', '--no-filters', '--stdin-paths'], `${present.join('\n')}\n`).trim().split('\n');
  present.forEach((f, i) => out.set(f, hashes[i] || null));
  return out;
}

/** Files in the git index, limited to `globs` when given. */
export function trackedFiles(repo, globs) {
  const files = git(repo, ['ls-files', '-z']).split('\0').filter(Boolean);
  const res = (globs ?? []).map(globRe);
  return res.length ? files.filter(f => res.some(r => r.test(f))) : files;
}

function readJson(file, what) {
  let text;
  try { text = fs.readFileSync(file, 'utf8'); } catch (e) { throw new Error(`cannot read ${what} ${file}: ${e.message}`); }
  try { return JSON.parse(text); } catch (e) { throw new Error(`${what} ${file} is not valid JSON: ${e.message}`); }
}

function readLedger(file) {
  if (!fs.existsSync(file)) return empty();
  const l = readJson(file, 'ledger');
  if (!Array.isArray(l?.entries) || l.entries.some(e => typeof e?.lens !== 'string' || typeof e?.file !== 'string')) {
    throw new Error(`ledger ${file} has no valid entries list. Restore it from git, or delete it to start over`);
  }
  return l;
}

// Through a temp file and a rename: a crash halfway must not leave a truncated ledger.
function writeLedger(file, ledger) {
  const tmp = `${file}.${process.pid}.tmp`;
  try { fs.writeFileSync(tmp, serialize(ledger)); fs.renameSync(tmp, file); } finally { fs.rmSync(tmp, { force: true }); }
}

function opts(argv) {
  const o = { lenses: [], globs: [], json: false, maxBytes: DEFAULT_MAX_BYTES };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--repo') o.repo = path.resolve(argv[++i]);
    else if (a === '--result') o.result = path.resolve(argv[++i]);
    else if (a === '--snapshot') o.snapshot = path.resolve(argv[++i]);
    else if (a === '--out') o.out = path.resolve(argv[++i]);
    else if (a === '--lenses') o.lenses = argv[++i].split(',').map(s => s.trim()).filter(Boolean);
    else if (a === '--globs') o.globs = argv[++i].split(',').map(s => s.trim()).filter(Boolean);
    else if (a === '--max-bytes') o.maxBytes = Number(argv[++i]);
    else if (a === '--json') o.json = true;
    else throw new Error(`unknown argument ${a}`);
  }
  if (!o.repo) throw new Error('--repo is required');
  if (!Number.isSafeInteger(o.maxBytes) || o.maxBytes < MIN_MAX_BYTES) throw new Error(`--max-bytes must be a whole number of at least ${MIN_MAX_BYTES}`);
  return o;
}

function main([cmd, ...argv]) {
  const o = opts(argv);
  const ledgerPath = path.join(o.repo, LEDGER);
  const rotatedPath = path.join(o.repo, ROTATED);

  if (cmd === 'snapshot') {
    if (!o.out) throw new Error('snapshot needs --out <file>');
    const files = [...new Set(git(o.repo, ['ls-files', '-z', '--cached', '--others', '--exclude-standard']).split('\0').filter(Boolean))];
    const snap = { version: 1, commit: git(o.repo, ['rev-parse', 'HEAD']).trim(), files: Object.fromEntries([...hashFiles(o.repo, files)].filter(([, b]) => b)) };
    fs.writeFileSync(o.out, JSON.stringify(snap));
    process.stdout.write(`ledger: snapshot of ${Object.keys(snap.files).length} file(s) at ${snap.commit.slice(0, 12)}\n`);
    return 0;
  }

  const ledger = readLedger(ledgerPath);

  if (cmd === 'record') {
    if (!o.result) throw new Error('record needs --result <engine-return.json>');
    if (!o.snapshot) throw new Error('record needs --snapshot <file>, written by `snapshot` before the audit started. Without it, a file edited during the audit would be recorded as reviewed');
    const result = readJson(o.result, 'engine result');
    const snap = readJson(o.snapshot, 'snapshot');
    if (!snap?.commit || !snap.files || typeof snap.files !== 'object') throw new Error(`snapshot ${o.snapshot} has no commit and files`);
    const run = result?.ledger ?? result;
    if (!run || !Array.isArray(run.tested)) throw new Error('--result must be the engine return value (with a `ledger` block)');
    const files = [...new Set(run.tested.flatMap(t => (t.clean ?? []).map(norm)))];
    const blobs = hashFiles(o.repo, files);
    const reviewed = f => Object.hasOwn(snap.files, f) && snap.files[f] === blobs.get(f);
    const moved = files.filter(f => !reviewed(f));
    const next = applyRun(ledger, run, { commit: snap.commit, date: new Date().toISOString(), blobOf: f => (reviewed(f) ? blobs.get(f) : null) });
    const { active, rotated } = rotate(next, readLedger(rotatedPath), o.maxBytes);
    // The rotated file first: a crash between the two leaves an entry in both, never in neither.
    if (rotated.entries.length || fs.existsSync(rotatedPath)) writeLedger(rotatedPath, rotated);
    writeLedger(ledgerPath, active);
    const clean = run.tested.reduce((n, t) => n + (t.toolFailed ? 0 : (t.clean ?? []).filter(f => reviewed(norm(f))).length), 0);
    if (moved.length) {
      process.stdout.write(`ledger: ${moved.length} file(s) NOT recorded, changed or missing since the snapshot: ${moved.slice(0, 10).join(', ')}${moved.length > 10 ? `, +${moved.length - 10} more` : ''}\n`);
    }
    process.stdout.write(`ledger: ${clean} clean (lens, file) pair(s) recorded, ${(run.dirty ?? []).length} cleared; ` +
      `${active.entries.length} entr(ies) in ${LEDGER}${rotated.entries.length ? `, ${rotated.entries.length} in ${ROTATED}` : ''}\n`);
    return 0;
  }

  const tracked = trackedFiles(o.repo, o.globs);
  const blobs = hashFiles(o.repo, [...new Set([...tracked, ...ledger.entries.map(e => e.file)])]);
  const current = tracked.map(f => ({ file: f, blob: blobs.get(f) }));
  if (cmd === 'plan') {
    process.stdout.write(`${JSON.stringify(plan(ledger, current, o.lenses))}\n`);
    return 0;
  }
  if (cmd === 'status') {
    const s = status(ledger, current, o.lenses);
    if (o.json) { process.stdout.write(`${JSON.stringify(s, null, 2)}\n`); return 0; }
    if (!Object.keys(s).length) process.stdout.write(`ledger: nothing recorded yet in ${LEDGER}\n`);
    for (const [lens, x] of Object.entries(s)) {
      const sample = xs => (xs.length ? `: ${xs.slice(0, 10).join(', ')}${xs.length > 10 ? `, +${xs.length - 10} more` : ''}` : '');
      process.stdout.write(`${lens}: ${x.covered.length} covered, ${x.changed.length} changed since clean${sample(x.changed)}, ` +
        `${x.untested.length} never reviewed clean${sample(x.untested)}${x.lastClean ? ` (last clean ${x.lastClean.slice(0, 10)})` : ''}\n`);
    }
    return 0;
  }
  throw new Error('usage: ledger.mjs snapshot|record|status|plan --repo <root> ...');
}

const self = fileURLToPath(import.meta.url);
if (process.argv[1] && fs.existsSync(process.argv[1]) && fs.realpathSync(process.argv[1]) === fs.realpathSync(self)) {
  try { process.exitCode = main(process.argv.slice(2)); } catch (e) { process.stderr.write(`ledger.mjs: ${e.message}\n`); process.exitCode = 2; }
}
