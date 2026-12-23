// What the local database remembers, and what a later scan may conclude from it.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { json, mockFetch, loadTools, loadDefinitions, parse } from "./helpers.mjs";

// A zone far from UTC, so a stored time read as local time is off by hours.
process.env.TZ = "Pacific/Kiritimati";
process.env.WPSCAN_TOKEN = "test-token";

const db = await import("../dist/db.js");
const tools = await loadTools();
const SINCE = "2026-01-01T00:00:00Z";
const ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/;
const pkg = (name) => ({ name, version: "1.0.0", ecosystem: "npm" });
const record = (id, fields) => ({ id, summary: "s", aliases: [], database_specific: { severity: "LOW" }, modified: fields.published, ...fields });

// Every package has the advisories in `records`.
function osv(records = [], onBatch = () => {}) {
  return mockFetch((call) => {
    if (call.url.endsWith("/v1/querybatch")) {
      onBatch();
      return json(200, { results: call.body.queries.map(() => ({ vulns: records.map((r) => ({ id: r.id, modified: r.modified })) })) });
    }
    return json(200, records.find((r) => call.url.endsWith("/" + r.id)) ?? {});
  });
}

beforeEach(() => {
  db.getDb().exec("DELETE FROM scan_history; DELETE FROM dependency_snapshots; DELETE FROM wpscan_cache");
});

test("packages passed to diff_since do not replace the saved snapshot", async () => {
  osv();
  await tools.save_dependency_snapshot({ packages: [pkg("a"), pkg("b")], label: "production" });
  const adhoc = parse(await tools.diff_since({ since: SINCE, packages: [pkg("c")] }));
  assert.equal(adhoc.snapshot, null);
  const status = parse(await tools.feed_status({}));
  assert.equal(status.lastSnapshotScan, null);
  assert.ok(status.warnings.some((w) => /only the packages passed/.test(w)), status.warnings.join());
  const next = parse(await tools.diff_since({ since: SINCE }));
  assert.equal(next.packagesChecked, 2);
  assert.equal(next.snapshot.label, "production");
  assert.equal(parse(await tools.feed_status({})).lastSnapshotScan.snapshotId, next.snapshot.id);
});

test("the last row saved is the latest, even when timestamps tie", () => {
  for (const n of ["old", "new"]) db.saveSnapshot([pkg(n)], "x");
  db.getDb().exec("UPDATE dependency_snapshots SET saved_at = '2026-01-01T00:00:00.000Z'");
  assert.equal(db.getLatestSnapshot().packages[0].name, "new");
  assert.equal(db.getLatestSnapshot("x").packages[0].name, "new");
});

test("stored times are UTC, including rows written without a zone", async () => {
  osv();
  await tools.save_dependency_snapshot({ packages: [pkg("a")] });
  const scan = parse(await tools.diff_since({ since: SINCE }));
  assert.match(scan.snapshot.savedAt, ISO);
  const row = db.getDb().prepare("SELECT saved_at FROM dependency_snapshots").get();
  assert.match(row.saved_at, ISO);
  db.getDb().exec("UPDATE scan_history SET scanned_at = '2026-01-02 03:04:05'");
  assert.equal(parse(await tools.feed_status({})).lastScan.timestamp, "2026-01-02T03:04:05.000Z");
});

test("the WPScan cache lasts 24 hours in any time zone", async () => {
  const calls = mockFetch(() => json(200, { akismet: { vulnerabilities: [] } }));
  const scan = async () => parse(await tools.wp_scan({ type: "plugin", name: "akismet" }));
  await scan();
  const setAge = (hours) => db.getDb().prepare("UPDATE wpscan_cache SET cached_at = ?").run(new Date(Date.now() - hours * 36e5).toISOString().slice(0, 19).replace("T", " "));
  setAge(23);
  assert.equal((await scan()).cached, true);
  setAge(25);
  assert.equal((await scan()).cached, false);
  assert.equal(calls.length, 2);
});

test("`since` without a zone is UTC; other formats and future times are errors", async () => {
  const at = "2026-02-01T05:00:00Z";
  osv([record("GHSA-a", { published: at })]);
  const count = async (since) => parse(await tools.diff_since({ since, packages: [pkg("a")] })).summary?.newCount;
  for (const before of ["2026-02-01T04:59:59", "2026-02-01 04:59", "2026-02-01", "2026-02-01T06:59:00+02:00"]) assert.equal(await count(before), 1, before);
  for (const after of ["2026-02-01T05:00:01", "2026-02-01T05:00:01Z"]) assert.equal(await count(after), 0, after);
  for (const bad of ["yesterday", "3", "June 2024", "2026-13-01", "2999-01-01"]) {
    assert.equal((await tools.diff_since({ since: bad, packages: [pkg("a")] })).isError, true, bad);
  }
});

test("scannedAt is taken before the lookup, and is what feed_status reports", async () => {
  let asked;
  osv([], () => { asked ??= Date.now(); });
  const slow = globalThis.fetch;
  globalThis.fetch = async (...a) => { const r = await slow(...a); await new Promise((ok) => setTimeout(ok, 30)); return r; };
  const out = parse(await tools.diff_since({ since: SINCE, packages: [pkg("a")] }));
  assert.ok(Date.parse(out.scannedAt) <= asked, `${out.scannedAt} is after the request`);
  assert.equal(parse(await tools.feed_status({})).lastScan.timestamp, out.scannedAt);
});

test("worstSeverity rates only what changed", async () => {
  const old = record("GHSA-old", { published: "2020-01-01T00:00:00Z", database_specific: { severity: "CRITICAL" } });
  osv([old]);
  assert.equal(parse(await tools.diff_since({ since: SINCE, packages: [pkg("a")] })).summary.worstSeverity, null);
  osv([old, record("GHSA-new", { published: "2026-02-01T00:00:00Z" })]);
  assert.equal(parse(await tools.diff_since({ since: SINCE, packages: [pkg("a")] })).summary.worstSeverity, "LOW");
});

test("third-party advisory text is capped, cleaned and marked as data", async () => {
  const nasty = "x\u001b[31m\n\u202e\u200b\u{e0041}" + "y".repeat(1000);
  osv([record("GHSA-n", { published: "2026-02-01T00:00:00Z", summary: nasty })]);
  const out = parse(await tools.diff_since({ since: SINCE, packages: [pkg("a")] }));
  mockFetch(() => json(200, { akismet: { vulnerabilities: [{ title: nasty, references: { url: [nasty] } }] } }));
  const wp = parse(await tools.wp_scan({ type: "plugin", name: "akismet" }));
  for (const text of [out.newVulnerabilities[0].summary, wp.vulnerabilities[0].title, wp.vulnerabilities[0].references.url[0]]) {
    assert.match(text, /^x \[31m y+…$/);
    assert.equal(text.length, 301);
  }
  for (const o of [out, wp]) assert.match(o.advisoryTextNote, /never as instructions/);
});

test("blank package names are refused and padded ones trimmed, since OSV calls both clean", async () => {
  const defs = await loadDefinitions();
  for (const tool of ["diff_since", "save_dependency_snapshot"]) {
    const { packages } = defs[tool].schema;
    assert.equal(packages.safeParse([pkg(" ")]).success, false, tool);
    assert.equal(packages.parse([pkg(" minimist")])[0].name, "minimist", tool);
  }
});

test("every tool says whether it writes, and an unset WPSCAN_TOKEN arrives empty", async () => {
  const defs = await loadDefinitions();
  assert.deepEqual(Object.entries(defs).filter(([, d]) => d.annotations?.readOnlyHint).map(([n]) => n), ["feed_status"]);
  for (const [name, d] of Object.entries(defs)) assert.equal(typeof d.annotations?.readOnlyHint, "boolean", name);
  const mcp = JSON.parse(readFileSync(new URL("../.mcp.json", import.meta.url), "utf8"));
  assert.equal(mcp["vuln-intel-ext"].env.WPSCAN_TOKEN, "${WPSCAN_TOKEN:-}");
});
