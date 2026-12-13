#!/usr/bin/env node
/*
 * repair-controls-10.mjs — one control per surviving edit of the fourth independent audit of the freshness simulator (audit 10, F4, F5, F6, F8).
 * Each control reproduces the audit's witness against the simulator tree given by --root and says whether the defect is
 * PRESENT. It is run twice: against the tree before the repair, where every control must find its defect, and against the
 * repaired tree, where none may.
 *
 *   node repair-controls-10.mjs --root <repository root> [--expect-defects] [--receipt <file>]
 *
 * Without --expect-defects the exit status is 0 when no defect is present. With it, 0 only when every finding's defect is present
 * (the control can fail, and fails for the finding's own reason).
 */
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';

const arg = f => { const i = process.argv.indexOf(f); return i >= 0 ? process.argv[i + 1] : null; };
const HERE_ROOT = join(new URL('.', import.meta.url).pathname, '..', '..');
// --before <commit>: the tree of that commit, extracted from the history, is the subject, and every defect must be present in it
const BEFORE = arg('--before');
let beforeDir = null;
if (BEFORE) {
  beforeDir = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'repair-before-'));
  const tar = execFileSync('git', ['archive', BEFORE, 'simulator', 'docs/simulator', 'lean/CardanoKeri', 'lean/FRESHNESS-MUTANTS.md', 'lean/freshness-mutants'], { cwd: HERE_ROOT, maxBuffer: 512 * 1024 * 1024 });
  execFileSync('tar', ['-x', '-C', beforeDir], { input: tar });
}
const ROOT = resolve(beforeDir || arg('--root') || HERE_ROOT);
const SIM = join(ROOT, 'simulator', 'freshness');
const load = async f => import(pathToFileURL(join(SIM, f)).href);
const M = await load('core.mjs'), S = await load('suite.mjs');
const stories = S.loadStories(join(SIM, 'scenarios')), corpus = S.loadCorpus(join(SIM, 'corpus.json'));
const clone = structuredClone;
const scratch = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'repair-controls-'));
const results = [];
const finding = (id, what, f) => {
  let r;
  try { r = f(); } catch (e) { r = { defect: true, detail: 'the control itself raised: ' + (e && e.message) }; }
  results.push({ id, what, ...r });
};
const asyncFinding = async (id, what, f) => {
  let r;
  try { r = await f(); } catch (e) { r = { defect: true, detail: 'the control itself raised: ' + (e && e.message) }; }
  results.push({ id, what, ...r });
};
const storyByOrder = n => stories.find(s => s.order === n);
const byName = n => stories.find(s => s.story === n);

// Each control below is one surviving edit of the fourth audit's evidence directory (or its class), written so that it is red on that edit
// and green on the head.
const mutated = async (name, replacements) => {
  let text = readFileSync(join(SIM, 'core.mjs'), 'utf8');
  for (const [a, b] of replacements) { if (text.split(a).length !== 2) throw new Error('the mutation site is gone: ' + a.slice(0, 50)); text = text.replace(a, () => b); }
  const path = join(scratch, name + '.mjs'); writeFileSync(path, text);
  return import(pathToFileURL(path).href);
};

// ---- F4: a grid base is the state its own story reaches at its offset, the Lean's trunk first ----
finding('F4', 'a grid offset that is not a point of the Lean trunk of its story passes', () => {
  const found = [];
  const probe = (name, f) => { const x = clone(corpus); f(x); let p; try { p = M.checkCorpus(x).problems; } catch (e) { p = ['threw: ' + e.message]; } if (!p.length) found.push(name); };
  probe('grid.bases[0].after changed from 2 to 5 (the page trunk has five actions, the Lean trunk four)', x => { x.grid.bases[0].after = 5; });
  probe('a maximum-safe offset on an unreachable base', x => { x.grid.bases.at(-1).after = Number.MAX_SAFE_INTEGER; });
  probe('a nonzero offset on an unreachable base', x => { x.grid.bases.at(-1).after = 1; });
  probe('a base whose state is another step of its story', x => { const b = x.grid.bases[0]; b.after = b.after === 2 ? 4 : 2; });
  probe('every base offset moved by one', x => { x.grid.bases.forEach(b => { if (!/^\(seeded/.test(b.story)) b.after += 1; }); });
  return { defect: found.length > 0, detail: found.length ? 'accepted: ' + found.join('; ') : 'every base is the state its story reaches at its own offset; the seeded ones stand at 0' };
});

// ---- F5: a label is checked against every accepted cell, in its own pre- and post-state ----
await asyncFinding('F5', 'a label wording or a fabricated success escapes the label check', async () => {
  const sg = await load('scenario-gate.mjs'), found = [];
  const machine = readFileSync(S.MACHINE, 'utf8'), corpusNow = S.loadCorpus(join(SIM, 'corpus.json'));
  const run = (M2, c) => { try { return sg.checkLabels(M2, machine, c || corpusNow); } catch (e) { return ['threw: ' + e.message]; } };
  const m1 = await mutated('compromise', [["it takes a witness key; nothing else is required", "it must already hold the witness key"]]);
  if (!run(m1).length) found.push('the compromise tooltip restored to "it must already hold the witness key"');
  const m2 = await mutated('leak10', [['function presents(a) {', 'function presents(a) { if (a.leak && a.leak.key === 10) return "a key the attacker must already hold";']]);
  if (!run(m2).length) found.push('the leak description changed only at key 10');
  const accepted = M.checkCorpus(corpusNow).stepsOf.filter(x => x.cell.result.ok);
  const fab = (name, kind, pick, f) => {
    const x = clone(accepted.find(y => Object.keys(y.cell.action)[0] === kind && pick(y))); f(x.before, x.cell.action[kind], x.cell);
    const p = run({ ...M, checkCorpus: () => ({ problems: [], stepsOf: [x] }) });
    if (!p.length) found.push('a fabricated success: ' + name);
  };
  fab('forge without a compromised witness', 'forge', () => true, b => { b.compromised = []; });
  fab('settle with the window still open', 'settle', () => true, b => { b.window = 100000; });
  fab('a spend that needs an attestation, with none', 'spend', y => y.cell.action.spend.c.requirement, (b, d) => { d.a = null; });
  fab('a query by an unwilling controller', 'query', () => true, (b, d) => { b.willing = false; d.party = 'controller'; });
  fab('an advance by a party that cannot obtain the log', 'advance', y => y.cell.action.advance.party !== 'controller', (b, d) => { b.witnessesPublic = false; b.served = 0; });
  fab('a burn of a token the party does not hold', 'burn', () => true, (b, d) => { b.tokens = []; });
  return { defect: found.length > 0, detail: found.join('; ') || 'a restored wording, a wording changed at one key, and six fabricated successes are each refused' };
});

// ---- F6: the lamp and the claim show the whole statement; a tie points at the step whose transition creates the witness ----
await asyncFinding('F6', 'a narrower title, a witness tie at a no-op, or merged claims survive', async () => {
  const sg = await load('scenario-gate.mjs'), found = [];
  const ev = S.evaluate(M, corpus, stories, { grid: false, traces: false });
  ev.runs = Object.fromEntries(stories.map(s => [s.file, S.storyRuns(M, s)]));
  const goals = readFileSync(S.GOALS, 'utf8'), titles = S.titlesOf(goals), synth = S.synthesizedOf ? S.synthesizedOf(goals) : new Set();
  const ctxFor = x => ({ pin: S.clausesOf(x), titles, synth });
  // the lamp (the title the page shows) of fresh_spend_signer_was_current states both causes
  const lamp = titles.fresh_spend_signer_was_current;
  if (!/maximum age/.test(lamp) || !/cutoff/.test(lamp)) found.push('the lamp and the claim of fresh_spend_signer_was_current show only: ' + lamp.slice(0, 90));
  // story 25: the tie is moved to an inserted tick 0, or left at the refusal
  const i25 = stories.findIndex(s => s.order === 25), x = clone(stories);
  const s25 = x[i25], c25 = s25.bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'controller_refutes_when_the_endpoint_is_down');
  const withTick = clone(s25), k = withTick.steps.findIndex(s => s.action.setPublic);
  withTick.steps.splice(k + 1, 0, { action: { tick: { by_: 0 } }, who: 'clock', say: 'time: time +0', expect: 'ok', exhibits: [] });
  const cl = withTick.bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'controller_refutes_when_the_endpoint_is_down'); cl.tie = { theorem: cl.tie.theorem, step: k + 1 };
  withTick.forks.forEach(f => { if (f.after > k) f.after += 1; });
  const y = clone(stories); y[i25] = withTick;
  const ev2 = S.evaluate(M, corpus, y, { grid: false, traces: false }); ev2.runs = Object.fromEntries(y.map(s => [s.file, S.storyRuns(M, s)]));
  let p; try { p = sg.checkClauses(M, y, ev2, ctxFor(y)); } catch (e) { p = ['threw ' + e.message]; }
  if (!p.some(m => /creates|witness/.test(m))) found.push('a tie moved to an inserted tick of 0 is not refused for creating no witness');
  const atRefusal = clone(stories); const ca = atRefusal[i25].bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'controller_refutes_when_the_endpoint_is_down'); ca.tie = { theorem: ca.tie.theorem, fork: 'refute-refused-withheld', step: 0 };
  try { p = sg.checkClauses(M, atRefusal, ev, ctxFor(atRefusal)); } catch (e) { p = ['threw ' + e.message]; }
  if (!p.length) found.push('a tie left at the refused step, which only first shows a witness made earlier, is accepted');
  void c25; void s25;
  // story 29: the receipt_ok_iff words are marked as a summary written for the page
  const c29 = storyByOrder(29).bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'receipt_ok_iff');
  if (!c29 || !/written for this page/.test(c29.text)) found.push('story 29 presents a synthesized summary of receipt_ok_iff as the Lean\'s own words');
  // story 22: two claims in one clause
  const money = storyByOrder(22).bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'lifting_follows_the_rotation');
  if (money && /payout/.test(money.note || '')) found.push('story 22 keeps two claims (the bond is re-posted; the payout is kept) in one clause');
  return { defect: found.length > 0, detail: found.join('; ') || 'the lamp shows both causes; a no-op or a refusal cannot carry a witness tie; the summary is marked; the claims of story 22 are two clauses' };
});

// F8 of the fourth audit asks for a screenshot sequence, which is evidence of a browser run and not a property of the code: it is in
// handoffs/receipts (the guarantee panel with the abstention message and the rows, in the recorded sequence, both themes).

rmSync(scratch, { recursive: true, force: true });
if (beforeDir) rmSync(beforeDir, { recursive: true, force: true });
const expect = process.argv.includes('--expect-defects') || !!BEFORE;
for (const r of results) console.log(`${r.defect ? 'DEFECT' : 'clean '} ${r.id}  ${r.what}\n         ${r.detail}`);
const receipt = arg('--receipt');
if (receipt) writeFileSync(receipt, JSON.stringify({ root: ROOT, expectDefects: expect, results }, null, 1) + '\n');
const present = results.filter(r => r.defect).length;
if (expect) { if (present !== results.length) { console.error(`RED: ${results.length - present} of ${results.length} findings show no defect before the repair: the control cannot fail`); process.exit(1); } console.log(`GREEN: all ${results.length} controls find their defect`); }
else { if (present) { console.error(`RED: ${present} of ${results.length} defects present`); process.exit(1); } console.log(`GREEN: none of the ${results.length} defects present`); }
