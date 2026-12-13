#!/usr/bin/env node
/*
 * repair-controls.mjs — one control per finding of the independent audit of the freshness simulator (audit 7, F1 to F7).
 * Each control reproduces the audit's witness against the simulator tree given by --root and says whether the defect is
 * PRESENT. It is run twice: against the tree before the repair, where every control must find its defect, and against the
 * repaired tree, where none may.
 *
 *   node repair-controls.mjs --root <repository root> [--expect-defects] [--receipt <file>]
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

// ---- F1: the narration of a rotation names the key the event installs ----
finding('F1', 'rotation narration names the wrong key', () => {
  let rotations = 0, conflicts = 0, first = null;
  for (const st of stories) {
    const branches = [{ id: 'trunk', actions: st.steps.map(s => s.action), steps: st.steps, from: 0 },
      ...st.forks.map(f => ({ id: f.id, actions: [...st.steps.slice(0, f.after).map(s => s.action), ...f.steps.map(s => s.action)], steps: f.steps, from: f.after }))];
    for (const b of branches) {
      const run = M.runOf(st.registration, b.actions);
      b.steps.forEach((s, i) => {
        const rec = run.steps[b.from + i];
        if (!s.action.rotate || !rec.r.ok) return;
        rotations++;
        const installed = rec.s.kel.at(-1).body.establishment.state.key;
        const said = s.say.match(/rotate to key (\d+)/);
        const bad = (said && Number(said[1]) !== installed) || !s.say.includes('key ' + installed);
        if (bad) { conflicts++; first ||= `story ${st.order} ${b.id} step ${i}: "${s.say.slice(0, 60)}" but the event installs ${installed}`; }
      });
    }
  }
  const free = M.newSession({ said: 100, inception: { key: 10, next: 11, witnesses: [1, 2, 3], threshold: 2 }, receipts: [1, 2, 3], faultBound: 0, window: 10, bond: 5, freezeBond: 50, willing: false, witnessesPublic: true });
  const act = { rotate: { said: 101, next: 12, witnesses: [1, 2, 3], threshold: 2, receipts: [1, 2, 3] } };
  const text = M.describeAction(act, M.sessionState(free));
  const freeBad = !/key 11\b/.test(text);
  return { defect: conflicts > 0 || freeBad, detail: `${conflicts} of ${rotations} accepted rotations narrated with the wrong key${first ? '; first: ' + first : ''}; free-play label "${text.slice(0, 70)}"${freeBad ? ' does not name key 11' : ''}` };
});

// ---- F2: the clock at the safe-integer limit must not turn a theorem lamp ----
finding('F2', 'a move past the exact domain breaks theorem lamps', () => {
  const reg = { said: 100, inception: { key: 10, next: 11, witnesses: [1, 2, 3], threshold: 2 }, receipts: [1, 2, 3], faultBound: 0, window: 10, bond: 5, freezeBond: 50, willing: false, witnessesPublic: true };
  let sess = M.newSession(reg);
  sess = M.attempt(sess, { tick: { by_: Number.MAX_SAFE_INTEGER } }).session;
  const res = M.attempt(sess, { tick: { by_: 1 } });
  let broken = [], exhibited = [];
  if (res.record) {
    const rows = M.rowsAt(res.session, res.session.steps.length - 1, true);
    broken = Object.keys(rows).filter(n => !rows[n].holds); exhibited = Object.keys(rows).filter(n => rows[n].exhibited);
  }
  const tickRows = ['tick_ok_iff', 'tick_never_refused', 'public_witnesses_answer_a_hunter'];
  const lit = tickRows.filter(n => broken.includes(n));
  return { defect: lit.length > 0 || exhibited.length > 0, detail: `the move past the limit ${res.record ? 'is recorded as ' + res.record.reason : 'is not recorded (' + res.outside + ')'}; lamps broken: ${broken.join(', ') || 'none'}; rows exhibited by it: ${exhibited.length}` };
});

// ---- F3: the observed verdict and every party ----
finding('F3a', 'accepted records for a refused spend or read keep the rows green', () => {
  const cases = [[32, 'consume', 'no_anchor_while_suspended'], [20, 'spend', 'no_spend_while_claimed'], [16, 'spend', 'no_spend_while_suspended']];
  const out = [];
  for (const [num, k, name] of cases) {
    const st = storyByOrder(num);
    const sr = S.storyRuns(M, st);
    const runs = [sr.trunk, ...sr.forks.map(z => z.run)];
    const run = clone(runs.find(y => y.steps.some(z => z.a[k] && ['keysRetired', 'suspendedCheckpoint'].includes(z.r.reason))));
    const i = run.steps.findIndex(z => z.a[k] && ['keysRetired', 'suspendedCheckpoint'].includes(z.r.reason));
    const x = run.steps[i];
    x.s = { ...x.b, now: x.b.now + 1 }; x.r = { ok: true, state: x.s }; run.states[i + 1] = x.s;
    const rows = M.theoremReport(M.ctxAt(run, i, true));
    if (rows[name].exhibited && rows[name].holds) out.push(`${name} (story ${num}) stays green on an accepted ${k}`);
  }
  return { defect: out.length > 0, detail: out.join('; ') || 'every row turned red on the fabricated acceptance' };
});
await asyncFinding('F3b', 'only attacker reads bypass the suspension and no row notices', async () => {
  const st = storyByOrder(32);
  const text = readFileSync(join(SIM, 'core.mjs'), 'utf8');
  const old = "if (s.suspended) refuse('suspendedCheckpoint');\n      if (!(s.now <= d.upper)) refuse('expiredValidity');";
  if (text.split(old).length !== 2) return { defect: true, detail: 'the mutation site of the control is gone from core.mjs' };
  const path = join(scratch, 'party.mjs');
  writeFileSync(path, text.replace(old, () => old.replace('s.suspended', "s.suspended && d.party !== 'attacker'")));
  const Q = await import(pathToFileURL(path).href);
  const a = st.forks[0].steps[0].action;
  const act = { consume: { ...a.consume, party: 'attacker' } };
  const run = Q.runOf(st.registration, [...st.steps.map(t => t.action), act]);
  const rows = Q.theoremReport(Q.ctxAt(run, run.steps.length - 1, true));
  const accepted = run.steps.at(-1).r.ok;
  return { defect: accepted && rows.no_anchor_while_suspended.holds, detail: `the mutant accepts the attacker's read: ${accepted}; no_anchor_while_suspended ${rows.no_anchor_while_suspended.holds ? 'stays green' : 'turns red'}` };
});
finding('F3c', 'the third token is never tried', () => {
  const reg = storyByOrder(7).registration;
  let s = M.register(reg).state;
  for (let w = 1; w <= 3; w++) {
    let r = M.step(s, { query: { party: 'controller', w } }); if (!r.ok) return { defect: false, detail: 'the control could not build three tokens: ' + r.reason };
    s = r.state;
    r = M.step(s, { mint: { party: 'controller', replies: [s.replies.at(-1).reply], upper: 20 } }); if (!r.ok) return { defect: false, detail: 'the control could not mint: ' + r.reason };
    s = r.state;
  }
  const battery = M.attBattery(s), missing = s.tokens.filter(t => !M.has(battery, t.attestation)).length;
  return { defect: missing > 0, detail: `${s.tokens.length} tokens, ${missing} absent from the battery` };
});

// ---- F4: replay and the corpus check validate their input to the Lean domain ----
finding('F4', 'replay and the corpus check accept malformed input', () => {
  const st = storyByOrder(1), reg = st.registration, init = M.register(reg).state, big = 2 ** 53;
  const found = [];
  if (M.replay(init, {}).ok) found.push('replay accepts an object for the action list');
  const q = clone(corpus); q.grid.bases.push({ state: { ...init, now: big }, story: 'extra', after: 0 });
  if (!M.checkCorpus(q).problems.length) found.push('an unused malformed grid state passes');
  const c1 = clone(corpus); const t1 = c1.grid.cells.find(y => y.result.err); t1.result = { err: t1.result.err, ok: { now: big } };
  if (!M.checkCorpus(c1).problems.length) found.push('a refused cell with an added success holding an unsafe Nat passes');
  const c2 = clone(corpus); c2.grid.cells.find(y => y.result.ok).result = {};
  if (!M.checkCorpus(c2).problems.length) found.push('a result with no success tag passes');
  let initialOk = false;
  try { initialOk = !!M.initial({ ...reg, window: big }); } catch { initialOk = false; }
  if (initialOk) found.push('initial copies an oversized window that register rejects');
  return { defect: found.length > 0, detail: found.join('; ') || 'every malformed input is refused' };
});

// ---- F5: labels credited to the Lean ----
finding('F5', 'labels the Lean does not say', () => {
  const found = [];
  const q = M.presents({ query: { party: 'controller', w: 1 } });
  if (/public KERI/i.test(q)) found.push('a controller query is labelled "' + q + '"');
  const b = M.presents({ burn: { party: 'controller', a: { s: 0, d: 0, ee: 0, k: 0, n: 0, attestedAt: 0, count: 1 } } });
  if (/signed/i.test(b)) found.push('a burn is labelled "' + b + '"');
  return { defect: found.length > 0, detail: found.join('; ') || 'query and burn are worded as their guards say' };
});

// ---- F6: the clause checker ties a clause to its refusal, theorem or step, not only to a place in the story ----
await asyncFinding('F6', 'a deleted, copied or retied clause stays green', async () => {
  const sg = await load('scenario-gate.mjs');
  const ev = S.evaluate(M, corpus, stories, { grid: false, traces: false });
  ev.runs = Object.fromEntries(stories.map(s => [s.file, S.storyRuns(M, s)]));
  const ctx = S.loadClausePin ? (() => { try { return { pin: S.loadClausePin(join(SIM, 'clauses.json')), titles: S.titlesOf(readFileSync(S.GOALS, 'utf8')), synth: S.synthesizedOf ? S.synthesizedOf(readFileSync(S.GOALS, 'utf8')) : new Set() }; } catch { return undefined; } })() : undefined;
  const check = x => sg.checkClauses(M, x, ev, ctx);
  const baseline = check(stories);
  if (baseline.length) return { defect: true, detail: 'the unchanged stories are already red: ' + baseline[0] };
  const missed = [];
  const edit = (name, f) => { const x = clone(stories); f(x[0].bullets[0].clauses); if (!check(x).length) missed.push(name); };
  edit('a deleted clause', cs => cs.pop());
  edit('a copy under another id', cs => cs.push({ ...cs[0], id: cs[0].id + '-copy' }));
  edit('a clause retied to an unrelated theorem', cs => { cs[0].tie = { theorem: 'tick_ok_iff' }; });
  return { defect: missed.length > 0, detail: missed.length ? 'stayed green: ' + missed.join(', ') : 'each is red' };
});

// ---- F7: the page gate and the page self-test see a dead coda button and empty page rows ----
await asyncFinding('F7', 'a dead coda button and empty rows survive both gates', async () => {
  const { createWindow } = await load('minidom.mjs'), { smoke } = await load('page-gate.mjs');
  const html = readFileSync(join(ROOT, 'docs', 'simulator', 'freshness', 'index.html'), 'utf8');
  const patch = (a, b) => { if (html.split(a).length !== 2) throw new Error('the control needle is gone: ' + a.slice(0, 50)); return html.replace(a, () => b); };
  const survived = [];
  const selftest = h => { const w = createWindow(h, { search: '?selftest=1' }); return { title: w.document.title, errors: w.__errors.length }; };
  for (const [name, h] of [['a coda click changed to mouseover', patch("$('btn-coda').addEventListener('click'", "$('btn-coda').addEventListener('mouseover'")],
    ['empty rows on a page node', patch('if (!node.rows) node.rows = rowsAt(node.session, node.session.steps.length - 1, app.story.story !== FREE);', 'if (!node.rows) node.rows = {};')]]) {
    const sm = smoke(h), st = selftest(h);
    if (!sm.length && /^PASS/.test(st.title) && !st.errors) survived.push(name);
  }
  return { defect: survived.length > 0, detail: survived.length ? 'survived smoke and self-test: ' + survived.join(', ') : 'each is red in the smoke or the self-test' };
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
