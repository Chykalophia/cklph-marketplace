// config.mjs — what capture.mjs and run_checks.mjs must agree on: a valid config, the address of
// each URL and its screenshot file name. No npm dependencies, so a bad config is reported even
// when the install is broken.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const KEYS = ['site', 'baseUrl', 'urls', 'retries', 'visual', 'expectedStatus', 'alert', 'journeys'];
const isAbsolute = (u) => /^https?:|^file:/.test(u);

/** Reads and checks a config file. Throws on a value that would switch off a check without a word. */
export function loadConfig(file) {
  const c = JSON.parse(fs.readFileSync(file, 'utf8'));
  const bad = [];
  if (!c || typeof c !== 'object' || Array.isArray(c)) throw new Error(`invalid config ${file}: expected a JSON object`);
  // A key that starts with _ is a note. Any other unknown key is a typo that would be ignored.
  for (const k of Object.keys(c)) if (!KEYS.includes(k) && !k.startsWith('_')) bad.push(`unknown key ${JSON.stringify(k)} (known: ${KEYS.join(', ')})`);
  const strings = (v) => Array.isArray(v) && v.every((s) => typeof s === 'string' && s !== '');
  if (!strings(c.urls) || c.urls.length === 0) bad.push('urls must be a non-empty list of strings');
  else if (c.baseUrl != null && typeof c.baseUrl !== 'string') bad.push('baseUrl must be a string');
  // Without a base, "/" is the root folder of this machine.
  else if (!c.baseUrl && !c.urls.every(isAbsolute)) bad.push(`baseUrl must be set, because urls holds ${JSON.stringify(c.urls.find((u) => !isAbsolute(u)))}`);
  const retries = c.retries ?? 3;
  if (!Number.isInteger(retries) || retries < 2) bad.push(`retries must be a whole number of at least 2, because one load cannot tell a flake from a regression (3 is the default), got ${JSON.stringify(c.retries)}`);
  const tol = c.visual?.tolerancePct;
  if (tol != null && !(typeof tol === 'number' && Number.isFinite(tol) && tol >= 0 && tol < 100)) bad.push(`visual.tolerancePct must be a number from 0 to below 100 (1 is the default; to switch the visual check off, set visual.enabled to false), got ${JSON.stringify(tol)}`);
  if (c.visual?.masks != null && !strings(c.visual.masks)) bad.push('visual.masks must be a list of CSS selectors');
  const expected = c.expectedStatus ?? {};
  if (typeof expected !== 'object' || Array.isArray(expected)) bad.push('expectedStatus must map a URL from urls to its HTTP status');
  else for (const [u, s] of Object.entries(expected)) {
    if (!c.urls?.includes?.(u) || !Number.isInteger(s)) bad.push(`expectedStatus: ${JSON.stringify(u)}: ${JSON.stringify(s)} must be a URL from urls and an HTTP status`);
  }
  if (bad.length) throw new Error(`invalid config ${file}: ${bad.join('; ')}`);
  return { ...c, retries, expectedStatus: expected };
}

/** The address to open for one entry of config.urls. */
export function resolveUrl(config, u) {
  if (isAbsolute(u)) return u;
  const base = config.baseUrl || '';
  // Without a slash, "https://site.example" + "pricing" is another host. A base such as "/?p=" takes the entry as is.
  const slash = base && !/[?#]|[\\/]$/.test(base) && !/^[/?#]/.test(u) ? '/' : '';
  const joined = base + slash + u;
  return isAbsolute(joined) ? joined : pathToFileURL(path.resolve(joined)).href;
}

/**
 * A file name for one URL, without its login, query or fragment: those can hold secrets, and an image gets
 * shared on its own. The hash keeps apart URLs that then read the same.
 */
export function slugFor(u) {
  const shown = u.replace(/^([a-z]+:\/\/)[^/?#]*@/i, '$1').replace(/[?#].*$/s, '');
  return `${shown.replace(/[^a-z0-9]+/gi, '_').slice(0, 60) || 'page'}-${crypto.createHash('sha256').update(u).digest('hex').slice(0, 8)}`;
}

/** Why a snapshot is no known-good state (the page failed to load or answered an error), or null. */
export function notGood(config, u, sig) {
  if (sig.error) return `page failed to load (${sig.error})`;
  if (!(sig.status > 0)) return 'no page answered (a folder on this machine opens as a file list)';
  if (Object.hasOwn(config.expectedStatus, u)) {
    const want = config.expectedStatus[u];
    return sig.status === want ? null : `status ${sig.status}, expectedStatus says ${want}`;
  }
  return sig.status >= 400 ? `status ${sig.status} (if that is right for this URL, set it in expectedStatus)` : null;
}
