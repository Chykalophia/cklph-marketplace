// git.mjs: how every .mjs tool starts a program. The audited repo is untrusted, so the program is looked
// up outside its checkout, and git is told to ignore the programs that .git/config names. The .sh tools
// follow the same rule through untrusted-target.sh.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

const real = p => { try { return fs.realpathSync(p); } catch { return null; } };
const within = (dir, p) => p === dir || p.startsWith(dir.endsWith(path.sep) ? dir : dir + path.sep);

// The outermost checkout around `repo`: a submodule or a unit has a .git of its own. A home directory
// kept in git is not part of the checkout.
function checkoutOf(repo) {
  const start = real(repo) ?? path.resolve(repo);
  const home = real(os.homedir());
  let top = start;
  for (let d = start; d !== path.dirname(d) && d !== home; d = path.dirname(d)) if (fs.existsSync(path.join(d, '.git'))) top = d;
  return { start, top };
}

/** The PATH entries that are absolute and outside the checkout around `repo`. */
export function safePath(repo, PATH = process.env.PATH ?? '') {
  const { start, top } = checkoutOf(repo);
  return PATH.split(path.delimiter).filter(entry => {
    const dir = path.isAbsolute(entry) ? real(entry) : null;
    if (!dir || within(top, dir)) return false;
    const bin = `${path.sep}node_modules${path.sep}.bin`;
    return !(dir.endsWith(bin) && within(dir.slice(0, -bin.length) || path.sep, start));
  });
}

/** Absolute path of `name` on the safe PATH. Throws when there is none. */
export function findProgram(name, repo) {
  const { top } = checkoutOf(repo);
  for (const dir of safePath(repo)) {
    const file = path.join(dir, name);
    const target = real(file);
    if (!target || within(top, target)) continue;
    try { fs.accessSync(file, fs.constants.X_OK); if (fs.statSync(target).isFile()) return file; } catch { /* not a program */ }
  }
  throw new Error(`${name} is not installed outside the audited repo`);
}

const SAFE = ['core.fsmonitor=false', 'core.hooksPath=/dev/null', 'log.showSignature=false', 'gpg.program=false'].flatMap(c => ['-c', c]);

function start(repo, args, input) {
  // A missing object would be fetched through a command that .git/config names.
  const env = { ...process.env, PATH: safePath(repo).join(path.delimiter), GIT_ALLOW_PROTOCOL: 'none', GIT_NO_LAZY_FETCH: '1', GIT_OPTIONAL_LOCKS: '0' };
  return spawnSync(findProgram('git', repo), [...SAFE, '-C', repo, ...args], { encoding: 'utf8', env, input, maxBuffer: 256 * 1024 * 1024 });
}

/** Read-only git on the audited repo. Throws when git fails. */
export function git(repo, args, input) {
  const r = start(repo, args, input);
  if (r.status !== 0) throw new Error(`git ${args[0]} failed: ${(r.stderr || '').trim()}`);
  return r.stdout;
}

/** The email in this user's own git settings, or '' when there is none. */
export function userEmail(repo) {
  return start(repo, ['config', '--global', 'user.email']).stdout?.trim() ?? '';
}
