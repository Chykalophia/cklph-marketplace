#!/usr/bin/env node
// redact.mjs: the one secret filter for the wrappers in tools/ and for the engine.
//
//   redact.mjs filter <repo> [max]   stdin to stdout: JSON (a document or one per line) or plain text,
//                                    with secrets replaced; quoted-code fields are cut to max characters
//   redact.mjs key <repo>            prints this project's redaction key, the engine's `redactKey` argument
//
// A secret becomes [REDACTED:xxxxxxxx], a short keyed hash. Two different secrets stay two different
// findings, and without the key nobody can test a guess against the tag. The key is made on first use
// from a random file only this user can read ($XDG_CONFIG_HOME/cklph-audit/redact.key) and the project's path.
// Best effort: it knows common credential shapes, not every secret. Read a report before you share it.
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// BEGIN SHARED REDACTION: workflows/audit.workflow.js holds the same lines, because a workflow script
// cannot import. A test compares the two.
const sipHash24 = (keyHex, bytes) => {
  const mask = (1n << 64n) - 1n
  const word = (b, at) => { let w = 0n; for (let i = 7; i >= 0; i--) w = (w << 8n) | BigInt(b[at + i] ?? 0); return w }
  const rotl = (x, n) => ((x << n) | (x >> (64n - n))) & mask
  const key = Array.from({ length: 16 }, (_, i) => parseInt(keyHex.slice(i * 2, i * 2 + 2), 16))
  const k0 = word(key, 0), k1 = word(key, 8)
  let v0 = k0 ^ 0x736f6d6570736575n, v1 = k1 ^ 0x646f72616e646f6dn, v2 = k0 ^ 0x6c7967656e657261n, v3 = k1 ^ 0x7465646279746573n
  const round = () => {
    v0 = (v0 + v1) & mask; v1 = rotl(v1, 13n) ^ v0; v0 = rotl(v0, 32n)
    v2 = (v2 + v3) & mask; v3 = rotl(v3, 16n) ^ v2
    v0 = (v0 + v3) & mask; v3 = rotl(v3, 21n) ^ v0
    v2 = (v2 + v1) & mask; v1 = rotl(v1, 17n) ^ v2; v2 = rotl(v2, 32n)
  }
  const whole = bytes.length - (bytes.length % 8)
  for (let at = 0; at < whole; at += 8) { const m = word(bytes, at); v3 ^= m; round(); round(); v0 ^= m }
  const last = word(bytes.slice(whole), 0) | (BigInt(bytes.length & 255) << 56n)
  v3 ^= last; round(); round(); v0 ^= last
  v2 ^= 255n; round(); round(); round(); round()
  return (v0 ^ v1 ^ v2 ^ v3).toString(16).padStart(16, '0')
}
// loose also matches lower-cased text, the form in which a baseline stores a fingerprint.
const makeRedactor = (keyHex, loose = false) => {
  const keyed = /^[0-9a-f]{32}$/.test(keyHex ?? '')
  const tag = secret => {
    if (!keyed) return '[REDACTED]'
    const bytes = []
    for (const unit of secret.replace(/\s+/g, ' ').trim().toLowerCase().split('')) bytes.push(unit.charCodeAt(0) & 255, unit.charCodeAt(0) >> 8)
    return `[REDACTED:${sipHash24(keyHex, bytes).slice(-8)}]`
  }
  const re = (source, flags = 'g') => new RegExp(source, loose && !flags.includes('i') ? `${flags}i` : flags)
  const done = String.raw`(?!\[REDACTED(?::[0-9a-f]{8})?\])`
  const name = '(?:passw(?:or)?d|passphrase|secret|token|api[_-]?key|access[_-]?key|private[_-]?key|credential)'
  const shapes = re([
    String.raw`\b(?:AKIA|ASIA)[0-9A-Z]{16}\b`, String.raw`\bgh[pousr]_[A-Za-z0-9]{20,}`, String.raw`\bgithub_pat_\w{20,}`, String.raw`\bglpat-[\w-]{16,}`,
    String.raw`\bnpm_[A-Za-z0-9]{30,}`, String.raw`\b(?:sk|rk|pk)_(?:live|test)_\w{10,}`, String.raw`\bsk-[\w-]{20,}`, String.raw`\bwhsec_[\w+/=]{16,}`,
    String.raw`\bsb_secret_\w{10,}`, String.raw`\bxox[abeoprs]-[\w-]{10,}`, String.raw`\bAIza[\w-]{30,}`, String.raw`\beyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]*`,
    String.raw`\bGOCSPX-[\w-]{16,}`, String.raw`\bSG\.[\w-]{16,}\.[\w-]{16,}`,
    String.raw`-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)`,
  ].join('|'))
  const afterPrefix = [
    re(String.raw`(\bhooks\.slack\.com/(?:services|workflows|triggers)/)([\w/-]{8,})`),
    re(String.raw`(\b(?:AccountKey|SharedAccessKey|SharedAccessSignature)=)${done}([^\s;"'\x60]{8,})`),
    re(String.raw`(://[^\s:/@"'\x60]*:)${done}([^\s@/"'\x60\${}]+)(?=@)`),
    re(String.raw`(\bBearer\s+)([\w.~+/=-]{16,})`, 'gi'),
    re(String.raw`(\bAuthorization\\?["']?\s*[:=,]\s*\\?["'\x60]?Basic\s+)([\w+/=-]{6,})`, 'gi'),
  ]
  const quoted = re(String.raw`(${name}[\w-]{0,40}\\?["']?\]?\s*[:=]\s*)(\\?["'\x60])${done}((?:(?!\2)(?:\\.|[^\\\r\n])){6,})(?=\2|$)`, 'gi')
  const envLine = re(String.raw`(\b[A-Z0-9_]{0,60}(?:PASSWORD|SECRET|TOKEN|API_KEY|ACCESS_KEY|PRIVATE_KEY)[A-Z0-9_]{0,60}=)(?!process\.|import\.|os\.)${done}([^\s"'\x60\${}()<>;,]{8,})`)
  const bare = re(String.raw`(${name}[\w-]{0,40}\s*[:=]\s*)${done}([^\s"'\x60\${}()<>;,\[\]\\]{8,})`, 'gi')
  // Unquoted text after "token:" is often code, a path or prose. A secret there has letters and digits.
  const plain = v => !/\d/.test(v) || !/[a-z]/i.test(v) || /^https?:/i.test(v) || /^[a-z_]\w*(?:\.[a-z_]\w*)+$/i.test(v) || /\.[a-z]{1,5}(?::\d+)*$/i.test(v)
  return text => {
    let t = text.replace(shapes, tag)
    for (const p of afterPrefix) t = t.replace(p, (_, before, secret) => before + tag(secret))
    // A template such as `Bearer ${token}` names a variable and holds no secret of its own.
    t = t.replace(quoted, (all, before, quote, secret) => quote.endsWith('`') && secret.includes('${') ? all : before + quote + tag(secret))
    t = t.replace(envLine, (_, before, secret) => before + tag(secret))
    return t.replace(bare, (all, before, secret) => plain(secret) ? all : before + tag(secret))
  }
}
const mapStrings = (fn, v) => typeof v === 'string' ? fn(v)
  : Array.isArray(v) ? v.map(x => mapStrings(fn, x))
  : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, mapStrings(fn, x)]))
  : v
// END SHARED REDACTION

export { sipHash24, makeRedactor, mapStrings };

const CODE_FIELDS = new Set(['snippet', 'excerpt', 'signal', 'evidence', 'fragment', 'stdout']);

/** A string that is the same for every checkout path and git worktree of one local clone. */
export function projectId(start) {
  let dir;
  try { dir = fs.realpathSync(start); } catch { dir = path.resolve(start); }
  for (let d = dir; ; d = path.dirname(d)) {
    const dotGit = path.join(d, '.git');
    try {
      if (fs.statSync(dotGit).isDirectory()) return fs.realpathSync(dotGit);
      const gitDir = path.resolve(d, fs.readFileSync(dotGit, 'utf8').replace(/^gitdir:\s*/, '').trim());
      let common = gitDir;
      try { common = path.resolve(gitDir, fs.readFileSync(path.join(gitDir, 'commondir'), 'utf8').trim()); } catch { /* a submodule has none */ }
      return fs.realpathSync(common);
    } catch { /* no readable .git here */ }
    if (path.dirname(d) === d) return dir;
  }
}

/** This project's redaction key as 32 hex digits. Throws when the user's key file cannot be read or made. */
export function projectKey(repo) {
  const file = path.join(process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config'), 'cklph-audit', 'redact.key');
  const read = () => {
    const master = fs.readFileSync(file, 'utf8').trim();
    if (!/^[0-9a-f]{64}$/.test(master)) throw new Error(`${file} does not hold a redaction key; delete it to get a new one`);
    return master;
  };
  let master;
  try { master = read(); } catch (e) {
    if (e.code !== 'ENOENT') throw e;
    fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
    // Written aside and linked into place: of two first runs at once, one wins and both read a whole key.
    const tmp = `${file}.${process.pid}.${crypto.randomBytes(4).toString('hex')}`;
    fs.writeFileSync(tmp, `${crypto.randomBytes(32).toString('hex')}\n`, { mode: 0o600, flag: 'wx' });
    try { fs.linkSync(tmp, file); } catch (err) { if (err.code !== 'EEXIST') throw err; } finally { fs.rmSync(tmp, { force: true }); }
    master = read();
  }
  return crypto.createHmac('sha256', Buffer.from(master, 'hex')).update(projectId(repo)).digest('hex').slice(0, 32);
}

function filter(input, repo, max) {
  const probe = makeRedactor(null);
  let redactor;
  // The key is only read, or made, once there is something to hide.
  const redact = s => {
    if (probe(s) === s) return s;
    if (!redactor) {
      let key = null;
      try { key = projectKey(repo); } catch (e) { process.stderr.write(`redact.mjs: no redaction key (${e.message}), so different secrets all print as [REDACTED].\n`); }
      redactor = makeRedactor(key);
    }
    return redactor(s);
  };
  const cut = v => Array.isArray(v) ? v.map(cut)
    : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, CODE_FIELDS.has(k) && typeof x === 'string' ? x.slice(0, max) : cut(x)]))
    : v;
  const json = s => JSON.stringify(cut(mapStrings(redact, JSON.parse(s))));
  try { return `${json(input)}\n`; } catch { /* not one JSON document */ }
  // Plain text goes through whole, so a private key that spans lines is seen.
  const isJson = l => { try { return typeof JSON.parse(l) === 'object'; } catch { return false; } };
  const lines = input.replace(/\n$/, '').split('\n');
  if (!lines.some(isJson)) return redact(input);
  return `${lines.map(l => (isJson(l) ? json(l) : redact(l))).join('\n')}\n`;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [cmd, repo = '.', max] = process.argv.slice(2);
  try {
    if (cmd === 'filter') {
      const input = fs.readFileSync(0, 'utf8');
      if (input) process.stdout.write(filter(input, repo, Number(max) || Infinity));
    } else if (cmd === 'key') process.stdout.write(`${projectKey(repo)}\n`);
    else { process.stderr.write('usage: redact.mjs filter <repo> [max] | redact.mjs key <repo>\n'); process.exit(2); }
  } catch (e) {
    process.stderr.write(`redact.mjs: ${e.message}. Nothing was printed, so these findings were NOT collected.\n`);
    process.exit(1);
  }
}
