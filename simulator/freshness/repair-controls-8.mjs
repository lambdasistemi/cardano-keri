#!/usr/bin/env node
/*
 * repair-controls-8.mjs — one control per finding of the second independent audit of the freshness simulator (audit 8, F2 to F6): each control
 * is written for the CLASS of the finding, not only for the audit's witness.
 * Each control reproduces the audit's witness against the simulator tree given by --root and says whether the defect is
 * PRESENT. It is run twice: against the tree before the repair, where every control must find its defect, and against the
 * repaired tree, where none may.
 *
 *   node repair-controls-8.mjs --root <repository root> [--expect-defects] [--receipt <file>]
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

// ---- F2 (class): no lamp turns red from the simulator's own arithmetic limit ----
// every kind of move, from states whose clock stands at, or a little below, the limit of the exact domain: whatever the move, no
// row may be broken (a row that cannot be evaluated there must say so, which is no verdict)
finding('F2', 'a lamp turns red from the arithmetic limit of the simulator', () => {
  const { stepsOf } = M.checkCorpus(corpus);
  const MAX = Number.MAX_SAFE_INTEGER, perKind = {};
  for (const x of stepsOf) { const k = Object.keys(x.cell.action)[0]; (perKind[k] ||= []); const ok = x.cell.result.ok ? 1 : 0; if (perKind[k].filter(y => (y.cell.result.ok ? 1 : 0) === ok).length < 2) perKind[k].push(x); }
  const broken = new Map(); let evaluated = 0, notEvaluated = 0;
  for (const [kind, xs] of Object.entries(perKind)) for (const { before, cell } of xs) for (const base of [MAX, 2 ** 50]) for (const gap of [0, 1, 2, 40, 41, 2 ** 20]) {
    const b = { ...before, now: base - gap };
    const r = M.step(b, cell.action), s = r.ok ? r.state : b;
    const run = { states: [b, s], steps: [{ b, a: cell.action, r, s }] };
    const rows = M.theoremReport(M.ctxAt(run, 0, true));
    for (const [n, v] of Object.entries(rows)) { if (!v.holds) { const key = kind + ' / ' + n; broken.set(key, (broken.get(key) || 0) + 1); } if (v.notEvaluated) notEvaluated++; else evaluated++; }
  }
  const list = [...broken.keys()];
  if (!evaluated) return { defect: true, detail: 'the sweep evaluated no row at all: it proves nothing' };
  return { defect: list.length > 0, detail: list.length ? `${list.length} (move, lamp) pairs broken, e.g. ${list.slice(0, 3).join('; ')}` : `no lamp broken (${evaluated} row evaluations, ${notEvaluated} reported not evaluated)` };
});

// ---- F3 (class): no row re-executes the move a step recorded, and a tampered record turns the rows that judge it red ----
await asyncFinding('F3', 'a row judges a fresh execution instead of the recorded post-state', async () => {
  const text = readFileSync(join(SIM, 'core.mjs'), 'utf8');
  const needle = 'function step(s, action) {';
  if (text.split(needle).length !== 2) return { defect: true, detail: 'the instrument site is gone from core.mjs' };
  const path = join(scratch, 'probe.mjs');
  writeFileSync(path, text.replace(needle, () => needle + '\n  if (globalThis.__stepProbe) globalThis.__stepProbe(s, action);'));
  const P = await import(pathToFileURL(path).href);
  let again = 0, examined = 0; const first = [];
  for (const st of stories) {
    const sr = S.storyRuns(P, st);
    for (const run of [sr.trunk, ...sr.forks.map(z => z.run)]) {
      for (let i = 0; i < run.steps.length; i++) {
        const key = P.canon(run.steps[i].a), bkey = P.canon(run.steps[i].b);
        const hits = [];
        // the constructive rows (the progress theorems) build a path by executing moves from a state; that is their statement, not a judgement of the record
        globalThis.__stepProbe = (s, a) => { if (P.canon(a) === key && P.canon(s) === bkey && !/attestsPrivately|suspendableViaSteps|settlesViaSteps/.test(new Error().stack)) hits.push(1); };
        const rows = P.theoremReport(P.ctxAt(run, i, true));
        globalThis.__stepProbe = null; examined++;
        void rows;
        if (hits.length) { again++; if (first.length < 3) first.push(`story ${st.order} step ${i}`); }
      }
    }
  }
  // the witness: the recorded lift of story 17 with the hunter's repost removed must turn lifting_follows_the_rotation red
  const st17 = storyByOrder(17), sr = S.storyRuns(M, st17), run = clone(sr.trunk);
  const i = run.steps.findIndex(z => z.a.lift && z.r.ok);
  const x = run.steps[i]; x.s = { ...x.s, reposts: [] }; x.r = { ok: true, state: x.s }; run.states[i + 1] = x.s;
  const rows = M.theoremReport(M.ctxAt(run, i, true));
  const witnessRed = !rows.lifting_follows_the_rotation.holds;
  return { defect: again > 0 || !witnessRed, detail: `${again} of ${examined} steps had their recorded move run again by a row${first.length ? ' (' + first.join(', ') + ')' : ''}; the lift recorded without its repost turns lifting_follows_the_rotation ${witnessRed ? 'red' : 'GREEN'}` };
});

// ---- F4 (class): every field of the corpus is validated by type and range, and the comparison count is an invariant ----
finding('F4', 'the corpus verifier accepts a field of the wrong type or range, or drops comparisons silently', () => {
  const baseline = M.checkCorpus(corpus);
  if (baseline.problems.length) return { defect: true, detail: 'the committed corpus is not green: ' + baseline.problems[0] };
  // values of the wrong type or range for a field, chosen by the type of the value the field holds
  const badsFor = v => (typeof v === 'boolean' ? ['false', 'true', [], {}, null, 0, 1, 'x'] : typeof v === 'number' ? ['false', [], {}, null, -1, 1.5, 2 ** 53, 2 ** 60, 'x'] : typeof v === 'string' ? [[], {}, null, 0, 1, false] : Array.isArray(v) ? ['false', {}, null, 0] : ['x', [], null, 0]);
  const sections = { leanStories: corpus.leanStories[0], stories: corpus.stories[0], traces: corpus.traces[0], gridBase: corpus.grid.bases[0], gridCell: corpus.grid.cells[0] };
  const paths = [['schema'], ['version']];
  for (const k of Object.keys(corpus.stories[0])) paths.push(['stories', 0, k]);
  for (const k of Object.keys(corpus.leanStories[0])) paths.push(['leanStories', 0, k]);
  for (const k of Object.keys(corpus.traces[0])) paths.push(['traces', 0, k]);
  for (const k of Object.keys(corpus.stories.find(s => s.forks.length).forks[0])) paths.push(['stories', corpus.stories.findIndex(s => s.forks.length), 'forks', 0, k]);
  for (const k of Object.keys(corpus.leanStories[0].forks[0])) paths.push(['leanStories', 0, 'forks', 0, k]);
  for (const k of Object.keys(corpus.grid.bases[0])) paths.push(['grid', 'bases', 0, k]);
  for (const k of Object.keys(corpus.grid.cells[0])) paths.push(['grid', 'cells', 0, k]);
  void sections;
  const accepted = []; let attempts = 0;
  for (const p of paths) {
    const orig = p.reduce((o, k) => o[k], corpus);
    for (const bad of badsFor(orig)) {
      attempts++;
      const x = clone(corpus); let o = x; for (const k of p.slice(0, -1)) o = o[k]; o[p.at(-1)] = bad;
      // a value another cell of the same kind legitimately holds is no corruption (a story offset equal to another valid offset)
      let problems; try { problems = M.checkCorpus(x).problems; } catch (e) { problems = ['threw ' + e.message]; }
      if (!problems.length) accepted.push(`${p.join('.')} = ${JSON.stringify(bad)}`);
    }
  }
  // comparisons dropped without a word: an unregistered story with an unsafe window, an unregistered story that still carries cells
  const drop1 = clone(corpus); drop1.stories[0].registered = false; drop1.stories[0].registration.window = 2 ** 53;
  const drop2 = clone(corpus); drop2.stories[0].registered = false;
  for (const [name, x] of [['an unregistered story with an unsafe window', drop1], ['an unregistered story that still carries cells', drop2]]) { let pr; try { pr = M.checkCorpus(x).problems; } catch { pr = ['threw']; } if (!pr.length) accepted.push(name); }
  return { defect: accepted.length > 0, detail: accepted.length ? `${accepted.length} corrupt corpora pass, e.g. ${accepted.slice(0, 4).join('; ')}` : `${paths.length} fields, ${attempts} wrong values, and two dropped-comparison cases: all red` };
});

// ---- F5 (class): every label is a Lean predicate's name or its exact reading ----
finding('F5', 'a label says what the guards of the Lean do not', () => {
  const machine = readFileSync(S.MACHINE, 'utf8');
  const body = machine.slice(machine.indexOf('def step')), found = [];
  const guards = {};
  for (const part of body.split(/\n  \| \./).slice(1)) { const name = part.split(/[ \n]/)[0]; if (name in M.ACTION_SCHEMA.sum && !(name in guards)) { const branch = part.split(/\n(?=def |theorem |lemma |end )/)[0]; guards[name] = ['obtains', 'canSign', 'privateWitnesses', 'tokens.contains', 'replies.contains'].filter(k => branch.includes(k)); } }
  const sample = k => ({ tick: { by_: 1 }, rotate: { said: 1, next: 1, witnesses: [], threshold: 0, receipts: [] }, interact: { said: 1, seals: [], receipts: [] }, receipt: { i: 0, ws: [] }, serve: { upTo: 0 }, setPublic: { pub: true }, leak: { key: 1 }, compromise: { w: 1 },
    query: { party: 'hunter', w: 1 }, forge: { w: 1, dt: 1, facts: {} }, advance: { party: 'hunter', to: 1 }, suspend: { party: 'hunter', rotation: 1 }, refute: { party: 'hunter', rotation: 1 }, settle: { party: 'hunter' }, lift: { party: 'hunter' },
    mint: { party: 'hunter', upper: 1, replies: [] }, burn: { party: 'hunter', a: {} }, spend: { c: { id: 1, requirement: null, comparison: 'latestEvent' }, party: 'hunter', signer: 1, upper: 1, a: null },
    consume: { c: { id: 1, requirement: null, comparison: 'latestEvent' }, party: 'hunter', view: 0, query: { valid: { credential: 1 } }, upper: 1, a: null } })[k];
  for (const kind of Object.keys(M.ACTION_SCHEMA.sum)) {
    const g = guards[kind] || [], labelsLog = /obtain/.test(M.presents({ [kind]: sample(kind) }));
    if (labelsLog !== g.includes('obtains')) found.push(`${kind}: the label ${labelsLog ? 'speaks of' : 'omits'} the log the party can obtain, the guards ${g.includes('obtains') ? 'name' : 'do not name'} obtains`);
  }
  // story 25 settles while the hunter cannot obtain the log: the label of settle must not say it needs it
  const st25 = storyByOrder(25), sr = S.storyRuns(M, st25);
  const settle = sr.trunk.steps.find(z => z.a.settle && z.r.ok);
  if (settle && !M.obtains(settle.b, Object.values(settle.a.settle)[0], 1) && /obtain/.test(M.presents(settle.a))) found.push('settle is labelled as needing a log the party can obtain; story 25 settles without it');
  // a spend by a consumer that requires no freshness must not be labelled as presenting an attestation
  const none = M.presents({ spend: { ...sample('spend') } });
  if (/attestation minted|read by reference/i.test(none)) found.push('a spend for a consumer that requires no freshness is labelled "' + none + '"');
  // the words of the built page itself: no sentence may say a move needs only public data (it does for some moves and not for others)
  const pageText = readFileSync(join(ROOT, 'docs', 'simulator', 'freshness', 'index.html'), 'utf8');
  if (/only public KERI data/i.test(pageText)) found.push('the page says that moves need "only public KERI data"');
  return { defect: found.length > 0, detail: found.join('; ') || 'every label agrees with the guards of its branch of step' };
});

// ---- F6 (class): a clause tied to a theorem carries the Lean's sentence and is judged at its step; a re-pinned tie is not accepted ----
await asyncFinding('F6', 'a clause re-tied to another theorem and re-pinned is accepted', async () => {
  const sg = await load('scenario-gate.mjs');
  const ev = S.evaluate(M, corpus, stories, { grid: false, traces: false });
  ev.runs = Object.fromEntries(stories.map(s => [s.file, S.storyRuns(M, s)]));
  const titles = S.titlesOf(readFileSync(S.GOALS, 'utf8'));
  const accepted = [], slug = s => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
  const others = ['spend_keeps_tokens', 'tick_ok_iff', 'no_spend_while_suspended', 'held_reply_honest_or_forged'];
  for (const st of stories) for (const [bi, b] of st.bullets.entries()) for (const [ci, c] of b.clauses.entries()) {
    if (!c.tie.theorem) continue;
    for (const other of others) {
      if (other === c.tie.theorem) continue;
      const x = clone(stories); const cl = x.find(s => s.story === st.story).bullets[bi].clauses[ci];
      cl.tie = { ...cl.tie, theorem: other }; cl.id = `${st.story}.${slug(b.label)}-${ci + 1}.${other}`;
      const pin = S.clausesOf ? S.clausesOf(x) : undefined;   // the ledger regenerated: the normal workflow after an edit
      const synth = S.synthesizedOf ? S.synthesizedOf(readFileSync(S.GOALS, 'utf8')) : new Set();
      let problems; try { problems = sg.checkClauses(M, x, ev, pin ? { pin, titles, synth } : undefined); } catch { problems = ['threw']; }
      if (!problems.length) accepted.push(`${st.story}: ${c.tie.theorem} -> ${other}`);
    }
  }
  const story31 = byName('an-old-attestation-of-the-old-keys') || storyByOrder(31);
  const c31 = story31.bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'fresh_spend_signer_was_current');
  const unqualified = !c31 || !(/minimum/.test(c31.text + ' ' + (c31.note || '')) && /cutoff/.test(c31.text + ' ' + (c31.note || '')));
  const story5 = storyByOrder(5), c5 = story5.bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'lagging_witnesses_satisfy_a_low_minimum');
  const claimsBound = !c5 || !/N - M/.test(c5.text + ' ' + (c5.note || ''));
  const n = stories.reduce((m, s) => m + s.bullets.flatMap(b => b.clauses).filter(c => c.tie.theorem).length, 0);
  return { defect: accepted.length > 0 || unqualified || claimsBound, detail: `${accepted.length} of ${n * others.length} re-ties accepted after the ledger is regenerated${accepted.length ? ', e.g. ' + accepted[0] : ''}; story 31 states the retired-key guarantee ${unqualified ? 'WITHOUT' : 'with'} its minimum and cutoff; story 5 ${claimsBound ? 'does not say' : 'says'} that its minimum is below the bound` };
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
