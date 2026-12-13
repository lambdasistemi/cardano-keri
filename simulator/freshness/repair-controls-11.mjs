#!/usr/bin/env node
/*
 * repair-controls-11.mjs — one control per surviving edit of the fifth independent audit of the freshness simulator (audit 11, F4, F5, F6).
 * Each control reproduces the audit's witness against the simulator tree given by --root and says whether the defect is
 * PRESENT. It is run twice: against the tree before the repair, where every control must find its defect, and against the
 * repaired tree, where none may.
 *
 *   node repair-controls-11.mjs --root <repository root> [--expect-defects] [--receipt <file>]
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

// Each control below is one surviving edit of the fifth audit's evidence directory, red on that edit and green on the head.

// ---- F4: a non-enrolled story is replayed too, and a base that names a story is that story's state ----
finding('F4', 'a base of a non-enrolled story, or a relabelled base, is accepted', () => {
  const found = [], reg0 = clone(corpus.stories[0].registration);
  for (const key of ['leanStories', 'stories']) {
    const nm = key === 'stories' ? 'story' : 'name', label = 'non-enrolled-zero', reg = { ...reg0, window: 0 };
    const ne = { [nm]: label, registration: reg, registered: false, initial: M.initial(reg), trunk: [], forks: [] };
    const make = f => { const x = clone(corpus); x[key].push(clone(ne)); f(x); return x; };
    const probe = (what, x) => { let p; try { p = M.checkCorpus(x).problems; } catch (e) { p = ['threw: ' + e.message]; } if (!p.length) found.push(key + ': ' + what); };
    const ok = make(x => x.grid.bases.push({ story: label, state: clone(ne.initial), after: 0 }));
    if (M.checkCorpus(ok).problems.length) return { defect: true, detail: 'a valid base of a non-enrolled story is itself refused: ' + M.checkCorpus(ok).problems[0] };
    probe('a base of the non-enrolled story with a different time', make(x => x.grid.bases.push({ story: label, state: { ...clone(ne.initial), now: 1 }, after: 0 })));
    probe('a base of the non-enrolled story with a different window', make(x => x.grid.bases.push({ story: label, state: { ...clone(ne.initial), window: 7 }, after: 0 })));
    probe('a used base of a real story relabelled with the non-enrolled name', make(x => { const i = x.grid.bases.findIndex((b, k) => x.grid.cells.some(c => c.base === k) && !/^\(seeded/.test(b.story)); x.grid.bases[i].story = label; }));
    probe('a base that names a story the corpus does not have', make(x => x.grid.bases.push({ story: 'no-such-story', state: clone(ne.initial), after: 0 })));
  }
  const seeds = corpus.grid.bases.map((b, i) => [b, i]).filter(([b]) => /^\(seeded/.test(b.story));
  const swap = clone(corpus); swap.grid.bases[seeds[0][1]].story = seeds[1][0].story; let p; try { p = M.checkCorpus(swap).problems; } catch { p = ['threw']; } if (!p.length) found.push('one seeded base relabelled with the name of the other');
  const real = clone(corpus); { const i = real.grid.bases.findIndex(b => !/^\(seeded/.test(b.story)); real.grid.bases[i].story = seeds[0][0].story; real.grid.bases[i].after = 0; } try { p = M.checkCorpus(real).problems; } catch { p = ['threw']; } if (!p.length) found.push('a real base relabelled as a seeded state');
  return { defect: found.length > 0, detail: found.length ? 'accepted: ' + found.join('; ') : 'a non-enrolled story is replayed, its base must be its state, an absent name is an error, a seeded name must be the kind of state it says' };
});

// ---- F5: possession of a token is not matching the checkpoint; a mint or burn has exactly its effect ----
await asyncFinding('F5', 'a token for another checkpoint, a burn of another token or a mint for another holder passes the label check', async () => {
  const sg = await load('scenario-gate.mjs'), found = [];
  const machine = readFileSync(S.MACHINE, 'utf8'), corpusNow = S.loadCorpus(join(SIM, 'corpus.json'));
  const accepted = M.checkCorpus(corpusNow).stepsOf.filter(x => x.cell.result.ok);
  const run = x => { try { return sg.checkLabels({ ...M, checkCorpus: () => ({ problems: [], stepsOf: [x] }) }, machine, corpusNow); } catch (e) { return ['threw ' + e.message]; } };
  const fab = (name, kind, pick, f) => { const y = clone(accepted.find(z => Object.keys(z.cell.action)[0] === kind && pick(z))); f(y); if (!run(y).length) found.push(name); };
  const withDiff = (b, c) => Object.fromEntries(Object.entries(c).filter(([k, v]) => JSON.stringify(b[k]) !== JSON.stringify(v)));
  // story 30: the attestation is held, but names the event before the advance
  for (const kind of ['spend', 'consume']) fab('a held attestation for another establishment event passes the label of a ' + kind, kind, z => z.cell.action[kind].c.requirement, y => {
    const d = y.cell.action[kind], a = { ...d.a, ee: d.a.ee + 1 }; d.a = a; y.before.tokens = [...y.before.tokens, { attestation: a, holder: d.party }]; });
  fab('a burn that removes a different token', 'burn', () => true, y => {
    const d = y.cell.action.burn, other = { attestation: { ...d.a, attestedAt: d.a.attestedAt + 1 }, holder: d.party };
    y.before.tokens = [{ attestation: d.a, holder: d.party }, other]; const after = { ...y.before, tokens: [{ attestation: d.a, holder: d.party }] }; y.cell.result = { ok: withDiff(y.before, after) }; });
  fab('a mint that credits a different holder', 'mint', () => true, y => {
    const d = y.cell.action.mint, after = { ...y.before, ...y.cell.result.ok }, other = d.party === 'hunter' ? 'attacker' : 'hunter';
    after.tokens = [...y.before.tokens, { ...after.tokens.at(-1), holder: other }]; y.cell.result = { ok: withDiff(y.before, after) }; });
  return { defect: found.length > 0, detail: found.join('; ') || 'a held token for another event, a burn of another token and a mint for another holder are each refused' };
});

// ---- F6: a claim about money is judged on the payouts the run recorded around its step ----
await asyncFinding('F6', 'a money claim flipped, or tied to a step with no payout, passes after the ledger is regenerated', async () => {
  const sg = await load('scenario-gate.mjs'), found = [];
  const goals = readFileSync(S.GOALS, 'utf8'), titles = S.titlesOf(goals), synth = S.synthesizedOf ? S.synthesizedOf(goals) : new Set();
  const judge = x => { const ev = S.evaluate(M, corpus, x, { grid: false, traces: false }); ev.runs = Object.fromEntries(x.map(s => [s.file, S.storyRuns(M, s)])); let p; try { p = sg.checkClauses(M, x, ev, { pin: S.clausesOf(x), titles, synth }); } catch (e) { p = ['threw ' + e.message]; } return p; };
  const i = stories.findIndex(s => s.order === 22), clauseOf = x => x[i].bullets.find(b => b.label === 'Money').clauses.find(c => c.tie.step !== undefined && !c.tie.theorem);
  if (judge(clone(stories)).length) return { defect: true, detail: 'the unchanged stories are already red: ' + judge(clone(stories))[0] };
  const opposite = clone(stories); { const c = clauseOf(opposite); if (!c.text.includes('keeps')) return { defect: true, detail: 'the money clause of story 22 does not say "keeps"' }; c.text = c.text.replace('keeps', 'loses'); }
  if (!judge(opposite).length) found.push('"keeps" flipped to "loses" and the ledger regenerated');
  const moved = clone(stories); { const c = clauseOf(moved); c.tie.step = 3; c.id = c.id.replace(/step-\d+$/, 'step-3'); }
  if (!judge(moved).length) found.push('the clause moved to step 3, where nothing has been paid, and the ledger regenerated');
  return { defect: found.length > 0, detail: found.join('; ') || 'a flipped money claim and a money claim tied to a step with no payout are each refused' };
});

rmSync(scratch, { recursive: true, force: true });
if (beforeDir) rmSync(beforeDir, { recursive: true, force: true });
const expect = process.argv.includes('--expect-defects') || !!BEFORE;
for (const r of results) console.log(`${r.defect ? 'DEFECT' : 'clean '} ${r.id}  ${r.what}\n         ${r.detail}`);
const receipt = arg('--receipt');
if (receipt) writeFileSync(receipt, JSON.stringify({ root: ROOT, expectDefects: expect, results }, null, 1) + '\n');
const present = results.filter(r => r.defect).length;
if (expect) { if (present !== results.length) { console.error(`RED: ${results.length - present} of ${results.length} findings show no defect before the repair: the control cannot fail`); process.exit(1); } console.log(`GREEN: all ${results.length} controls find their defect`); }
else { if (present) { console.error(`RED: ${present} of ${results.length} defects present`); process.exit(1); } console.log(`GREEN: none of the ${results.length} defects present`); }
