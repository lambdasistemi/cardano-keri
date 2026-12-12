#!/usr/bin/env node
/*
 * scenario-gate.mjs — the story suite of the freshness simulator.
 *
 *   node scenario-gate.mjs             every check, GREEN or RED with the reason
 *   node scenario-gate.mjs --selftest  proves the checks can fail: corrupted copies of the inputs, and every mutant of the
 *                                      core (the JavaScript twin of each mutant of lean/freshness-mutants/mutants.tsv)
 *
 * Checks: story files well formed and pinned (each step's verdict and the theorems it exhibits); every story of
 * Scenarios.lean played, step for step, with every fork; one executable row per declaration of Goals.lean, each
 * listed in exactly one lamp, each exhibited by a story step, each existential exhibited by its witness story; every
 * refusal of Machine.lean reconciled with the core's decision sites, both ways, and asserted by a story step; the
 * clauses of every story tied to a refusal, a theorem or a step; exact naturals at every entry point; the unbounded
 * drag scaled; and, with the page, a smoke of every control.
 */
import { readFileSync, writeFileSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { execFile } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import * as core from './core.mjs';
import { MUTANTS, applyMutant } from './mutants.mjs';
import { loadStories, loadCorpus, loadClausePin, clausesOf, titlesOf, evaluate, redRows, witnessProblems, goalNames, GOALS, MACHINE, MUTANT_LEDGER, verdictOf } from './suite.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const LABELS = ['The chain checks', 'Fails closed', 'Money', 'What limits it'];
// refusals no reachable state meets: met only by the seeded unreachable states of the corpus grid (see LEAN-CLARITY.md)
export const UNREACHABLE_BY_STORY = ['notPreRotated', 'notCommittedKeys'];

/* ---- the checks, each a function of its inputs so --selftest can feed it a corrupted copy ---- */

export function checkStories(M, stories, corpus, ev) {
  const out = [];
  const names = new Set(), orders = new Set();
  for (const st of stories) {
    const at = `story ${st.story || st.file}`;
    for (const k of ['story', 'chapter', 'order', 'title', 'goal', 'registration', 'steps', 'forks', 'bullets'])
      if (st[k] === undefined) out.push(`${at}: no ${k}`);
    if (names.has(st.story)) out.push(`${at}: the story name is used twice`);
    names.add(st.story);
    if (orders.has(st.order)) out.push(`${at}: the order ${st.order} is used twice`);
    orders.add(st.order);
    if (st.registration && !M.registered(st.registration)) out.push(`${at}: the registration is not one the machine admits`);
    const forkIds = new Set();
    const steps = (list, where) => list.forEach((s, i) => {
      const bad = M.validateAction(s.action);
      if (bad) out.push(`${at} ${where} ${i}: ${bad}`);
      for (const k of ['who', 'say', 'expect', 'exhibits']) if (s[k] === undefined) out.push(`${at} ${where} ${i}: no ${k}`);
    });
    steps(st.steps || [], 'trunk step');
    if (!(st.steps || []).length) out.push(`${at}: no trunk`);
    for (const f of st.forks || []) {
      if (forkIds.has(f.id)) out.push(`${at}: fork ${f.id} twice`);
      forkIds.add(f.id);
      if (!(Number.isInteger(f.after) && f.after >= 0 && f.after <= st.steps.length)) out.push(`${at} fork ${f.id}: departs after a step the trunk does not have`);
      if (!f.title || !(f.steps || []).length) out.push(`${at} fork ${f.id}: no title or no steps`);
      steps(f.steps || [], `fork ${f.id} step`);
    }
    // pinned verdicts and exhibits against the core
    const sr = ev.runs && ev.runs[st.file];
    if (sr) {
      st.steps.forEach((s, i) => {
        const v = verdictOf(sr.trunk.steps[i].r);
        if (s.expect !== v) out.push(`${at} trunk step ${i}: pinned ${s.expect}, the core says ${v}`);
        if (JSON.stringify(s.exhibits) !== JSON.stringify(ev.stepExhibits[st.file].trunk[i])) out.push(`${at} trunk step ${i}: pinned exhibits drifted`);
      });
      st.forks.forEach((f, fi) => f.steps.forEach((s, i) => {
        const v = verdictOf(sr.forks[fi].run.steps[f.after + i].r);
        if (s.expect !== v) out.push(`${at} fork ${f.id} step ${i}: pinned ${s.expect}, the core says ${v}`);
        if (JSON.stringify(s.exhibits) !== JSON.stringify(ev.stepExhibits[st.file].forks[f.id][i])) out.push(`${at} fork ${f.id} step ${i}: pinned exhibits drifted`);
      }));
    }
  }
  return out;
}

// every story of Scenarios.lean is played: its trunk as a prefix of a story file's trunk, every fork as a fork with its refusal
export function checkLeanCoverage(corpus, stories) {
  const out = [];
  for (const ls of corpus.leanStories) {
    const st = stories.find(s => s.story === ls.name);
    if (!st) { out.push(`the Lean story ${ls.name} has no story file`); continue; }
    if (!core.eq(st.registration, ls.registration)) out.push(`${ls.name}: the registration differs from the Lean story's`);
    ls.trunk.forEach((c, i) => { if (!st.steps[i] || !core.eq(st.steps[i].action, c.action)) out.push(`${ls.name}: trunk step ${i} differs from the Lean story's`); });
    ls.forks.forEach((lf, i) => {
      const f = (st.forks || []).find(k => k.after === ls.trunk.length && k.steps.length === 1 && core.eq(k.steps[0].action, lf.cell.action));
      if (!f) out.push(`${ls.name}: the Lean fork ${i} (${lf.expect}) is not played`);
      else if (f.steps[0].expect !== lf.expect) out.push(`${ls.name}: fork ${f.id} expects ${f.steps[0].expect}, the Lean expects ${lf.expect}`);
    });
  }
  return out;
}

export function checkRows(M, goals, ev, stories) {
  const out = [];
  const rows = M.TH.map(t => t.name);
  for (const n of goals) if (!rows.includes(n)) out.push(`the Lean declaration ${n} has no executable row`);
  for (const n of rows) if (!goals.includes(n)) out.push(`the row ${n} names no declaration of Goals.lean`);
  if (new Set(rows).size !== rows.length) out.push('a row name appears twice');
  const lamped = M.LAMPS.flatMap(l => l.names);
  for (const n of rows) { const c = lamped.filter(x => x === n).length; if (c !== 1) out.push(`${n}: listed ${c} times in the lamps (exactly once)`); }
  for (const n of lamped) if (!rows.includes(n)) out.push(`a lamp lists ${n}, which is no row`);
  for (const n of rows) if (!(ev.exhibited[n] || new Set()).size) out.push(`${n}: no story step exhibits its antecedent`);
  for (const n of rows) if (![...(ev.exhibited[n] || [])].some(l => l.startsWith('story '))) out.push(`${n}: exhibited only by traces or the grid, by no story`);
  for (const n of rows) if ((ev.failures[n] || []).length) out.push(`${n}: red at ${ev.failures[n].slice(0, 2).join(', ')}`);
  out.push(...witnessProblems(M, ev, stories));
  return out;
}

export function checkRefusals(M, machineText, coreText, stories) {
  const out = [];
  const m = machineText.match(/inductive Refusal where([\s\S]*?)deriving/);
  const lean = m ? [...m[1].matchAll(/\|\s*(\w+)/g)].map(x => x[1]) : [];
  if (!lean.length) out.push('no `inductive Refusal` in Machine.lean');
  for (const r of lean) if (!M.LEAN_REFUSALS.includes(r)) out.push(`the Lean refusal ${r} is not in the core's list`);
  for (const r of M.LEAN_REFUSALS) if (!lean.includes(r)) out.push(`the core's refusal ${r} is not in Machine.lean`);
  // decision sites: each `throw .name` of Machine.lean against each `refuse('name')` or `return 'name'` of the core's machine
  const model = coreText.slice(coreText.indexOf('/* @@CORE:model@@ */'), coreText.indexOf('/* @@CORE:model:END@@ */'));
  for (const r of lean) {
    const nl = (machineText.match(new RegExp('throw \\.' + r + '\\b', 'g')) || []).length;
    const nc = (model.match(new RegExp("refuse\\('" + r + "'\\)", 'g')) || []).length + (model.match(new RegExp("return '" + r + "'", 'g')) || []).length;
    if (nl !== nc) out.push(`${r}: ${nl} decision sites in Machine.lean, ${nc} in the core`);
  }
  const asserted = new Set(stories.flatMap(s => [...s.steps, ...s.forks.flatMap(f => f.steps)]).map(s => s.expect));
  for (const r of lean) if (!asserted.has(r) && !UNREACHABLE_BY_STORY.includes(r)) out.push(`${r}: no story step is refused with it`);
  for (const r of UNREACHABLE_BY_STORY) if (asserted.has(r)) out.push(`${r} is declared unreachable by a story, and a story meets it: drop it from the list`);
  return out;
}

// A clause is a claim about the machine. It is tied to a refusal, a theorem or a step of its own story, and the tie is
// semantic in three ways: the clause set of every story is pinned (deleting, adding, retying or rewording a clause is a
// reviewed change of the pin), the clause says something its tie names (it shares a content word with the refusal's own
// words, the theorem's title or the step's narration), and the clause's identity is made from its story, its label and its
// tie, so a copy under another identity is no clause of its own.
const stem = w => w.replace(/(ing|ed|es|s)$/, '');
const contentWords = s => new Set((String(s).toLowerCase().match(/[a-z]{4,}/g) || []).map(stem));
const shares = (text, other) => { const o = contentWords(other); return [...contentWords(text)].some(w => o.has(w)); };
const slug = s => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
const squash = s => String(s).replace(/\s+/g, ' ').trim();
// the step a refusal or theorem tie names: {step, fork?} in the tie
const stepAt = (st, t) => { const list = t.fork === undefined ? st.steps : (st.forks.find(f => f.id === t.fork) || {}).steps; return list && Number.isInteger(t.step) && list[t.step] ? { step: list[t.step] } : null; };
const exhibitsAt = (st, ev, t) => { const e = ev.stepExhibits[st.file]; return (t.fork === undefined ? e.trunk[t.step] : (e.forks[t.fork] || [])[t.step]) || []; };
const tieKey = t => (t.refusal ? t.refusal : t.theorem ? t.theorem : t.step !== undefined ? 'step-' + (t.fork ? t.fork + '-' : '') + t.step : '');
export function checkClauses(M, stories, ev, ctx) {
  const out = [], ids = new Set();
  const { pin, titles } = ctx || {};
  if (!pin || !titles) return ['the clause ledger or the theorem titles are missing: the ties cannot be checked'];
  const pinned = clausesOf(stories);
  for (const name of Object.keys(pin)) if (!pinned[name]) out.push(`the clause ledger names story ${name}, which does not exist`);
  for (const st of stories) {
    const at = `story ${st.story}`;
    const labels = (st.bullets || []).map(b => b.label);
    if (!(st.bullets || []).length) out.push(`${at}: no labelled bullets`);
    for (const l of labels) if (!LABELS.includes(l)) out.push(`${at}: the label ${l} is not one of ${LABELS.join(' / ')}`);
    const branch = id => (id === undefined ? st.steps : (st.forks.find(f => f.id === id) || { steps: null }).steps);
    
    const texts = new Set();
    // the pin: every pinned clause present and unchanged, none added
    const want = pin[st.story] || [], have = pinned[st.story] || [];
    for (const w of want) { const h = have.find(x => x.id === w.id); if (!h) out.push(`${at}: the pinned clause ${w.id} is gone`); else if (JSON.stringify(h) !== JSON.stringify(w)) out.push(`${at}: the clause ${w.id} differs from its pin`); }
    for (const h of have) if (!want.some(w => w.id === h.id)) out.push(`${at}: the clause ${h.id} is not in the clause ledger`);
    (st.bullets || []).forEach((b, bi) => (b.clauses || []).forEach((c, ci) => {
      if (!c.id || !c.text || !c.tie) { out.push(`${at}: a clause lacks its id, text or tie`); return; }
      if (ids.has(c.id)) out.push(`${at}: clause id ${c.id} twice`);
      ids.add(c.id);
      const t = c.tie, name = `${at} clause ${c.id}`;
      const want = `${st.story}.${slug(b.label)}-${ci + 1}.${tieKey(t)}`;
      if (c.id !== want) out.push(`${name}: the identity is made from the story, the label, the position and the tie: ${want}`);
      if (texts.has(c.text)) out.push(`${name}: the same words stand under another clause of the story`);
      texts.add(c.text);
      // a refusal or a theorem is tied to a step of this story and judged there: the step must be refused with that name, or must
      // exhibit the theorem (the theorem's own executable row finds its antecedent at the step and its conclusion holds)
      const where = t.refusal || t.theorem ? stepAt(st, t) : null;
      if (t.refusal) {
        if (!M.LEAN_REFUSALS.includes(t.refusal)) out.push(`${name}: ${t.refusal} is no refusal of the machine`);
        else if (!where) out.push(`${name}: the tie names no step of the story`);
        else {
          if (where.step.expect !== t.refusal) out.push(`${name}: the step is ${where.step.expect}, not refused ${t.refusal}`);
          if (!shares(c.text, M.explain(t.refusal) + ' ' + t.refusal.replace(/([A-Z])/g, ' $1'))) out.push(`${name}: the words say nothing the refusal ${t.refusal} says`);
        }
      } else if (t.theorem) {
        if (!M.TH.some(r => r.name === t.theorem)) out.push(`${name}: ${t.theorem} is no declaration`);
        else if (!where) out.push(`${name}: the tie names no step of the story`);
        else {
          if (!exhibitsAt(st, ev, t).includes(t.theorem)) out.push(`${name}: the step does not exhibit ${t.theorem}: its row finds no antecedent there`);
          // the claim of a theorem clause is the Lean's own title, word for word: there is no prose of ours in the claim. The step
          // creates the witness of an existential theorem (the theorem is not already exhibited one step before). A clause's note is our
          // remark beside the claim; it is not checked (LEAN-CLARITY.md, section 4e).
          if (squash(c.text) !== squash(titles[t.theorem] || '')) out.push(`${name}: the claim is not the Lean's own title for ${t.theorem}: ${titles[t.theorem]}`);
          const th = M.TH.find(r => r.name === t.theorem);
          if (th && th.kind === 'existential') { const e = ev.stepExhibits[st.file], prev = t.fork === undefined ? (e.trunk[t.step - 1] || []) : (t.step > 0 ? e.forks[t.fork][t.step - 1] : (e.trunk[st.forks.find(f => f.id === t.fork).after - 1] || [])); if (prev.includes(t.theorem)) out.push(`${name}: ${t.theorem} is already exhibited one step earlier: the step does not create its witness`); }
          if (c.note !== undefined && (typeof c.note !== 'string' || !c.note)) out.push(`${name}: the note is not a sentence`);
        }
      } else if (t.step !== undefined) {
        const list = branch(t.fork);
        if (!list || !list[t.step]) out.push(`${name}: the story has no such step`);
        else {
          if (list[t.step].expect !== t.verdict) out.push(`${name}: the step is ${list[t.step].expect}, the clause says ${t.verdict}`);
          if (!shares(c.text, list[t.step].say)) out.push(`${name}: the words say nothing the step says`);
        }
      } else out.push(`${name}: the tie names nothing`);
    }));
  }
  return out;
}

// the narration of a rotation comes from the event's own fields: the key it installs is the one the log committed, and the
// next key it commits is the action's own
export function checkNarration(M, stories, ev) {
  const out = [];
  for (const st of stories) {
    const sr = ev.runs && ev.runs[st.file];
    if (!sr) continue;
    const check = (list, steps, where) => list.forEach((s, i) => {
      if (!M.ctorOf(s.action)[0] || M.ctorOf(s.action)[0] !== 'rotate') return;
      const want = M.ACTOR_NAME[M.actorOf(s.action)] + ': ' + M.describeAction(s.action, steps[i].b);
      if (s.say !== want) out.push(`story ${st.story} ${where} ${i}: the narration of a rotation is ${JSON.stringify(s.say)}, the event says ${JSON.stringify(want)}`);
      const l = M.latestEstablishment(steps[i].b.kel);
      if (l && !s.say.includes('key ' + l[1].next + ' takes over')) out.push(`story ${st.story} ${where} ${i}: the narration does not name the key the event installs (${l[1].next})`);
    });
    check(st.steps, sr.trunk.steps, 'trunk step');
    st.forks.forEach((f, fi) => check(f.steps, sr.forks[fi].run.steps.slice(f.after), `fork ${f.id} step`));
  }
  return out;
}

// The tag and the words of each move are made from the guards of its branch of `step` in Machine.lean (core: ACTION_GUARDS, one
// reading per guard). Here the guards are read from the Lean text, branch by branch, and the core's list must equal them; the words
// must carry the reading of every guard the branch has and of no guard it lacks; and every accepted cell of the Lean corpus, all of
// them, must satisfy the guards its label names.
const SAMPLE = { tick: { by_: 1 }, rotate: { said: 1, next: 1, witnesses: [], threshold: 0, receipts: [] }, interact: { said: 1, seals: [], receipts: [] }, receipt: { i: 0, ws: [] }, serve: { upTo: 0 },
  setPublic: { pub: true }, leak: { key: 1 }, compromise: { w: 1 }, query: { party: 'hunter', w: 1 }, forge: { w: 1, dt: 1, facts: { s: 0, d: 0, ee: 0, k: 0, n: 0, b: [], bt: 0 } },
  advance: { party: 'hunter', to: 1 }, suspend: { party: 'hunter', rotation: 1 }, refute: { party: 'hunter', rotation: 1 }, settle: { party: 'hunter' }, lift: { party: 'hunter' },
  mint: { party: 'hunter', upper: 1, replies: [] }, burn: { party: 'hunter', a: { s: 0, d: 0, ee: 0, k: 0, n: 0, attestedAt: 0, count: 1 } },
  spend: { c: { id: 1, requirement: null, comparison: 'latestEvent' }, party: 'hunter', signer: 1, upper: 1, a: null }, consume: { c: { id: 1, requirement: null, comparison: 'latestEvent' }, party: 'hunter', view: 0, query: { valid: { credential: 1 } }, upper: 1, a: null } };
const REQUIRING = { id: 2, requirement: { minCount: 1, maxAge: 1 }, comparison: 'establishment' };
const HELPERS = ['obtains', 'canSign', 'acts s', 'fresh s', 'tokens.contains', 'replies.contains'], THROWS = ['privateWitnesses', 'keyNotInLog', 'witnessNotCompromised', 'servedBeyondLog', 'eventNotInLog'];
export function guardsOf(machineText) {
  const i = machineText.indexOf('def step'), body = machineText.slice(i);
  const out = {};
  for (const part of body.split(/\n  \| \./).slice(1)) {
    const name = part.split(/[ \n]/)[0];
    if (!(name in SAMPLE) || name in out) continue;
    const branch = part.split(/\n(?=def |theorem |lemma |end )/)[0];
    out[name] = [...HELPERS.filter(k => branch.includes(k)), ...THROWS.filter(k => branch.includes('throw .' + k))];
  }
  return out;
}
// what every accepted cell of a kind must satisfy for the label to be true
const SATISFIES = {
  leak: (b, d) => b.kel.some(e => { const k = M_.keyStateOf(e); return k && k.key === d.key; }),
  forge: (b, d) => b.compromised.includes(d.w),
  serve: (b, d) => d.upTo <= b.kel.length,
  receipt: (b, d) => d.i < b.kel.length,
  query: (b, d) => d.party === 'controller' || b.witnessesPublic,
  advance: (b, d) => M_.obtains(b, d.party, d.to + 1),
  suspend: (b, d) => M_.obtains(b, d.party, d.rotation + 1),
  refute: (b, d) => M_.obtains(b, d.party, d.rotation + 1),
  lift: (b, d) => b.settled !== null && M_.obtains(b, d.party, b.settled + 1),
  consume: (b, d) => M_.obtains(b, d.party, d.view + 1),
  spend: (b, d) => M_.canSign(b, d.party, d.signer),
  mint: (b, d) => d.replies.every(r => b.replies.some(x => x.holder === d.party && M_.eq(x.reply, r))),
  burn: (b, d) => b.tokens.some(x => x.holder === d.party && M_.eq(x.attestation, d.a)),
  settle: () => true, tick: () => true, rotate: () => true, interact: () => true, setPublic: () => true, compromise: () => true };
let M_ = null;
export function checkLabels(M, machineText, corpus) {
  const out = [], g = guardsOf(machineText); M_ = M;
  const lean = k => (g[k] || []).filter(x => M.LABEL_MARKERS.includes(x));
  for (const kind of Object.keys(SAMPLE)) {
    if (!g[kind]) { out.push(`the branch of ${kind} was not found in Machine.lean`); continue; }
    const want = lean(kind), have = M.ACTION_GUARDS[kind] || [];
    if (want.slice().sort().join() !== have.slice().sort().join()) out.push(`${kind}: the guards of Machine.lean are (${want.join(', ') || 'none'}), the core labels it from (${have.join(', ') || 'none'})`);
    const derived = want.includes('canSign') ? 'keys' : want.includes('obtains') ? 'log' : want.includes('privateWitnesses') ? 'public' : want.includes('tokens.contains') || want.includes('replies.contains') ? 'held' : kind === 'settle' ? 'open' : 'own';
    if (M.needsTag({ [kind]: SAMPLE[kind] }) !== derived) out.push(`${kind}: the guards give the tag ${derived}, the core labels it ${M.needsTag({ [kind]: SAMPLE[kind] })}`);
    for (const consumer of [SAMPLE[kind].c ? SAMPLE[kind].c : null, SAMPLE[kind].c ? REQUIRING : null].filter(Boolean)) {
      const text = M.presents({ [kind]: { ...SAMPLE[kind], c: consumer } }), requires = consumer.requirement !== null;
      for (const m of M.LABEL_MARKERS) {
        const has = text.includes(M.GUARD_READING[m]), should = want.includes(m) && (m !== 'fresh s' || requires);
        if (has !== should) out.push(`${kind}: the words ${should ? 'omit' : 'carry'} the reading of the guard ${m}: "${text.slice(0, 90)}"`);
      }
    }
    if (!SAMPLE[kind].c) {
      const text = M.presents({ [kind]: SAMPLE[kind] });
      for (const m of M.LABEL_MARKERS) { const has = text.includes(M.GUARD_READING[m]), should = want.includes(m) && m !== 'fresh s'; if (has !== should) out.push(`${kind}: the words ${should ? 'omit' : 'carry'} the reading of the guard ${m}: "${text.slice(0, 90)}"`); }
    }
  }
  if (M.presents({ query: { party: 'controller', w: 1 } }).includes(M.GUARD_READING.privateWitnesses)) out.push('query by the controller is worded as needing a public endpoint');
  const kinds = {}; let accepted = 0;
  for (const { before, cell } of M.checkCorpus(corpus).stepsOf) {
    if (!cell.result.ok) continue;
    const [k, d] = M.ctorOf(cell.action);
    accepted++; kinds[k] = kinds[k] || [0, 0]; kinds[k][1]++;
    if (!SATISFIES[k]) { out.push(`no check of what the label of ${k} says`); continue; }
    kinds[k][0]++;
    if (!SATISFIES[k](before, d)) out.push(`an accepted ${k} does not satisfy what its label says`);
  }
  if (!accepted) out.push('no accepted cell was found: the label check ran on nothing');
  for (const [k, [c, n]] of Object.entries(kinds)) if (c !== n) out.push(`${k}: ${c} of ${n} accepted cells were checked`);
  checkLabels.coverage = { accepted, kinds };
  return out;
}

// exact naturals at every entry point: every field of the state and of each action, and every successor
export function checkNat(M, stories) {
  const out = [], BIG = 2 ** 60, MAX = Number.MAX_SAFE_INTEGER;
  const st = stories.find(s => s.story === 'one-attestation-two-maximum-ages') || stories[0];
  const run = M.runOf(st.registration, st.steps.map(s => s.action));
  const s = run.states[run.states.length - 1];
  const expectReason = (r, want, what) => { if (r.ok || r.reason !== want) out.push(`${what}: expected ${want}, got ${r.ok ? 'accepted' : r.reason}`); };
  // every top-level natural field of the state
  for (const [k, sch] of Object.entries(M.STATE_SCHEMA.obj)) {
    if (sch === 'nat') expectReason(M.step({ ...s, [k]: BIG }, { tick: { by_: 1 } }), 'invalid-nat/' + k, `state.${k} = 2^60`);
    if (sch === 'nat') expectReason(M.step({ ...s, [k]: -1 }, { tick: { by_: 1 } }), 'invalid-nat/' + k, `state.${k} = -1`);
    if (sch === 'nat') expectReason(M.step({ ...s, [k]: 1.5 }, { tick: { by_: 1 } }), 'invalid-nat/' + k, `state.${k} = 1.5`);
  }
  expectReason(M.step({ ...s, leaked: [BIG] }, { tick: { by_: 1 } }), 'invalid-nat/leaked', 'a leaked key of 2^60');
  expectReason(M.step({ ...s, publicity: [[BIG, true]] }, { tick: { by_: 1 } }), 'invalid-nat/publicity', 'a publicity instant of 2^60');
  expectReason(M.step({ ...s, kel: [{ ...s.kel[0], receipts: [[1, BIG]] }] }, { tick: { by_: 1 } }), 'invalid-nat/receipts', 'a receipt instant of 2^60');
  expectReason(M.step({ ...s, extra: 1 }, { tick: { by_: 1 } }), 'invalid-state/extra', 'a stranger field');
  const { now, ...noNow } = s;
  expectReason(M.step(noNow, { tick: { by_: 1 } }), 'invalid-state/now', 'a missing field');
  expectReason(M.step({ ...s, willing: 'yes' }, { tick: { by_: 1 } }), 'invalid-state/willing', 'a boolean that is not one');
  expectReason(M.step(s, { tick: { by_: BIG } }), 'invalid-nat/by_', 'tick by 2^60');
  expectReason(M.step(s, { steal: {} }), 'invalid-action', 'an action that is not the machine\'s');
  expectReason(M.step(s, { spend: { c: M.lenient, party: 'attacker', signer: 1, upper: BIG, a: null } }), 'invalid-nat/upper', 'a spend with an upper bound of 2^60');
  expectReason(M.step(s, { spend: { c: { ...M.lenient, requirement: { minCount: BIG, maxAge: 1 } }, party: 'attacker', signer: 1, upper: 1, a: null } }), 'invalid-nat/minCount', 'a requirement of 2^60 witnesses');
  expectReason(M.step(s, { spend: { c: M.lenient, party: 'nobody', signer: 1, upper: 1, a: null } }), 'invalid-action/party', 'a party that is not one');
  // the successors: a counter at the bound is a valid input whose successor is not a Nat
  expectReason(M.step({ ...s, now: MAX }, { tick: { by_: 1 } }), 'invalid-nat/now', 'now at the bound, ticked');
  expectReason(M.step({ ...s, now: MAX }, { setPublic: { pub: true } }), 'invalid-nat/now', 'now at the bound, a publicity change');
  expectReason(M.step({ ...s, now: MAX }, { query: { party: 'controller', w: 1 } }), 'invalid-nat/now', 'now at the bound, a query');
  expectReason(M.step({ ...s, now: MAX }, { advance: { party: 'hunter', to: 1 } }), 'invalid-nat/now', 'now at the bound, an advance');
  expectReason(M.step({ ...s, now: MAX }, { spend: { c: M.lenient, party: 'attacker', signer: 1, upper: 1, a: null } }), 'invalid-nat/now', 'now at the bound, a spend');
  expectReason(M.step({ ...s, now: MAX }, { interact: { said: 9999, seals: [], receipts: [1, 2] } }), 'invalid-nat/now', 'now at the bound, an interaction event');
  // sums inside a guard: a window at the bound added to the claim's opening instant
  const claimRun = M.runOf(stories.find(x => x.story === 'rotation-replaces-the-roster-claimed').registration,
    stories.find(x => x.story === 'rotation-replaces-the-roster-claimed').steps.map(z => z.action));
  const sc = claimRun.states[claimRun.states.length - 1];
  expectReason(M.step({ ...sc, window: MAX }, { settle: { party: 'hunter' } }), 'invalid-nat/openedAt', 'a window at the bound, settled');
  expectReason(M.step({ ...sc, freezeBond: MAX, window: 1, now: sc.claim.openedAt + 5 }, { settle: { party: 'hunter' } }), 'invalid-nat/freezeBond', 'a freeze bond at the bound, paid with a stake');
  const adv = stories.find(x => x.story === 'hunter-advances-past-the-rotation');
  const pre = M.runOf(adv.registration, adv.steps.slice(0, 3).map(z => z.action));
  expectReason(M.step({ ...pre.states[3], faultBound: MAX }, { advance: { party: 'hunter', to: 1 } }), 'invalid-nat/faultBound', 'a fault bound at the bound, in the quorum');
  // registrations and replay
  if (M.register({ ...st.registration, window: BIG }).reason !== 'invalid-nat/window') out.push('a registration with a window of 2^60 is not refused by name');
  if (M.replay({ ...s, now: BIG }, []).reason !== 'invalid-nat/now') out.push('replay of an empty list does not validate its origin');
  // a value in the exact domain is accepted: the bound itself
  if (!M.step({ ...s, now: MAX - 1 }, { tick: { by_: 1 } }).ok) out.push('now at MAX - 1, ticked, is refused');
  return out;
}

// private witnesses: the drag has no bound. Scale the story's own delay and check the witness each time.
export function checkDrag(M, stories) {
  const out = [];
  const st = stories.find(s => s.story === 'private-witnesses-unbounded-drag');
  const row = M.TH.find(t => t.name === 'private_witnesses_drag_without_bound');
  for (const D of [1, 1000, 1e6, 2 ** 40]) {
    const acts = st.steps.map(s => JSON.parse(JSON.stringify(s.action)));
    const ti = acts.findIndex(a => a.tick);
    acts[ti].tick.by_ = D;
    const k = acts.length - 1;
    acts[k].consume.upper = D + 200;
    const run = M.runOf(st.registration, acts);
    const r = run.steps[k].r;
    if (!r.ok) { out.push(`drag ${D}: the late read is refused ${r.reason}`); continue; }
    const rep = row.row({ ...run.steps[k], run, i: k, deep: true });
    const m = (rep.n || '').match(/drag (\d+)/);
    if (!rep.x || !m || Number(m[1]) < D) out.push(`drag ${D}: the witness shows ${rep.n || 'nothing'}`);
  }
  return out;
}

// the mutant ledger of the Lean: theorem -> mutants that falsify it, and action -> mutants (the third table)
export function ledgerPairs(text) {
  const theorem = {}, action = {};
  for (const line of text.split('\n')) {
    if (!line.startsWith('| `')) continue;
    const cells = line.split('|').slice(1, -1).map(c => c.trim());
    const first = (cells[0].match(/^`([^`]+)`$/) || [])[1];
    if (!first) continue;
    const last = cells[cells.length - 1].split('(')[0];   // a parenthesis after the edits is a remark of the ledger, not a credit
    const ids = [...last.matchAll(/`([a-z][a-z0-9-]*)`/g)].map(m => m[1]);
    if (/_/.test(first) && cells.length === 5) theorem[first] = ids;
    else if (cells.length === 4) action[first] = { rows: [...cells[1].matchAll(/`([^`]+)`/g), ...cells[2].matchAll(/`([^`]+)`/g)].map(m => m[1]).filter(n => /_(ok_iff|refusals|never_refused)$/.test(n)), ids };
  }
  return { theorem, action };
}

/* ---- running ------------------------------------------------------------------------------ */
function allChecks(M, stories, corpus, ev, texts) {
  return {
    'story files well formed, pinned, exhibits stable': checkStories(M, stories, corpus, ev),
    'every Lean story played, every Lean fork a fork': checkLeanCoverage(corpus, stories),
    'one row per declaration, lamps, exhibits, witnesses': checkRows(M, goalNames(texts.goalsPath), ev, stories),
    'refusals reconciled with Machine.lean, both ways, and asserted': checkRefusals(M, texts.machine, texts.core, stories),
    'clauses tied to a refusal, a theorem or a step': checkClauses(M, stories, ev, { pin: texts.clausePin, titles: texts.titles }),
    'the narration of a rotation is the event\'s own': checkNarration(M, stories, ev),
    'the label of each move is a reading of its guards': checkLabels(M, texts.machine, corpus),
    'exact naturals at every entry point': checkNat(M, stories),
    'the drag scaled': checkDrag(M, stories),
  };
}
function evaluateAll(M, corpus, stories) {
  const ev = evaluate(M, corpus, stories);
  ev.runs = Object.fromEntries(stories.map(s => [s.file, storyRunsCached(M, s)]));
  return ev;
}
import { storyRuns } from './suite.mjs';
const storyRunsCached = (M, s) => storyRuns(M, s);

async function main() {
  const selftest = process.argv.includes('--selftest');
  const stories = loadStories(), corpus = loadCorpus();
  const texts = { goalsPath: GOALS, machine: readFileSync(MACHINE, 'utf8'), core: readFileSync(join(HERE, 'core.mjs'), 'utf8'), clausePin: loadClausePin(), titles: titlesOf(readFileSync(GOALS, 'utf8')) };
  const ev = evaluateAll(core, corpus, stories);
  const results = allChecks(core, stories, corpus, ev, texts);
  let red = 0;
  for (const [name, problems] of Object.entries(results)) {
    console.log(`${problems.length ? 'RED  ' : 'GREEN'} ${name}`);
    for (const p of problems.slice(0, 12)) console.log('       ' + p);
    if (problems.length > 12) console.log(`       … ${problems.length - 12} more`);
    if (problems.length) red++;
  }
  console.log(`rows ${core.TH.length}, steps evaluated ${ev.steps}, stories ${stories.length}, step-exhibits pinned`);
  if (selftest) return (await import('./selftest.mjs')).scenarioSelftest({ stories, corpus, texts, ev, results, red, allChecks, evaluateAll, core });
  if (red) { console.error('RED: scenario gate'); process.exit(1); }
  console.log('GREEN: scenario gate');
}
if (import.meta.url === `file://${process.argv[1]}`) main();
