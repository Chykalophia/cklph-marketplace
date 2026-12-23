// The engine never lets a dead agent, an unscanned surface or a suppressed finding read as clean or
// safe, treats audited-repo text as data, and keeps secret values out of prompts and reports.
//
//   node plugins/cklph-audit/tests/engine-fail-closed.test.mjs     (also runs under `node --test`)
import fs from 'node:fs';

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

const cov = (o = {}) => ({ seedsVerified: 0, seedsGiven: 0, toolCandidatesJudged: 0, toolFailures: [], ...o });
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
  const res = await runFn({
    agent, parallel, pipeline, phase: () => {}, log: () => {}, budget: { total: null, spent: () => 0, remaining: () => Infinity },
    args: {
      lenses: ['security'], mode: 'full', baseline: { fingerprints: [] }, ...args,
      config: { units: { autoInfer: false, list: UNITS }, recon: { enabled: false }, map: { enabled: false }, variant: { enabled: false },
        selfReview: { enabled: false }, verify: { voters: 1 }, riskRouting: { enabled: false }, ...config },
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
  ok(trusted.calls.every(c => /prefix every plugin tool command with CKLPH_AUDIT_TRUST_REPO_TOOLS=1/.test(c.prompt)), "the user's flag reaches the agents");
  ok(r.calls.every(c => !/(?<!")\$\{CLAUDE_PLUGIN_ROOT\}\/tools\//.test(c.prompt)), 'every plugin tool path in a prompt is quoted');

  const key = ['sk', 'live', 'a1B2c3D4e5F6g7H8'].join('_');
  const leak = finding('F1', { snippet: `const stripe = "${key}"`, normalizedSnippet: `stripe ${key}`, rationale: `the key ${key} is live` });
  const s = await run({ 'review:api:security': review([leak]), 'synthesize:report': { markdown: `# report\n${key}`, counts: {} } });
  ok(!s.calls.some(c => c.prompt.includes(key)) && !JSON.stringify(s.res).includes(key), 'a quoted secret reaches no later prompt, no report and no result');
  ok(s.prompt('synthesize:report').includes('const stripe = \\"[REDACTED]\\"'), 'the variable name stays');

  const patterns = t => [...t.matchAll(/^\s*\.replace\((\/.*"[^"]*\[REDACTED[^"]*")\);?$/gm)].map(m => m[1]);
  const sast = fs.readFileSync(new URL('../tools/sast.sh', import.meta.url), 'utf8');
  ok(patterns(raw).length === 6 && patterns(raw).join('\n') === patterns(sast).join('\n'), 'the engine and sast.sh redact the same patterns');
}

console.log(failed ? `\n${failed} FAILED` : '\nall passed');
process.exit(failed ? 1 : 0);
