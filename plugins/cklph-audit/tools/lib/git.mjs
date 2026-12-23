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
  // An entry that passes through the checkout is the repo's choice, even when a link there leads out.
  const through = p => p !== path.dirname(p) && (real(p) === top || through(path.dirname(p)));
  return PATH.split(path.delimiter).filter(entry => {
    const dir = path.isAbsolute(entry) ? real(entry) : null;
    if (!dir || within(top, dir) || through(path.resolve(entry))) return false;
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

// These send git to another repository, whatever folder it is started in.
const ROUTING = ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_COMMON_DIR', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY', 'GIT_ALTERNATE_OBJECT_DIRECTORIES', 'GIT_NAMESPACE'];

function start(repo, args, input) {
  // A missing object would be fetched through a command that .git/config names.
  const env = { ...process.env, PATH: safePath(repo).join(path.delimiter), GIT_ALLOW_PROTOCOL: 'none', GIT_NO_LAZY_FETCH: '1', GIT_OPTIONAL_LOCKS: '0' };
  for (const name of ROUTING) delete env[name];
  return spawnSync(findProgram('git', repo), [...SAFE, '-C', repo, ...args], { encoding: 'utf8', env, input, maxBuffer: 256 * 1024 * 1024 });
}

// Why git would read a repository or a work tree other than the checkout around `repo`, or null. The same
// rule as git_leads_away in untrusted-target.sh.
function leadsAway(repo) {
  const ask = flag => { const r = start(repo, ['rev-parse', flag]); return r.status === 0 ? r.stdout.replace(/\n$/, '') : null; };
  const gitDir = ask('--absolute-git-dir');
  if (!gitDir) return null;
  const { start: from, top: outer } = checkoutOf(repo);
  let top = from;
  while (!fs.existsSync(path.join(top, '.git'))) {
    if (top === path.dirname(top)) return `${repo} is not in a git checkout`;
    top = path.dirname(top);
  }
  if (real(ask('--show-toplevel') ?? '') !== top) return `the repo's git config puts the work tree somewhere other than ${top}`;
  const dir = real(gitDir);
  // A home directory kept in git holds the target without being part of the checkout.
  const inside = within(outer, top) ? outer : top;
  if (dir && within(inside, dir)) {
    const common = real(path.resolve(from, ask('--git-common-dir') ?? ''));
    return common && within(inside, common) ? null : `the git directory borrows from ${common}, outside the checkout`;
  }
  // A linked worktree lives elsewhere, and its git directory names this checkout in return.
  let back = null;
  try { back = path.resolve(dir, fs.readFileSync(path.join(dir, 'gitdir'), 'utf8').trim()); } catch { /* not a linked worktree */ }
  return back && path.join(real(path.dirname(back)) ?? '', path.basename(back)) === path.join(top, '.git') ? null : `${top}/.git points at ${dir}, outside the checkout`;
}
const checked = new Map();

/** Read-only git on the audited repo. Throws when git fails, or would read outside the checkout. */
export function git(repo, args, input) {
  if (!checked.has(repo)) checked.set(repo, leadsAway(repo));
  if (checked.get(repo)) throw new Error(`git ${args[0]} was not run: ${checked.get(repo)}`);
  const r = start(repo, args, input);
  if (r.status !== 0) throw new Error(`git ${args[0]} failed: ${(r.stderr || '').trim()}`);
  return r.stdout;
}

/** The email in this user's own git settings, or '' when there is none. */
export function userEmail(repo) {
  return start(repo, ['config', '--global', 'user.email']).stdout?.trim() ?? '';
}
