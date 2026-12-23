// config.mjs — what capture.mjs and run_checks.mjs must agree on: a valid config, the address of
// each URL and its screenshot file name. No npm dependencies, so a bad config is reported even
// when the install is broken.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

/** Reads and checks a config file. Throws on a value that would switch off a check without a word. */
export function loadConfig(file) {
  const c = JSON.parse(fs.readFileSync(file, 'utf8'));
  const bad = [];
  if (!c || typeof c !== 'object' || Array.isArray(c)) throw new Error(`invalid config ${file}: expected a JSON object`);
  const strings = (v) => Array.isArray(v) && v.every((s) => typeof s === 'string' && s !== '');
  if (!strings(c.urls) || c.urls.length === 0) bad.push('urls must be a non-empty list of strings');
  const retries = c.retries ?? 3;
  if (!Number.isInteger(retries) || retries < 1) bad.push(`retries must be a whole number of at least 1, got ${JSON.stringify(c.retries)}`);
  const tol = c.visual?.tolerancePct;
  if (tol != null && !(typeof tol === 'number' && Number.isFinite(tol) && tol >= 0)) bad.push(`visual.tolerancePct must be a number of at least 0, got ${JSON.stringify(tol)}`);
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
  if (/^https?:|^file:/.test(u)) return u;
  const joined = (config.baseUrl || '') + u;
  return /^https?:|^file:/.test(joined) ? joined : pathToFileURL(path.resolve(joined)).href;
}

/** A file name for one URL. The hash keeps apart URLs that differ only in punctuation or after 60 characters. */
export function slugFor(u) {
  return `${u.replace(/[^a-z0-9]+/gi, '_').slice(0, 60)}-${crypto.createHash('sha256').update(u).digest('hex').slice(0, 8)}`;
}

/** Why a snapshot is no known-good state (the page failed to load or answered an error), or null. */
export function notGood(config, u, sig) {
  if (sig.error) return `page failed to load (${sig.error})`;
  const want = config.expectedStatus[u];
  if (want !== undefined) return sig.status === want ? null : `status ${sig.status}, expectedStatus says ${want}`;
  return sig.status >= 400 ? `status ${sig.status} (if that is right for this URL, set it in expectedStatus)` : null;
}
