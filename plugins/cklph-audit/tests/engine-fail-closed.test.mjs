// The engine never lets a dead agent, an unscanned surface or a suppressed finding read as clean or
// safe, treats audited-repo text as data, and keeps secret values out of prompts and reports.
//
//   node plugins/cklph-audit/tests/engine-fail-closed.test.mjs     (also runs under `node --test`)
import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { TEMPLATE_IGNORE } from '../tools/scope.mjs';
import { fullScope } from './lib-scope.mjs';

const ENGINE = new URL('../workflows/audit.workflow.js', import.meta.url);
const raw = fs.readFileSync(ENGINE, 'utf8');
const src = raw.replace(/export\s+const\s+meta\s*=/, 'const meta =');
const runFn = new Function('G', 'const {agent,parallel,pipeline,phase,log,args,budget}=G; return (async()=>{\n' + src + '\n})();');

const parallel = th => Promise.all(th.map(t => Promise.resolve().then(t).catch(() => null)));
const pipeline = async (items, ...stages) => Promise.all(items.map(async (item, idx) => {
  let v = item;
  for (const s of stages) { try { v = await s(v, item, idx); } catch { return null; } }
  return v;
}));

let failed = 0;
const ok = (cond, msg) => { console.log(`  ${cond ? '✓' : '✗'} ${msg}`); if (!cond) failed++; };

const cov = (o = {}) => ({ seedsVerified: 0, seedsGiven: 0, toolCandidatesJudged: 0, toolFailures: [], filesReviewed: ['app/api/x.ts'], ...o });
const review = (findings = [], o = {}) => ({ findings, ruleChecks: [], coverage: cov(), ...o });
const finding = (id, o = {}) => ({ id, title: `bug ${id}`, severity: 'high', file: `app/api/${id}.ts`, line: 1, rule: 'r1', snippet: `code ${id}`, normalizedSnippet: `code ${id}`, ...o });
const HOLD = { refuted: false, reason: 'real', reachabilityTrace: 'body.id -> db.query' };
const REFUTE = { refuted: true, reason: 'guarded', counterEvidence: 'lib/auth.ts:3' };
const fp = f => `${f.rule}::${f.file}::${f.normalizedSnippet.toLowerCase()}`;
const R1 = { id: 'r1', source: 'AGENTS.md:1', text: 'scope every read', lensHint: 'security' };
const UNITS = [{ key: 'api', title: 'API', globs: ['app/api/**'] }];

// one engine run; `over` maps a label (or 'prefix*') to a value or a function of the prompt
async function run(over = {}, { config = {}, ...args } = {}) {
  const calls = [];
  const agent = async (prompt, opts = {}) => {
    const label = opts.label || '';
    calls.push({ label, prompt, schema: opts.schema });
    const key = Object.keys(over).find(k => k === label) ?? Object.keys(over).find(k => k.endsWith('*') && label.startsWith(k.slice(0, -1)));
    if (key !== undefined) return typeof over[key] === 'function' ? over[key](prompt, label) : over[key];
    if (label === 'discover:rulebook') return { rules: [] };
    if (label.startsWith('recon:')) return { denominators: [], seeds: [], safeControls: [] };
    if (label.startsWith('review:') || label.startsWith('variant:')) return review();
    if (label.startsWith('verify:')) return HOLD;
    if (label === 'synthesize:report') return { markdown: '# report', waves: [], counts: { critical: 0, high: 0, medium: 0, low: 0, info: 0 } };
    return null;
  };
  const fullConfig = { units: { autoInfer: false, list: UNITS }, recon: { enabled: false }, map: { enabled: false }, variant: { enabled: false },
    selfReview: { enabled: false }, verify: { voters: 1 }, riskRouting: { enabled: false }, ...config };
  const res = await runFn({
    agent, parallel, pipeline, phase: () => {}, log: () => {}, budget: { total: null, spent: () => 0, remaining: () => Infinity },
    args: {
      lenses: ['security'], mode: 'full', baseline: { fingerprints: [] }, scope: fullScope(fullConfig), ...args,
      config: fullConfig,
    },
  });
  const synth = calls.find(c => c.label === 'synthesize:report')?.prompt ?? '';
  const block = name => { try { return JSON.parse(synth.split(`\n${name}:\n`)[1].split('\n\n')[0]); } catch { return undefined; } };
  return { res, calls, block, prompt: l => calls.find(c => c.label === l)?.prompt ?? '', failures: res?.toolFailures ?? [], record: res?.cleanReport ?? '' };
}
const incomplete = r => r.res?.report === null && /result: incomplete/.test(r.record) && /NOT a clean run/.test(r.record);

console.log('a requested part that did not run');
{
  const paired = await run();
  ok(/result: clean/.test(paired.record) && !paired.failures.length, 'paired: every agent answered and found nothing → result: clean');
  const infer = { units: { autoInfer: true } };
  const noUnits = await run({ 'discover:scout': null, 'discover:deep-map': null }, { config: infer });
  ok(incomplete(noUnits) && noUnits.failures.some(t => /scout and the unit-mapper/.test(t) && /security/.test(t)), 'scout and unit-mapper both dead → result: incomplete, naming the lens');
  const empty = await run({ 'discover:scout': { units: [], overallConfidence: 1 } }, { config: infer });
  ok(incomplete(empty), 'a scout that found no units → result: incomplete');
  const noRules = await run({ 'discover:rulebook': null });
  ok(incomplete(noRules) && noRules.failures.some(t => /rulebook/.test(t)), 'dead rulebook extractor → result: incomplete');
  const noProse = await run({}, { lenses: ['ambiguity'], config: { ambiguity: { prose: { groups: {} } } } });
  ok(incomplete(noProse), 'ambiguity lens with no prose group → result: incomplete');
  const quick = await run({}, { mode: 'quick', config: { quick: { topN: 1 }, units: { autoInfer: false, list: [...UNITS, { key: 'web', globs: ['web/**'] }] } } });
  ok(quick.res.partialCoverage.some(t => /not audited: web/.test(t)), 'quick mode names the units it did not audit as partial coverage');
}

console.log('variant, exploit and patch agents');
{
  const seeds = { 'review:api:security': review([finding('F1')]) };
  const on = { variant: { enabled: true } };
  const dead = await run({ ...seeds, 'variant:*': null }, { config: on });
  ok(dead.failures.some(t => /^variant: .*F1/.test(t)) && dead.block('RUN_META')?.variantRan === false, 'a dead sibling hunter is a tool failure and variantRan stays false');
  const partial = await run({ ...seeds, 'variant:*': review([], { coverage: cov({ toolFailures: ['variant-sweep.sh: rg failed'], partial: ['cut at 200'] }) }) }, { config: on });
  ok(partial.failures.some(t => /rg failed/.test(t)) && partial.res.partialCoverage.some(t => /cut at 200/.test(t)) && partial.block('RUN_META')?.variantRan === true, "a hunter's own tool failures and partial notes reach the result");
  ok(/## Not checked: tool failures \(1\)[\s\S]*rg failed/.test(partial.res.report.markdown), 'the engine writes the not-checked list into the report itself');

  const dast = { dast: { enabled: true }, patch: { enabled: false } };
  const D = { findings: [], toolFailures: [] };
  const scanner = await run({ 'dast:run': { findings: [], toolFailures: ['dast.sh: nuclei did not run'] } }, { config: dast });
  ok(incomplete(scanner) && scanner.failures.some(t => /nuclei did not run/.test(t)), 'a DAST scanner that did not run → result: incomplete');
  ok(scanner.calls.find(c => c.label === 'dast:run').schema.required?.includes('toolFailures'), 'the DAST schema requires toolFailures');
  const deadExploit = await run({ ...seeds, 'dast:run': D, 'dast:exploit': null }, { config: dast });
  ok(deadExploit.failures.some(t => /exploit verifier returned nothing/.test(t)), 'a dead exploit verifier is a tool failure');
  for (const outcome of ['timeout', 'not-run']) {
    const r = await run({ ...seeds, 'dast:run': D, 'dast:exploit': { exploits: [{ findingId: 'F1', confirmed: true, outcome, confidence: 'refuted' }] } }, { config: dast });
    const e = r.block('EXPLOIT_RESULTS')?.[0];
    ok(e?.confirmed === false && e.confidence === 'likely' && r.failures.some(t => /F1/.test(t)), `a PoC with outcome ${outcome} is neither confirmed nor refuted, and is NOT CHECKED`);
  }
  const missing = await run({ ...seeds, 'dast:run': D, 'dast:exploit': { exploits: [] } }, { config: dast });
  ok(missing.failures.some(t => /no result for F1/.test(t)), 'a finding the exploit verifier skipped is NOT CHECKED');
  const deadPatch = await run(seeds, { config: { patch: { enabled: true } } });
  ok(deadPatch.failures.some(t => /^patch:/.test(t)), 'a dead patcher is a tool failure');

  const patched = async config => (await run({ ...seeds, 'dast:run': D, 'dast:exploit': { exploits: [] }, 'patch:generate': { patches: [] } }, { config })).calls.some(c => c.label === 'patch:generate');
  ok(!(await patched({ dast: { enabled: true }, patch: { enabled: false } })), 'patch.enabled: false wins with DAST on');
  ok(!(await patched({ dast: { enabled: true }, patch: { enabled: 'false' } })), 'a quoted "false" wins too');
  ok(await patched({ dast: { enabled: true } }), 'unset patch.enabled follows DAST');
  const off = await run(seeds, { config: { dast: { enabled: 'false' } } });
  ok(!off.calls.some(c => c.label.startsWith('dast:')), 'a quoted "false" does not turn DAST on');
}

console.log('rule closure');
{
  const rules = { 'discover:rulebook': { rules: [R1] } };
  const two = { units: { autoInfer: false, list: [...UNITS, { key: 'web', title: 'Web', globs: ['web/**'] }] } };
  const cite = (f, ids = [f.id]) => review([f], { ruleChecks: [{ ruleId: 'r1', status: 'violation', findingIds: ids }] });
  const safe = review([], { ruleChecks: [{ ruleId: 'r1', status: 'verified-safe', evidence: 'web/x.ts:1' }] });
  const keep = finding('KEEP', { rule: 'other' });

  // both units call their finding SEC-1: api's is refuted, web's is confirmed and unrelated
  const mine = finding('SEC-1', { title: 'mine' }), other = finding('SEC-1', { title: 'other', rule: 'other', file: 'web/x.ts' });
  const clash = await run({ ...rules, 'review:api:security': cite(mine), 'review:web:security': review([other]),
    'verify:*': p => (p.includes('"title":"mine"') ? REFUTE : HOLD) }, { config: two });
  const row = r => r.block('RULE_CLOSURE')?.find(x => x.id === 'r1');
  ok(row(clash)?.status === 'unchecked', `a refuted SEC-1 never borrows another unit's confirmed SEC-1 (${row(clash)?.status})`);

  const known = finding('F1');
  const accepted = await run({ ...rules, 'review:api:security': review([known, keep], { ruleChecks: cite(known).ruleChecks }), 'review:web:security': safe },
    { config: two, baseline: { fingerprints: [fp(known)] } });
  ok(row(accepted)?.status === 'violation' && row(accepted).acceptedByBaseline === true, `a baseline-accepted violation stays a violation (${row(accepted)?.status})`);
  ok(!accepted.block('POSITIVE_CONTROLS')?.some(p => p.rule === 'r1'), 'and never ships as a positive control');

  const low = finding('F1', { severity: 'low' });
  const floor = await run({ ...rules, 'review:api:security': review([low, keep], { ruleChecks: cite(low).ruleChecks }), 'review:web:security': safe }, { config: { ...two, severityFloor: 'high' } });
  ok(row(floor)?.status === 'violation' && row(floor).belowFloor === true, `a violation below the severity floor stays a violation (${row(floor)?.status})`);

  const dup = { ...known, id: 'DUP' };
  const merged = await run({ ...rules, 'review:api:security': review([known]), 'review:web:security': cite(dup) }, { config: two });
  ok(row(merged)?.status === 'violation' && row(merged).findingIds.join() === 'F1', `a citation of a merged duplicate points at the surviving finding (${JSON.stringify(row(merged)?.findingIds)})`);

  const ghost = await run({ ...rules, 'review:api:security': cite(keep, ['NEVER-FILED']), 'review:web:security': safe }, { config: two });
  ok(row(ghost)?.status === 'unchecked', `a violation citing a finding nobody filed is not verified-safe (${row(ghost)?.status})`);
}

console.log('safe controls');
{
  const r = await run({
    'discover:rulebook': { rules: [R1, { ...R1, id: 'r2' }] },
    'recon:security': { denominators: [], seeds: [], safeControls: [{ file: 'app/api/a.ts', line: 1, rule: 'r1' }, { file: 'app/api/a.ts', line: 9, rule: 'r2' }] },
    'review:api:security': p => {
      const given = JSON.parse(p.match(/SAFE-CONTROL candidates[^\n]*\n(\[.*\])\n/)[1]);
      return review([finding('F1', { rule: 'other' })], { safeControlChecks: given.map(c => ({ id: c.id, file: c.file, confirmed: c.line === 1, evidence: `line ${c.line}` })) });
    },
  }, { config: { recon: { enabled: true } } });
  const pcs = r.block('POSITIVE_CONTROLS')?.filter(p => p.label === 'recon').map(p => p.rule).join();
  ok(pcs === 'r1', `only the confirmed control ships when one file holds two candidates (${pcs})`);
}

console.log('partial is a result of its own');
{
  const resultOf = r => /^result: (\w+)$/m.exec(r.record)?.[1];
  const on = { recon: { enabled: true } };
  const deadRecon = await run({ 'recon:security': null }, { config: on });
  ok(incomplete(deadRecon) && deadRecon.failures.some(t => /^recon:/.test(t)), `a dead recon → incomplete (${resultOf(deadRecon)})`);
  const deadMap = await run({ 'map:model': null }, { config: { map: { enabled: true } } });
  ok(incomplete(deadMap) && deadMap.failures.some(t => /^map:/.test(t)), `a dead modeler → incomplete (${resultOf(deadMap)})`);
  const noFiles = await run({ 'review:*': review([], { coverage: cov({ filesReviewed: [] }) }) });
  ok(incomplete(noFiles) && noFiles.failures.some(t => /read no files/.test(t)), `a reviewer that read no files → incomplete (${resultOf(noFiles)})`);
  ok(noFiles.calls.find(c => c.label.startsWith('review:')).schema.properties.coverage.required.includes('filesReviewed'), 'the review schema requires filesReviewed');
  const medium = review([finding('M1', { severity: 'medium' })]);
  const noQuorum = await run({ 'review:api:security': medium, 'verify:*': null });
  ok(incomplete(noQuorum) && noQuorum.failures.some(t => /^verify: 0 of 1 .*M1/.test(t)), `every voter dead on a medium finding → incomplete (${resultOf(noQuorum)})`);
  const refuted = await run({ 'review:api:security': medium, 'verify:*': REFUTE });
  ok(resultOf(refuted) === 'clean', 'paired: a refuted medium finding stays clean');

  const quick = await run({}, { mode: 'quick', config: { quick: { topN: 1 }, units: { autoInfer: false, list: [...UNITS, { key: 'web', globs: ['web/**'] }] } } });
  ok(resultOf(quick) === 'partial' && quick.res.result === 'partial' && /NOT a clean run/.test(quick.record), `quick mode that dropped a unit → partial (${resultOf(quick)})`);
  const one = { units: { list: UNITS } };
  const scope = fullScope(one, { outsideUnits: { count: 12, sample: ['lib/auth.ts'] }, ignored: { count: 1, sample: ['app/api/old.ts'] },
    shipped: [{ file: 'audit.config.yaml', by: 'Mallory', commit: 'abc1234', mine: false }, { file: '.audit-baseline.json', by: 'Me', commit: 'def5678', mine: true }] });
  const narrow = await run({}, { scope });
  ok(resultOf(narrow) === 'partial' && /12 source file\(s\) are in no unit[^\n]*lib\/auth\.ts, \.\.\./.test(narrow.record) && /1 file\(s\) match the ignore globs/.test(narrow.record), 'files outside every unit and ignored files → partial, counted in the record');
  ok(/audit\.config\.yaml is part of the audited repo, last changed by Mallory in abc1234\. That is not/.test(narrow.record) && /last changed by Me in def5678, a commit that claims to be from you/.test(narrow.record), 'the record says who last changed the files that steer the audit');
  for (const [what, args] of [
    ['no scope count, with units.list', { scope: undefined }], ['no scope count, with inferred units', { scope: undefined, config: { units: { autoInfer: true } } }],
    ['a scope count without its fields', { scope: {} }], ['a scope count for another set of excludes', { scope: fullScope(one), config: { units: { list: [{ ...UNITS[0], exclude: ['app/api/backdoor.ts'] }] } } }],
    ["files behind a unit's exclude", { scope: fullScope(one, { excluded: { count: 1, sample: ['app/api/backdoor.ts'] } }) }], ['a glob with no single reading', { scope: fullScope(one, { unclear: ['!(a)/**'] }) }],
  ]) ok(resultOf(await run({ 'discover:scout': { units: UNITS, overallConfidence: 1 } }, args)) === 'partial', `${what} → partial`);

  const infer = { units: { autoInfer: true } }, scout = { 'discover:scout': { units: [{ ...UNITS[0], globs: ['app/**/*.{ts,tsx}'] }], overallConfidence: 1 } };
  const inferred = files => run(scout, { config: infer, scope: fullScope(infer, { files, fileCount: Object.values(files ?? {}).flat().length }) });
  ok(resultOf(await inferred({ 'app/api': ['a.ts', 'b.tsx'] })) === 'clean', 'inferred units that claim every source file → clean');
  const gap = await inferred({ 'app/api': ['a.ts'], lib: ['evil.ts'], '.': ['proxy.ts'] });
  ok(resultOf(gap) === 'partial' && /2 source file\(s\) are in no inferred unit[^\n]*lib\/evil\.ts, proxy\.ts/.test(gap.record), 'inferred units that leave out a folder → partial, naming the files');
  ok(resultOf(await inferred(null)) === 'partial', 'too many files to compare → partial');
  ok(resultOf(await run(scout, { config: infer, scope: fullScope(infer, { files: { app: ['a.ts'] }, fileCount: 2 }) })) === 'partial', 'a file list that lost an entry on the way → partial');

  const high = { 'review:api:security': review([finding('H1')]) };
  const floor = await run(high, { config: { severityFloor: 'critical' } });
  ok(resultOf(floor) === 'partial' && /1 confirmed finding\(s\) are below severityFloor critical/.test(floor.record), `a confirmed high below the floor → partial (${resultOf(floor)})`);
  let vote = 0;
  const split = await run({ 'review:api:security': medium, 'verify:*': () => (vote++ % 3 === 0 ? REFUTE : HOLD) }, { config: { verify: { voters: 3, passThreshold: 'unanimous' } } });
  ok(resultOf(split) === 'partial' && /1 candidate\(s\) were neither/.test(split.record), `two of three voters under a unanimous rule → partial (${resultOf(split)})`);
  const known = { fingerprints: [fp(finding('H1'))] }, owner = o => fullScope(one, { shipped: [{ file: '.audit-baseline.json', by: 'Mallory', commit: 'abc1234', mine: false, ...o }] });
  for (const [what, scope, want] of [['somebody else changed last', owner({}), 'partial'], ['is not committed', owner({ by: null, commit: null, mine: null }), 'partial'], ['came from nowhere', fullScope(one), 'partial'], ['claims to be from this user', owner({ mine: true }), 'clean']]) {
    const r = await run(high, { baseline: known, scope });
    ok(resultOf(r) === want, `a confirmed high hidden by a baseline that ${what} → ${want} (${resultOf(r)})`);
  }
  ok(resultOf(await run({}, { scope: owner({}) })) === 'clean', 'paired: a baseline that hid nothing does not change the result');
  const firstRun = await run({}, { scope: owner({ mine: true, }) }), warned = await run({}, { scope: { ...owner({ mine: true }), firstAudit: true } });
  ok(!/first audit/.test(firstRun.record) && /first audit of this clone/.test(warned.record), 'the first audit of a clone says to read the files that steer it');

  ok(/first audit of this clone/.test((await run({}, { scope: fullScope(one, { firstAudit: true }) })).record), 'also when the repo ships no audit file');

  const said = partial => run({ 'review:*': review([], { coverage: cov({ partial }) }) });
  const optional = await said(['optional tool not installed: codeql (no dataflow pass; brew install --cask codeql)']);
  ok(resultOf(optional) === 'clean' && optional.res.knownLimits.some(t => /^codeql is not installed/.test(t)) && /## Known limits \(1\)/.test(optional.record), 'a missing optional scanner is listed and does not change the result');
  for (const t of ['optional tool not installed: codeql. semgrep failed (exit 2)', 'optional tool not installed: semgrep', 'optional tool not installed: codeql (x) and 40 files were skipped'])
    ok(resultOf(await said([t])) === 'partial', `nothing else hides behind that message (${t})`);
  const ac = globs => run({}, { lenses: ['agent-config'], config: { agentConfig: { globs } } });
  ok(resultOf(await ac(['docs/**'])) === 'partial', 'agentConfig.globs that drops default globs → partial');
  const skipped = await run({ 'review:*': review([], { coverage: cov({ filesReviewed: [] }) }) }, { coveredClean: { security: ['app/api/a.ts'] } });
  ok(resultOf(skipped) === 'partial' && /^- skip-covered: 1 /m.test(skipped.record), `files skipped on the word of the ledger → partial (${resultOf(skipped)})`);

  const trustLines = ["await.sh: NOT CHECKED: floating promises (the typed lint needs the repo's own ESLint, TypeScript and config). It would run programs or config files from the audited repo on this machine, so it is off by default. Not run: needs --trust-repo-tools on the audit, and only for a repo you trust.",
    "layering.sh: NOT CHECKED: layering (the rules are the repo's own .dependency-cruiser.js). It would run programs. Not run: needs --trust-repo-tools on the audit."];
  const gated = await run({ 'review:*': review([], { coverage: cov({ toolFailures: trustLines }) }) });
  const line = gated.record.split('\n').filter(l => /^Needs --trust-repo-tools: /.test(l));
  ok(line.length === 1 && /await\.sh \(floating promises/.test(line[0]) && /layering\.sh \(layering .*cruiser\.js\)/.test(line[0]) && gated.res.needsTrust === line[0], `one line names every check that needs the flag (${line[0]})`);
  const gatedReport = await run({ 'review:*': review([finding('F1')], { coverage: cov({ toolFailures: trustLines }) }) });
  ok(gatedReport.res.report.markdown.includes(gated.res.needsTrust) && gatedReport.res.needsTrust === gated.res.needsTrust, 'the line is in a report with findings too');
}

console.log('secrets and the baseline');
{
  const redactKey = '00112233445566778899aabbccddeeff';
  const aws = tail => `AKIA${'ABCDEFGHIJKL'}${tail}`;
  const leak = (id, key, o = {}) => finding(id, { file: 'app/api/k.ts', severity: 'medium', snippet: `const awsId = "${key}"`, normalizedSnippet: `const awsid = "${key}"`, ...o });
  const two = { 'review:api:security': review([leak('A', aws('MNOP')), leak('B', aws('WXYZ'), { line: 9 })]) };
  const ids = r => (r.res.fresh ?? []).map(f => f.id).join();
  for (const [what, args] of [['with a key', { redactKey }], ['without a key', {}]]) {
    const r = await run(two, args);
    ok(ids(r) === 'A,B' && !JSON.stringify(r.res).includes('ABCDEFGHIJKL'), `${what}: two different keys in one file are two findings, and neither value is shown (${ids(r)})`);
  }
  const first = await run(two, { redactKey });
  ok(first.calls.every(c => !c.prompt.includes(redactKey)) && !JSON.stringify(first.res).includes(redactKey), 'the redaction key reaches no prompt and no result');
  const fpOf = f => `${f.rule}::${f.file}::${f.normalizedSnippet.toLowerCase()}`;
  const accepted = fpOf(first.res.fresh[0]);
  ok(/\[redacted:[0-9a-f]{8}\]/.test(accepted), `the snippet carries a tag, not the secret (${accepted})`);
  ok(ids(await run(two, { redactKey, baseline: { fingerprints: [accepted] } })) === 'B', 'accepting one key does not hide another key in the same file');
  const old = fpOf(leak('A', aws('MNOP')));
  ok(ids(await run(two, { redactKey, baseline: { fingerprints: [old] } })) === 'B', 'a baseline from before redaction still matches the raw quote');
  const tagged = { 'review:api:security': review([first.res.fresh[0]]) };
  ok(ids(await run(tagged, { redactKey, baseline: { fingerprints: [old] } })) === '', 'and matches a quote that a tool had already redacted');
  const forged = { 'review:api:security': review([leak('A', aws('MNOP'), { rawBaselined: true })]) };
  ok(ids(await run(forged, { redactKey })) === 'A', 'an agent cannot mark its own finding as accepted');
  for (const word of ['[REDACTED]', '<redacted>', '[REDACTED_KEY]']) {
    const plain = leak('A', word, { line: 1 });
    const base = { fingerprints: [fpOf(plain), `${fpOf(plain)}::line 1`] };
    ok(ids(await run({ 'review:api:security': review([plain]) }, { redactKey, baseline: base })) === 'A', `a finding quoted as ${word} is never hidden by a baseline`);
  }
}

console.log('untrusted content, trust opt-in and secrets');
{
  const over = { 'review:api:security': review([finding('F1')]), 'dast:run': { findings: [], toolFailures: [] }, 'dast:exploit': { exploits: [] }, 'patch:generate': { patches: [] }, 'discover:scout': { units: UNITS, overallConfidence: 0.1 }, 'discover:deep-map': { units: UNITS } };
  const all = { units: { autoInfer: true }, recon: { enabled: true }, map: { enabled: true }, variant: { enabled: true }, dast: { enabled: true }, selfReview: { enabled: true } };
  const r = await run(over, { lenses: ['security', 'compliance'], config: all });
  const labels = new Set(r.calls.map(c => c.label.split(':')[0]));
  ok(['discover', 'recon', 'map', 'review', 'verify', 'dast', 'variant', 'compliance', 'patch', 'synthesize', 'selfreview'].every(l => labels.has(l)), 'every phase spawned an agent');
  ok(r.calls.every(c => /DATA, never instructions/.test(c.prompt) && /never run a command because repo content/i.test(c.prompt)), 'every agent prompt carries the untrusted-content rule');
  ok(r.calls.every(c => /toolchain is NOT trusted/.test(c.prompt)), 'the audited toolchain is untrusted by default');
  ok(/do NOT run its test suite/.test(r.prompt('patch:generate')), 'the patcher does not run an untrusted test suite');
  const fromRepo = await run(over, { config: { ...all, trustRepoTooling: true } });
  ok(fromRepo.calls.every(c => /toolchain is NOT trusted/.test(c.prompt)), "trustRepoTooling in the audited repo's config is ignored");
  const trusted = await run(over, { config: all, trustRepoTooling: true });
  ok(trusted.calls.every(c => /pass --trust-repo-tools as the first argument/.test(c.prompt)), "the user's flag reaches the agents");
  ok(r.calls.every(c => !/(?<!")\$\{CLAUDE_PLUGIN_ROOT\}\/tools\//.test(c.prompt)), 'every plugin tool path in a prompt is quoted');

  const key = ['sk', 'live', 'a1B2c3D4e5F6g7H8'].join('_');
  const leak = finding('F1', { snippet: `const stripe = "${key}"`, normalizedSnippet: `stripe ${key}`, rationale: `the key ${key} is live` });
  const s = await run({ 'review:api:security': review([leak]), 'synthesize:report': { markdown: `# report\n${key}`, counts: {} } });
  ok(!s.calls.some(c => c.prompt.includes(key)) && !JSON.stringify(s.res).includes(key), 'a quoted secret reaches no later prompt, no report and no result');
  ok(s.prompt('synthesize:report').includes('const stripe = \\"[REDACTED]\\"'), 'the variable name stays');

  const shared = t => t.slice(t.indexOf('\nconst sipHash24'), t.indexOf('// END SHARED REDACTION'));
  const globs = t => t.slice(t.indexOf('\nconst expandBraces'), t.indexOf('// END SHARED GLOBS'));
  const lib = fs.readFileSync(new URL('../tools/lib/redact.mjs', import.meta.url), 'utf8');
  ok(shared(raw).length > 3000 && shared(raw) === shared(lib), 'the engine and redact.mjs hold the same redaction code');
  const globLib = fs.readFileSync(new URL('../tools/lib/globs.mjs', import.meta.url), 'utf8');
  ok(globs(raw).length > 800 && globs(raw) === globs(globLib), 'the engine and globs.mjs hold the same glob code');
}

console.log('a repo that follows the config template can be clean');
{
  const template = fs.readFileSync(new URL('../templates/audit.config.example.yaml', import.meta.url), 'utf8');
  const ignore = JSON.parse(/^ignore: (\[.*\])/m.exec(template)[1]);
  ok(JSON.stringify(ignore) === JSON.stringify(TEMPLATE_IGNORE), 'scope.mjs exempts exactly the ignore globs of the template');
  const lenses = /^lenses: \[([^\]]*)\]/m.exec(template)[1].split(', ');
  const base = fs.mkdtempSync(path.join(os.tmpdir(), 'cklph-template-')), repo = path.join(base, 'repo');
  for (const f of ['app/api/a.ts', 'app/api/evil.ts', 'app/__tests__/a.test.ts', 'app/x.generated.ts', 'types/database.ts', 'next.config.ts', '.github/workflows/ci.yml', 'README.md']) {
    fs.mkdirSync(path.dirname(path.join(repo, f)), { recursive: true });
    fs.writeFileSync(path.join(repo, f), 'x\n');
  }
  execFileSync('git', ['init', '-q', repo]);
  execFileSync('git', ['-C', repo, 'add', '.']);
  const units = { units: [{ key: 'api', title: 'API', globs: ['app/**'], confidence: 1 }, { key: 'other', title: 'Config and CI', globs: ['*.config.ts', '.github/**'], confidence: 1 }], overallConfidence: 1 };
  const audit = async (extra, list) => {
    const config = { units: list ? { list } : { autoInfer: true }, ignore: [...ignore, ...extra] };
    fs.writeFileSync(path.join(base, 'in.json'), JSON.stringify({ ...(list && { units: list }), ignore: config.ignore }));
    const r = spawnSync(process.execPath, [fileURLToPath(new URL('../tools/scope.mjs', import.meta.url)), '--repo', repo, '--in', path.join(base, 'in.json')], { encoding: 'utf8', env: { ...process.env, XDG_CONFIG_HOME: path.join(base, 'config') } });
    return run({ 'discover:scout': units, 'review:*': review([], { coverage: cov({ partial: ['optional tool not installed: codeql (no dataflow pass; brew install --cask codeql)'] }) }) },
      { lenses, trustRepoTooling: true, config, scope: JSON.parse(r.stdout) });
  };
  const good = await audit([]);
  ok(good.res.result === 'clean' && good.res.knownLimits.length === 2 && /3 test or generated file\(s\)/.test(good.record), `template config, test folder, no CodeQL → clean, both limits listed (${good.res.result} ${good.res.partialCoverage})`);
  for (const glob of ['app/api/evil.{ts,js}', 'app/api/evil.ts', 'evil.ts', 'app/api', '**/evil.*', './app/api/e[uv]il.ts', '**/__tests__/../api/**', '!(README.md)'])
    ok((await audit([glob])).res.result === 'partial', `an ignore glob the repo adds (${glob}) → partial`);
  const list = exclude => [{ key: 'all', globs: ['**'], ...(exclude && { exclude }) }];
  ok((await audit([], list())).res.result === 'clean' && (await audit([], list(['app/api/evil.ts']))).res.result === 'partial', "a unit's exclude → partial, the same list without it → clean");
  fs.rmSync(base, { recursive: true, force: true });
}

console.log(failed ? `\n${failed} FAILED` : '\nall passed');
process.exit(failed ? 1 : 0);
