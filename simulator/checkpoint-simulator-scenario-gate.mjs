#!/usr/bin/env node
/*
 * checkpoint-simulator-scenario-gate.mjs — executable story suite over the
 * checkpoint core, plus the page smoke.
 *
 * Fresh on every run:
 *   1. imports the core module (the same file whose slices the build
 *      script inlines byte-for-byte into the page; step 7 proves that) and
 *      the Lean corpus (parsed refusing lossy number literals);
 *   2. loads every scenario in checkpoint-simulator-scenarios/ — exactly the
 *      played stories (fifteen numbers, the retired ones without a scenario), each replayed step by step through the core's
 *      session with the corpus as T7's oracle: refusal reasons, post-states,
 *      flows, the consumer verdict and the set of theorems each step exhibits
 *      are compared with the scenario's expectations, and EVERY theorem
 *      property must hold on every step (exhibited or not);
 *   3. requires every refusal reason the core can produce to be asserted
 *      by a scenario step or by the system generator, and every reason to
 *      have a story-vocabulary explanation;
 *   4. exact Nat: every boundary (params, actions, states, evidence, slots,
 *      JSON, UI parsing) refuses by name anything that is not a safe
 *      non-negative integer, and arithmetic at and beyond 2^53 is refused
 *      rather than rounded — a core that rounds must redden T6/T14;
 *   5. local session frames: a seeded generator drives several AIDs through
 *      random actions and evidence; every theorem holds on every transition
 *      and T8 (registry inclusion, no duplicates, state membership) is
 *      exhibited on every accepted transition;
 *   6. the story reconciliation: every "chain checks" clause extracted from
 *      M1-STORIES.md is classified in checkpoint-simulator-clauses.json as a
 *      Lean guard (whose file:line contains its token), an omission, or an
 *      overrule; an unclassified fragment is RED; every distinctive clause
 *      names a scenario step that exercises it (the coverage matrix);
 *   7. runs checkpoint-simulator-build.mjs --check (a stale or forked
 *      inlined copy, or a stale docs/ copy, is RED);
 *   8. loads the page under a minimal DOM with real event/value semantics
 *      (checkpoint-simulator-minidom.mjs) and drives the controls it
 *      asserts, then loads it with ?selftest=1 and requires PASS;
 *   9. prints a table and exits non-zero on anything.
 *
 * Usage:
 *   node simulator/checkpoint-simulator-scenario-gate.mjs               # production
 *   node simulator/checkpoint-simulator-scenario-gate.mjs --matrix      # also print the coverage matrix
 *   node simulator/checkpoint-simulator-scenario-gate.mjs --selftest    # negative controls
 *   node simulator/checkpoint-simulator-selftest-parts.mjs              # the same, in parts side by side
 *   node simulator/checkpoint-simulator-scenario-gate.mjs --clauses-md  # print the reconciliation table
 *
 * --selftest proves the gate can fail for the right reason: a scenario
 * with a flipped expectation; a guard flipped in the core (rotation without
 * poisoned); a lying T6 property; a page without its picker; a core that
 * rounds at 2^53; a wrong top-up transition that T7 must catch against the
 * Lean cell; a registry that drops an unrelated AID (T8); a transition that
 * reads W (T9); a clause dropped from the reconciliation; a guard anchor
 * whose line no longer holds its token; a distinctive scenario step
 * dropped — each RED for its intended reason — then GREEN.
 */

import { readFileSync, writeFileSync, readdirSync, mkdtempSync, mkdirSync, rmSync, cpSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';
import { convictionFixture } from './checkpoint-conviction.mjs';
import { sampleConviction } from './attestation.mjs';
import { SYSTEM_THEOREMS, systemProperties } from './checkpoint-system-properties.mjs';
import { createWindow } from './checkpoint-simulator-minidom.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
import { countControls, each, executedAll, loopControls } from './gate-counts.mjs';
import { controlsOf } from './gate-count-controls.mjs';
import { roster, share, listProblems } from './checkpoint-simulator-selftest-roster.mjs';
const argPath = flag => { const i = process.argv.indexOf(flag); return i >= 0 && process.argv[i + 1] ? process.argv[i + 1] : null; };
const CORE = argPath('--core') || join(HERE, 'checkpoint-simulator-core.mjs');
const HTML = argPath('--html') || join(HERE, 'checkpoint-simulator.html');
const SCENARIOS = argPath('--scenarios') || join(HERE, 'checkpoint-simulator-scenarios');
const CLAUSES = argPath('--clauses') || join(HERE, 'checkpoint-simulator-clauses.json');
const CORPUS = join(HERE, 'checkpoint-simulator-corpus.json');
const STORIES = join(HERE, 'M1-STORIES.md');
const LEAN_ROOT = argPath('--lean-root') || join(HERE, '..');
const BUILD = join(HERE, 'checkpoint-simulator-build.mjs');
const TEMPLATE_TOOL = join(HERE, 'page-template.mjs');
const TEMPLATE_DIR = join(HERE, 'page-template');
// the story register keeps every number; a retired story (its disposition in
// checkpoint-story-migration.json) has no scenario and no checked clause
const MIGRATION = join(HERE, 'checkpoint-story-migration.json');
const STORY_NUMBERS = JSON.parse(readFileSync(MIGRATION, 'utf8')).stories.map(s => s.story);
const RETIRED = new Set(JSON.parse(readFileSync(MIGRATION, 'utf8')).stories.filter(s => s.retired).map(s => s.story));
const PLAYED = STORY_NUMBERS.filter(n => !RETIRED.has(n));

/* --- one scenario: the core's own checker (shared with the page's selftest) --- */

function runScenario(core, sc, file, corpus) {
  const r = core.checkScenario(sc, file, corpus);
  // the timeline searched for distinctive steps and clause ties spans every branch
  const timeline = [...r.timeline, ...r.forks.flatMap(fk => fk.timeline.map(t => ({ ...t, fork: fk.id })))];
  return { problems: r.problems, asserted: new Set(r.asserted), exhibitedIds: new Set(r.exhibited), stepsRun: r.stepsRun, timeline, forks: r.forks.length };
}

/* --- exact Nat ------------------------------------------------------------ */

function checkExactNat(core, corpus) {
  const problems = [], asserted = new Set();
  const P = { D: 10, B: 5, P: 2, W: 3 };
  const bads = [2 ** 53, 2 ** 53 + 2, 2 ** 60, -1, 1.5, '5', NaN, Infinity, null, undefined, true];
  const live = (over = {}) => ({ checkpointLive: { l: { sn: 1, epoch: 1, poisoned: false, frozen: false, bornAt: 0, refundTo: 7, pool: 4, toppedUp: false, ...over } } });
  const LIVE = ['sn', 'epoch', 'bornAt', 'refundTo', 'pool'];
  const pendingSt = (over = {}) => ({ checkpointConvicted: { h: { epoch: 1, sn: 1, ...over } } });
  const EV_SHAPES = { rotationTo: [1, 1, 2], depositAuthorized: [2], quorum: [1], duplicityAt: [1, 1] };
  const EV_NAT = { rotationTo: [0, 1, 2], depositAuthorized: [0], quorum: [0], duplicityAt: [0, 1] };   // the Nat entries of each row
  // an action that consults each predicate from live(), and one that consults none
  const CONSULTING = { rotationTo: { rotate: { "sn'": 2, op: 'keep', payee: 1 } }, depositAuthorized: { rotate: { "sn'": 2, op: 'deposit', payee: 1 } }, quorum: 'poison', duplicityAt: { convict: { payee: 1, commitment: core.commitmentFor(live().checkpointLive.l, 1, 0) } } };
  const NOP = { topUp: { x: 2 } };
  const okEnv = core.envAdd(core.envAdd(core.emptyEnv(), { quorum: [1] }), { rotationTo: [1, 1, 2] });
  // A scenario selector stays present throughout. Only the raw observed spend changes.
  const acceptedMint = core.step(P, okEnv, CONSULTING.rotationTo, 2, live());
  if (!acceptedMint.ok) problems.push('positive advance mint refused');
  for (const [name, change] of each('advance observations the step must refuse', [
    ['held only', row => {row.transaction.outputs = [{assets: row.transaction.mint}]; row.transaction.mint = [];}],
    ['wrong quantity', row => {row.transaction.mint[0][1] = 2;}],
    ['another kind', row => {row.transaction.mint[0][0].name++;}],
    ['another relying script', row => {row.transaction.mint[0][0].name += 8;}],
    ['another reference', row => {row.input.index++; row.transaction.spent = [row.input];}],
  ])) {
    const changed = structuredClone(okEnv);
    change(changed.mintTransactions.advances.find(row => row.kind === 'advance').observation);
    if (core.step(P, changed, CONSULTING.rotationTo, 2, live()).reason !== 'no-witnessed-rotation')
      problems.push('advance accepted ' + name);
  }
  const got = r => (r.ok ? 'ok' : r.reason + (r.field !== undefined ? '/' + r.field : ''));
  // the entry point must refuse by name, with the offending field, before evaluating anything
  // an entry point that throws on a corrupted input has not refused it by name
  const call = thunk => { try { return thunk(); } catch (e) { return { ok: false, reason: 'THREW', verdict: 'THREW', field: String(e && e.message).slice(0, 80) }; } };
  const refusal = (what, thunk, reason, field) => {
    const r = call(thunk);
    if (r.ok || r.reason !== reason || r.field !== field) problems.push(`${what}: expected ${reason}/${field}, got ${got(r)}`);
    else asserted.add(reason);
  };
  const verdict = (what, thunk, want, field) => {
    const v = call(thunk);
    if (v.ok || v.verdict !== want || v.field !== field) problems.push(`${what}: expected verdict ${want}/${field}, got ${v.ok ? 'consumable' : v.verdict + '/' + v.field}`);
  };
  for (const v of each('values that are not natural numbers', bads)) {
    const tag = typeof v === 'string' ? JSON.stringify(v) : String(v);
    if (core.isNat(v)) problems.push(`isNat accepts ${tag}`);
    for (const k of each('parameters a bad value is put in', ['D', 'B', 'P', 'W'])) if (core.validateParams({ ...P, [k]: v }) === null) problems.push(`params accept ${k}=${tag}`);
    const actions = [{ register: { refund: v, pool0: 1 } }, { register: { refund: 1, pool0: v } }, { rotate: { "sn'": v, op: 'keep', payee: 1 } },
      { rotate: { "sn'": 2, op: 'keep', payee: v } }, { freeze: { "sn'": v, payee: 1 } },
      { freeze: { "sn'": 2, payee: v } }, { topUp: { x: v } }, { convict: { payee: v, commitment: core.commitmentFor(live().checkpointLive.l, 3, 0) } },
      { convict: { payee: 3, commitment: { ...core.commitmentFor(live().checkpointLive.l, 3, 0), expiresAt: v } } }];
    for (const a of each('actions a bad value is put in', actions)) {
      const n = core.normalizeAction(a);
      if (n.ok || n.reason !== 'invalid-nat') problems.push(`action ${JSON.stringify(a)} not refused invalid-nat (got ${n.ok ? 'ok' : n.reason})`);
      const r = core.step(P, core.emptyEnv(), a, 1, a.register ? 'keyUnknown' : live());
      if (r.ok || r.reason !== 'invalid-nat') problems.push(`step ${JSON.stringify(a)} not refused invalid-nat`);
    }
    let threw = false; try { core.envAdd(core.emptyEnv(), { rotationTo: [1, 1, v] }); } catch (e) { threw = true; }
    if (!threw) problems.push(`evidence row accepts ${tag}`);
    const s = core.newSession(P);
    if (core.setSlot(s, v).ok) problems.push(`setSlot accepts ${tag}`);
    refusal(`attempt at slot ${tag}`, () => core.attempt(s, { register: { refund: 1, pool0: 2 } }, v).record, 'invalid-nat', 'slot');
    refusal(`step at now=${tag}`, () => core.step(P, core.emptyEnv(), NOP, v, live()), 'invalid-nat', 'now');
    refusal(`replay from t0=${tag}`, () => core.replay(P, okEnv, v, live(), []), 'invalid-nat', 't0');
    refusal(`replay of a step at slot ${tag}`, () => core.replay(P, okEnv, 0, live(), [[v, NOP]]), 'invalid-nat', 'slot');
    verdict(`consumable at now=${tag}`, () => core.consumable(P, v, live()), 'invalid-nat', 'now');
    // ---- the real boundary: every entry point that takes a state refuses a
    // live datum with one corrupted field, whatever the action would have done
    for (const f of each('live datum fields corrupted', LIVE)) {
      const st = live({ [f]: v });
      refusal(`step topUp 2 on a live state with ${f}=${tag}`, () => core.step(P, okEnv, NOP, 1, st), 'invalid-nat', f);
      refusal(`step poison on a live state with ${f}=${tag}`, () => core.step(P, okEnv, 'poison', 1, st), 'invalid-nat', f);
      refusal(`replay from a live state with ${f}=${tag}`, () => core.replay(P, okEnv, 0, st, [[1, NOP]]), 'invalid-nat', f);
      refusal(`replay with no steps from a live state with ${f}=${tag}`, () => core.replay(P, okEnv, 0, st, []), 'invalid-nat', f);
      verdict(`consumable on a live state with ${f}=${tag}`, () => core.consumable(P, 5, st), 'invalid-nat', f);
      // the system step, on the played AID and on another AID
      refusal(`attempt topUp 2 on the played AID with ${f}=${tag}`, () => core.attempt({ ...core.newSession(P), state: st, leaves: { 1: 'live' } }, NOP, 0).record, 'invalid-nat', f);
      refusal(`attempt topUp 2 on AID 2 with ${f}=${tag}`, () => core.attempt({ ...core.newSession(P), others: { 2: st }, leaves: { 2: 'live' } }, NOP, 0, 2).record, 'invalid-nat', f);
    }
    for (const f of each('convicted datum fields corrupted', ['epoch', 'sn'])) {
      const pk = pendingSt({ [f]: v });
      refusal(`step convict on a pending state with ${f}=${tag}`, () => core.step(P, okEnv, { convict: { payee: 3, commitment: core.commitmentFor(live().checkpointLive.l, 3, 0) } }, 1, pk), 'invalid-nat', f);
      refusal(`step topUp on a pending state with ${f}=${tag} (before checkpoint-convicted)`, () => core.step(P, okEnv, NOP, 1, pk), 'invalid-nat', f);
      refusal(`replay with no steps from a pending state with ${f}=${tag}`, () => core.replay(P, okEnv, 0, pk, []), 'invalid-nat', f);
      verdict(`consumable on a pending state with ${f}=${tag}`, () => core.consumable(P, 5, pk), 'invalid-nat', f);
      refusal(`attempt topUp on a pending AID with ${f}=${tag}`, () => core.attempt({ ...core.newSession(P), state: pk, leaves: { 1: 'keyActive' } }, NOP, 0).record, 'invalid-nat', f);
    }
    // ---- every entry point that takes an evidence table refuses a corrupted
    // entry of any predicate, whether or not the action consults it
    for (const k of each('evidence kinds corrupted', Object.keys(EV_SHAPES))) for (const j of each('entries of an evidence row corrupted', EV_NAT[k])) {
      const row = EV_SHAPES[k].slice(); row[j] = v;
      const env = { ...core.emptyEnv(), [k]: [row] };
      const field = `${k}[0][${j}]`;
      refusal(`step topUp 2 (consults nothing) with evidence ${field}=${tag}`, () => core.step(P, env, NOP, 1, live()), 'invalid-nat', field);
      refusal(`step ${core.canon(CONSULTING[k])} (consults ${k}) with evidence ${field}=${tag}`, () => core.step(P, env, CONSULTING[k], 1, live()), 'invalid-nat', field);
      refusal(`register from keyUnknown with evidence ${field}=${tag}`, () => core.step(P, env, { register: { refund: 1, pool0: 2 } }, 1, 'keyUnknown'), 'invalid-nat', field);
      refusal(`replay with evidence ${field}=${tag}`, () => core.replay(P, env, 0, live(), [[1, NOP]]), 'invalid-nat', field);
      refusal(`replay with no steps with evidence ${field}=${tag}`, () => core.replay(P, env, 0, live(), []), 'invalid-nat', field);
      refusal(`attempt topUp 2 with session evidence ${field}=${tag}`, () => core.attempt({ ...core.newSession(P), state: live(), registry: [1], env }, NOP, 0).record, 'invalid-nat', field);
    }
    // ---- the trace verifier: a corpus carrying a corrupted state or table is refused by name
    if (corpus) {
      const mutate = (edit, what, field) => {
        const c2 = structuredClone(corpus); edit(c2);
        let rs;
        try { rs = core.checkCorpus(c2).reasons; } catch (e) { problems.push(`checkCorpus on a corpus with ${what}=${tag} threw instead of refusing by name: ${e.message}`); return; }
        if (!rs.some(r => r.includes('invalid-nat') && r.includes(field))) problems.push(`checkCorpus on a corpus with ${what}=${tag}: no invalid-nat/${field} reason among ${rs.length} (${rs.slice(0, 2).join(' | ')})`);
      };
      const si = corpus.grid.states.findIndex(s => core.stateKind(s) === 'checkpointLive');
      mutate(c => { c.grid.states[si].checkpointLive.l.pool = v; }, `grid state ${si} pool`, 'pool');
      mutate(c => { c.grid.envs[0].duplicityAt = [[1, v]]; }, 'grid env 0 duplicityAt[0][1]', 'duplicityAt[0][1]');
      mutate(c => { c.traces[0].env.quorum = [[v]]; }, 'trace 0 quorum[0][0]', 'quorum[0][0]');
      mutate(c => { const st = c.traces[0].steps.find(s => core.stateKind(s.input) === 'checkpointLive'); st.input.checkpointLive.l.sn = v; }, 'trace 0 input sn', 'sn');
      mutate(c => { const st = c.stories[0].steps.find(s => core.stateKind(s.input) === 'checkpointLive'); st.input.checkpointLive.l.bornAt = v; }, 'story cell input bornAt', 'bornAt');
      mutate(c => { c.stories[0].steps[0].env.rotationTo = [[0, 0, v]]; }, 'story cell env rotationTo[0][2]', 'rotationTo[0][2]');
      // results, not only inputs: a Lean-side post-state or flow beyond the bound is a refusal, not a parity difference
      const applied = corpus.grid.cells.find(c => c.result && core.stateKind(c.result.state) === 'checkpointLive');
      mutate(c => { c.grid.cells.find(x => x.s === applied.s && x.a === applied.a && x.e === applied.e).result.state.checkpointLive.l.pool = v; }, 'grid cell result state pool', 'pool');
      mutate(c => { c.grid.cells.find(x => x.s === applied.s && x.a === applied.a && x.e === applied.e).result.flow.poolIn = v; }, 'grid cell result flow poolIn', 'poolIn');
      mutate(c => { const st = c.traces[0].steps.find(s => s.result && core.stateKind(s.result.state) === 'checkpointLive'); st.result.state.checkpointLive.l.pool = v; }, 'trace result state pool', 'pool');
      mutate(c => { const st = c.stories[0].steps.find(s => s.result && core.stateKind(s.result.state) === 'checkpointLive'); st.result.state.checkpointLive.l.bornAt = v; }, 'story cell result state bornAt', 'bornAt');
      mutate(c => { const st = c.grid.states.find(s => core.stateKind(s) === 'checkpointConvicted'); st.checkpointConvicted.h.sn = v; }, 'grid pending state sn', 'sn');
      mutate(c => { c.grid.actions[0] = { topUp: { x: v } }; }, 'grid action x', 'x');
      mutate(c => { c.grid.now = v; }, 'grid now', 'now');
      mutate(c => { c.grid.consumable[0].now = v; }, 'grid consumability probe now', 'now');
    }
  }
  // ---- shapes that are not a state / not a table are refused by name too
  // exactly one Lean constructor, nothing beside it, nothing extra inside its wrapper
  const shapes = [[{ bogus: 1 }, 'bogus'], [null, 'state'], ['absentt', 'state'], ['convictedd', 'state'], [{}, 'state'], [{ checkpointLive: { l: null } }, 'l'], [{ checkpointLive: { l: { ...live().checkpointLive.l, poisoned: 'no' } } }, 'poisoned'], [{ checkpointLive: { l: { ...live().checkpointLive.l, frozen: 0 } } }, 'frozen'],
    [{ ...live(), extra: true }, 'extra'], [{ ...live(), checkpointConvicted: { h: { epoch: 1, sn: 1 } } }, 'checkpointConvicted'], [{ checkpointLive: { l: live().checkpointLive.l, extra: true } }, 'checkpointLive.extra'],
    [{ checkpointConvicted: { h: { epoch: 1, sn: 1 } }, checkpointLive: { l: live().checkpointLive.l } }, 'checkpointLive'], [{ checkpointLive: 'l' }, 'checkpointLive'], [{ checkpointConvicted: [1, 1] }, 'checkpointConvicted'], [{ checkpointConvicted: { h: null } }, 'h'], [{ checkpointConvicted: { h: { epoch: 1, sn: 1 }, extra: true } }, 'checkpointConvicted.extra'],
    [{ checkpointLive: { l: { ...live().checkpointLive.l, extra: 1 } } }, 'extra'], [{ checkpointConvicted: { h: { epoch: 1, sn: 1, extra: 0 } } }, 'extra'], [{ parked: { h: { epoch: 1, sn: 1 } } }, 'parked'], [{ keyTerminal: {} }, 'keyTerminal']];
  for (const [st, field] of each('values that are not a state', shapes)) {
    refusal(`step on non-state ${core.canon(st)}`, () => core.step(P, okEnv, NOP, 1, st), 'invalid-state', field);
    refusal(`replay from non-state ${core.canon(st)}`, () => core.replay(P, okEnv, 0, st, []), 'invalid-state', field);
    verdict(`consumable on non-state ${core.canon(st)}`, () => core.consumable(P, 5, st), 'invalid-state', field);
    refusal(`attempt on non-state ${core.canon(st)}`, () => core.attempt({ ...core.newSession(P), state: st, leaves: { 1: 'keyActive' } }, NOP, 0).record, 'invalid-state', field);
  }
  const tables = [[null, 'env'], [[], 'env'], [{ ...core.emptyEnv(), bogus: [] }, 'bogus'], [{ ...core.emptyEnv(), quorum: 'x' }, 'quorum'], [{ ...core.emptyEnv(), intentAuthorized: [] }, 'intentAuthorized'], [{ ...core.emptyEnv(), depositAuthorized: [[1, 2]] }, 'depositAuthorized[0]'],
    [{ ...core.emptyEnv(), quorum: [[1, 2]] }, 'quorum[0]'], [{ ...core.emptyEnv(), rotationTo: [[1, 1]] }, 'rotationTo[0]'], [{ ...core.emptyEnv(), duplicityAt: [1] }, 'duplicityAt[0]']];
  for (const [env, field] of each('values that are not an evidence table', tables)) {
    refusal(`step under non-table ${core.canon(env)}`, () => core.step(P, env, NOP, 1, live()), 'invalid-evidence', field);
    refusal(`register under non-table ${core.canon(env)}`, () => core.step(P, env, { register: { refund: 1, pool0: 2 } }, 1, 'keyUnknown'), 'invalid-evidence', field);
    refusal(`replay under non-table ${core.canon(env)}`, () => core.replay(P, env, 0, live(), []), 'invalid-evidence', field);
    refusal(`attempt under non-table ${core.canon(env)}`, () => core.attempt({ ...core.newSession(P), state: live(), registry: [1], env }, NOP, 0).record, 'invalid-evidence', field);
  }
  refusal('replay of a non-list', () => core.replay(P, okEnv, 0, live(), 'x'), 'invalid-action', 'list');
  // the refund address is fixed at registration: a rotation has no address to name
  refusal('a rotation naming a refund address', () => core.step(P, okEnv, { rotate: { "sn'": 2, op: 'keep', payee: 1, "refund'": 1 } }, 1, live()), 'invalid-action', "refund'");
  refusal('replay of a non-pair entry', () => core.replay(P, okEnv, 0, live(), [[1, NOP, 2]]), 'invalid-action', 'list[0]');
  verdict('consumable under a zero bond', () => core.consumable({ ...P, D: 0 }, 5, live()), 'invalid-params', 'D must be positive');
  // a boundary refusal exhibits no theorem: T5 / T8 / T12 must not read a non-state as a refused-with-evidence step
  const brec = call(() => core.attempt({ ...core.newSession(P), state: live({ sn: 2 ** 53 }), registry: [1], env: { ...core.emptyEnv(), duplicityAt: [[1, 2 ** 53]] } }, { convict: { payee: 1, commitment: core.commitmentFor(live().checkpointLive.l, 1, 0) } }, 0).record);
  if (!brec.theorems || !brec.lamps) {
    problems.push("boundary conviction produced no theorem report: " + got(brec));
  } else {
    const bviol = [...each.noting('theorems of the boundary-refused conviction', Object.keys(brec.theorems), problems)].filter(id => !brec.theorems[id].holds);
    if (bviol.length) problems.push('a boundary-refused conviction violates ' + bviol.join(','));
    if ([...each.noting('lamps of the boundary-refused conviction', Object.keys(brec.lamps), problems)].some(id => id !== 'T9' && brec.lamps[id].exhibited)) problems.push('a boundary-refused step exhibits ' + Object.keys(brec.lamps).filter(id => brec.lamps[id].exhibited).join(','));
  }
  // arithmetic at the bound: refused by name, never rounded
  const M = core.MAX_NAT;
  const hp = { D: 1, B: 1, P: 0, W: 0 };
  const top = core.step(hp, core.emptyEnv(), { topUp: { x: 1 } }, 0, live({ pool: M }));
  if (top.ok || top.reason !== 'invalid-nat' || top.field !== 'pool') problems.push('topUp 1 on a pool of 2^53 − 1 was not refused invalid-nat/pool: ' + JSON.stringify(top));
  const top2 = core.step(hp, core.emptyEnv(), { topUp: { x: 1 } }, 0, live({ pool: M - 1 }));
  if (!top2.ok || top2.state.checkpointLive.l.pool !== M) problems.push('topUp 1 on a pool of 2^53 − 2 did not give 2^53 − 1 exactly');
  const env = core.envAdd(core.emptyEnv(), { rotationTo: [M, 1, 2] });
  const rot = core.step(hp, env, { rotate: { "sn'": 2, op: 'keep', payee: 1 } }, 0, live({ epoch: M }));
  if (rot.ok || rot.reason !== 'invalid-nat' || rot.field !== 'epoch') problems.push('rotation from epoch 2^53 − 1 was not refused invalid-nat/epoch: ' + JSON.stringify(rot));
  if (core.natAdd(M, 1) !== null || core.natAdd(M - 1, 1) !== M || core.natAdd(2 ** 52, 2 ** 52) !== null) problems.push('natAdd is not exact at the bound');
  // a state beyond the bound forced past validation: the step must refuse, and if a
  // core ever applied it the theorem checkers must see the lost increment
  const huge = 2 ** 53;
  const forced = { ...core.newSession(hp), state: live({ pool: huge }) };
  const fr = core.attempt(forced, { topUp: { x: 1 } }, 0).record;
  if (fr.ok) {
    problems.push(`a pool of 2^53 accepted a top-up (pool after: ${fr.state.checkpointLive.l.pool})` +
      (fr.lamps.T6.holds && fr.lamps.T14.holds ? ' and T6/T14 did not notice the precision loss' : ' — T6/T14 flagged it: ' + [...fr.lamps.T6.notes, ...fr.lamps.T14.notes].join('; ')));
  } else if (fr.reason !== 'invalid-nat') problems.push('a pool of 2^53 was refused for a reason other than invalid-nat: ' + fr.reason);
  // JSON and UI parsing
  if (!core.lossyJsonNumbers('[9007199254740993, {"a": 18014398509481985}]').length) problems.push('lossyJsonNumbers misses integers beyond 2^53');
  if (core.lossyJsonNumbers('[9007199254740991, -5, 2.5, 0, "x 99999999999999999999"]').length) problems.push('lossyJsonNumbers flags exact literals or strings');
  let thrown = false; try { core.parseJsonExact('{"x": 9007199254740993}'); } catch (e) { thrown = true; }
  if (!thrown) problems.push('parseJsonExact accepted a lossy literal');
  for (const [s, want] of each('decimal strings parsed', [['9007199254740992', null], ['9007199254740991', M], ['-1', null], ['1e3', null], ['1.0', null], ['', null], ['12', 12], ['007', 7], ['99999999999999999999', null]]))
    if (core.parseNat(s) !== want) problems.push(`parseNat(${JSON.stringify(s)}) = ${core.parseNat(s)}, expected ${want}`);
  return { problems, boundaries: bads.length, asserted };
}

/* --- the system level: several AIDs, random actions, every theorem ------ */

function prng(seed) { let x = seed >>> 0 || 1; return () => { x ^= x << 13; x >>>= 0; x ^= x >>> 17; x ^= x << 5; x >>>= 0; return x / 4294967296; }; }

function checkLocalSessions(core, corpus) {
  const problems = [];
  const P = { D: 1000, B: 5, P: 2, W: 10 };
  const asserted = new Set();
  let accepted = 0, refused = 0, t8Shown = 0, nonRegisterShown = 0, transitions = 0, distinctRegistered = 0;
  let othersFound = 0, othersCompared = 0;
  const aid = 12, payee = 7;
  const selected = core.seed(core.newSession(P, {aid, corpus}), core.checkpointLive({
    epoch: 1, sn: 1, pool: 4, bornAt: 0, refundTo: 6, frozen: false, poisoned: false, toppedUp: false}));
  const fixture = convictionFixture(aid, 1, 1);
  const action = {convict: {payee, commitment: core.commitmentFor(selected.state.checkpointLive.l, payee, 0, aid)}};
  const evidence = core.addEvidence(selected, {duplicityAt: [1, 1]});
  const recorded = {...evidence.env, mintTransactions: {advances: [], convictions: [sampleConviction(fixture.output, aid)]}};
  const compareSession = env => core.attempt({...selected, env, envAll: env}, action, 2).record;
  const acceptedRecord = compareSession(recorded);
  const replayed = core.replay(P, recorded, 0, selected.state, [[2, action]], aid);
  if (!replayed.ok || core.canon(replayed.state) !== core.canon(acceptedRecord.state))
    problems.push('selected AID 12: replay must reach the same pending checkpoint as the session');
  if (!acceptedRecord.ok || !acceptedRecord.state.checkpointConvicted ||
      !acceptedRecord.theorems.T5_convict_enabled.exhibited || [...each.noting('theorems of the recorded conviction', Object.values(acceptedRecord.theorems), problems)].some(t => !t.holds))
    problems.push('selected AID 12: matching recorded conviction must reach checkpoint convicted with its theorem checks: ' + (acceptedRecord.reason || 'theorem mismatch'));
  if (core.canon(evidence.env) !== core.canon(recorded) || core.canon(evidence.envAll) !== core.canon(recorded))
    problems.push('selected AID 12: adding evidence must record the conviction at 106#0 in the current and accumulated tables');
  const wrong = {...recorded, mintTransactions: {...recorded.mintTransactions,
    convictions: [sampleConviction(convictionFixture(0, 1, 1).output, 0)]}};
  if (compareSession(wrong).reason !== 'no-duplicity-proof') problems.push('selected AID 12: a different output supplied the conviction');
  for (const run of each('seeded session runs', Array.from({ length: 24 }, (_, n) => n))) {
    const rnd = prng(0x9e3779b9 + run * 7919);
    const pick = arr => arr[Math.floor(rnd() * arr.length)];
    let s = core.newSession(P, { corpus });
    let slot = 0;
    for (const i of each('transitions of a seeded run', Array.from({ length: 40 }, (_, n) => n))) {
      const aid = pick([1, 2, 3, 4]);
      const st = core.stateOfAid(s, aid);
      const l = core.liveOf(st);
      const e = l ? l.epoch : 0, sn = l ? l.sn : 0;
      // evidence arrives at random, for this AID's current epoch and sequence
      if (rnd() < 0.5) s = core.addEvidence(s, pick([{ rotationTo: [e, sn, sn + 1] }, { quorum: [e] }, { duplicityAt: [e, sn] }, { depositAuthorized: [e + 1] }, { rotationTo: [e, sn, sn + 2] }]), aid);
      if (rnd() < 0.1) for (const k of core.EV_KINDS) for (const row of s.env[k].slice()) if (rnd() < 0.3) s = core.removeEvidence(s, { [k]: row });
      let action;
      if (core.stateKind(st) === 'keyUnknown' && rnd() < 0.7) action = { register: { refund: pick([1, 4, 6]), pool0: Math.floor(rnd() * 12) } };
      else action = pick([
        { rotate: { "sn'": pick([sn + 1, sn, sn + 2]), op: pick(core.BOND_OPS), payee: pick([1, 2, 4]) } },
        'poison', { freeze: { "sn'": sn + 1, payee: 2 } }, { topUp: { x: Math.floor(rnd() * 5) } },
        { convict: { payee: pick([3, 3, 4]), commitment: core.commitmentFor(l || { sn: 0, epoch: 0, poisoned: false, frozen: false, bornAt: 0, refundTo: 1, pool: 0, toppedUp: false }, 3, slot + pick([-1, 0, 1]), aid) } },
        { register: { refund: 6, pool0: 1 } },
      ]);
      slot += Math.floor(rnd() * 4);
      const before = s;
      const out = core.attempt(s, action, slot, aid);
      s = out.session;
      const rec = out.record;
      transitions++;
      if (rec.ok) accepted++; else { refused++; asserted.add(rec.reason); }
      const th = rec.lamps;
      const failing = [...each.noting('lamps of a session transition', Object.keys(th), problems)].filter(id => !th[id].holds);
      if (failing.length) problems.push(`system run ${run} step ${i} (aid ${aid}, ${core.canon(action)}): theorem VIOLATED: ` + failing.map(id => id + ' (' + th[id].notes.join('; ') + ')').join(' · '));
      if (rec.ok) {
        t8Shown++; if (rec.kind !== 'register') nonRegisterShown++;
        // the first transitions of a run have no other identity yet, so these are counted over all runs
        const others = Object.keys(before.leaves).filter(other => Number(other) !== aid);
        othersFound += others.length;
        for (const other of others) { othersCompared++; if (core.canon(before.leaves[other]) !== core.canon(s.leaves[other])) problems.push('local session frame: another AID leaf changed'); }
      }
    }
    // the registry equals the set of AIDs ever registered in this run, no duplicates
    const everRegistered = new Set(s.records.filter(r => r.ok && r.kind === 'register').map(r => r.aid));
    const leafed = Object.keys(s.leaves).map(Number).filter(a => s.leaves[a] !== 'keyUnknown');
    if (leafed.length !== everRegistered.size || ![...each.noting('registered AIDs looked for among the leaves', [...everRegistered], problems)].every(a => leafed.includes(a))) problems.push(`system run ${run}: leaves ${JSON.stringify(leafed)} ≠ AIDs registered ${JSON.stringify([...everRegistered])}`);
    for (const a of each('leaves compared with their states', leafed)) if (core.canon(s.leaves[a]) !== core.canon(core.leafOf(core.stateOfAid(s, a)))) problems.push(`system run ${run}: leaf of AID ${a} disagrees with its state`);
    distinctRegistered += everRegistered.size;

  }
  problems.push(...executedAll('other leaves compared after a transition', othersFound, othersCompared));
  if (accepted < 180) problems.push(`system generator accepted only ${accepted} transitions`);
  if (nonRegisterShown < 100) problems.push(`system generator exhibited T8 on only ${nonRegisterShown} non-registration transitions`);
  if (distinctRegistered < 48) problems.push(`system generator registered only ${distinctRegistered} AIDs over the runs`);
  return { problems: problems.slice(0, 13), transitions, accepted, refused, t8Shown, nonRegisterShown, asserted };
}

/* --- the Lean source, by declaration span ------------------------------- */

// leanSpans(files) → Map name → {file, from, to, text}: every top-level
// declaration (theorem/def/inductive/structure/abbrev/instance) runs from its
// line to the line before the next column-0 declaration, doc comment, section
// or `end`; every constructor of an inductive (`  | name`) is `Inductive.name`
// and runs to the line before the next constructor or its doc comment. Doc
// comments are not part of a span: an anchor must be code.
const TOP = /^(theorem|def|inductive|structure|abbrev|instance)\s+([^\s(:{]+)/;
const TOP_END = /^(theorem|def|inductive|structure|abbrev|instance|namespace|end|open|section|\/-|#)/;
function leanSpanList(files) {
  const list = [];
  for (const [file, text] of Object.entries(files)) {
    const lines = text.split('\n');
    const put = (name, from, to) => list.push({ name, file, from: from + 1, to: to + 1, text: lines.slice(from, to + 1).join('\n') });
    for (let i = 0; i < lines.length; i++) {
      const m = lines[i].match(TOP);
      if (!m) continue;
      let j = i + 1;
      while (j < lines.length && !TOP_END.test(lines[j])) j++;
      put(m[2], i, j - 1);
      if (m[1] === 'inductive') {
        let c = -1, cname = null;
        const close = k => { if (c >= 0) put(m[2] + '.' + cname, c, k); };
        for (let k = i + 1; k <= j - 1; k++) {
          const cm = lines[k].match(/^  \| (\S+)/);
          if (cm) { close(k - 1); c = k; cname = cm[1]; }
          else if (/^  \/--/.test(lines[k])) { close(k - 1); c = -1; }
        }
        close(j - 1);
      }
      i = j - 1;
    }
  }
  return list;
}
function leanSpans(files) {
  const spans = new Map();
  for (const s of leanSpanList(files)) spans.set(s.name, s);
  return spans;
}
// binders(span) → {name: typeText} for every `(name : type)` binder in a span
function binders(span) {
  const out = {};
  const re = /\(([A-Za-z_][A-Za-z0-9_']*)\s*:\s*/g;
  let m;
  while ((m = re.exec(span.text))) {
    let depth = 1, k = re.lastIndex;
    while (k < span.text.length && depth) { if (span.text[k] === '(') depth++; else if (span.text[k] === ')') depth--; k++; }
    out[m[1]] = span.text.slice(re.lastIndex, k - 1).replace(/\s+/g, ' ').trim();
  }
  // structure fields: `  name : type` lines (Params.hD : 0 < D)
  for (const line of span.text.split('\n')) { const f = line.match(/^  ([A-Za-z_][A-Za-z0-9_']*)\s*:\s*(.+)$/); if (f && out[f[1]] === undefined) out[f[1]] = f[2].trim(); }
  return out;
}
// groups(text) → the balanced groups and words of a Lean expression
function groups(text) {
  const out = []; let i = 0;
  while (i < text.length) {
    const ch = text[i];
    if (/\s/.test(ch)) { i++; continue; }
    if ('({⟨'.includes(ch)) {
      let depth = 0, j = i;
      for (; j < text.length; j++) { if ('({⟨'.includes(text[j])) depth++; else if (')}⟩'.includes(text[j])) { depth--; if (!depth) break; } }
      out.push(text.slice(i, j + 1)); i = j + 1;
    } else { let j = i; while (j < text.length && !/\s/.test(text[j]) && !'({⟨'.includes(text[j])) j++; out.push(text.slice(i, j)); i = j; }
  }
  return out;
}
// constructorParts(span) → {action, input, flow, post, postUpdates} for a Step
// constructor (`Step p env (action) now (input) {flow} (post)`), {input, post}
// for a SysStep constructor, null otherwise; postUpdates lists the datum
// fields a `{ l with … }` post-state sets
function constructorParts(span) {
  const m = span.text.match(/^\s*(Step|SysStep) p env /m);
  if (!m) return null;
  const g = groups(span.text.slice(m.index));
  if (m[1] === 'Step') {
    const [, , , action, , input, flow, post] = g;
    const sp = squash(post || '');
    const upd = /^\(\.checkpointLive \{ l with /.test(sp) ? [...sp.slice(sp.indexOf(' with ') + 6).matchAll(/([A-Za-z_][A-Za-z0-9_']*)\s*:=/g)].map(x => x[1]) : null;
    return { action: action || null, input: input || null, flow: flow && flow.startsWith('{') ? flow : null, post: post || null, postUpdates: upd };
  }
  return { action: null, input: g[3] || null, flow: null, post: g[4] || null, postUpdates: null };
}
const squash = s => String(s).replace(/\s+/g, ' ');
const within = (hay, needle) => squash(hay).includes(squash(needle));
const where = span => `${span.file}:${span.from}-${span.to}`;
function leanFile(leanRoot, rel) {
  try { return { text: readFileSync(join(leanRoot, rel), 'utf8') }; }
  catch (e) { return { error: `cannot read ${rel}: ${e.message}` }; }
}
function theoremInventory(goalsText) {
  return leanSpanList({ g: goalsText }).filter(s => /^theorem\s/.test(s.text)).map(s => s.name);
}
function stepCtorNames(checkpointText) {
  return leanSpanList({ c: checkpointText }).filter(s => s.name.startsWith('Step.') && /^  \| /.test(s.text)).map(s => s.name);
}
function duplicateIdentityProblems(names, label) {
  const n = new Map();
  for (const id of names) n.set(id, (n.get(id) || 0) + 1);
  const problems = [];
  for (const [id, k] of each('identities counted for duplicates', n)) if (k > 1) problems.push(`duplicate ${label} identity ${id}`);
  return problems;
}
// The commitment goals are bound by name, not exhaustively: a step-record row or a system row naming
// one of them must be declared in CheckpointCommitmentGoals.lean. Its other theorems have no
// simulator row, and the report counts them.
const COMMITMENT_STEP_ROWS = ['convict_requires_entitlement', 'commitment_survives_topUp', 'commitment_survives_freeze',
  'commitment_survives_poison', 'rotation_voids_commitment'];
function goalsClasses(leanRoot) {
  const problems = [];
  const goals = leanFile(leanRoot, 'lean/CardanoKeri/CheckpointGoals.lean');
  const chk = leanFile(leanRoot, 'lean/CardanoKeri/Checkpoint.lean');
  const commitment = leanFile(leanRoot, 'lean/CardanoKeri/CheckpointCommitmentGoals.lean');
  if (commitment.error) problems.push(commitment.error);
  if (goals.error) problems.push(goals.error);
  if (chk.error) problems.push(chk.error);
  if (problems.length) return { problems, declared: [], observable: [], proofOnly: [], inversion: [], commitment: { declared: 0, bound: 0 } };
  const commitmentDeclared = theoremInventory(commitment.text);
  if (!commitmentDeclared.length) problems.push('commitment theorem inventory is empty');
  for (const n of each('commitment theorems required by name', COMMITMENT_STEP_ROWS)) if (!commitmentDeclared.includes(n)) problems.push('commitment theorem missing ' + n);
  const commitmentBound = commitmentDeclared.filter(n => COMMITMENT_STEP_ROWS.includes(n) || SYSTEM_THEOREMS.includes(n));
  const checkpointBound = theoremInventory(chk.text).filter(n => SYSTEM_THEOREMS.includes(n));
  const declared = [...theoremInventory(goals.text), ...commitmentBound, ...checkpointBound];
  if (!declared.length) problems.push('theorem inventory is empty');
  problems.push(...duplicateIdentityProblems(declared, 'theorem'));
  if (!declared.some(n => n.includes('.'))) problems.push('theorem inventory has no dotted identity');
  const ctors = stepCtorNames(chk.text);
  if (!ctors.length) problems.push('Step inductive has no constructors');
  problems.push(...duplicateIdentityProblems(ctors, 'Step constructor'));
  const inversion = [...new Set(ctors)].map(n => `${n}_iff`);
  const uniqueDeclared = [...new Set(declared)];
  const proofOnly = uniqueDeclared.filter(n => inversion.includes(n));
  const observable = uniqueDeclared.filter(n => !inversion.includes(n) && !SYSTEM_THEOREMS.includes(n));
  for (const n of each('system theorems required by name', SYSTEM_THEOREMS)) if (!uniqueDeclared.includes(n)) problems.push('system theorem missing ' + n);
  for (const n of each('inversion identities required', inversion)) if (!uniqueDeclared.includes(n)) problems.push(`proof-only identity missing ${n}`);
  for (const n of each('declarations tested for the inversion name', uniqueDeclared)) if (/^Step\..+_iff$/.test(n) && !inversion.includes(n)) problems.push(`proof-only: ${n} does not meet the Step.<constructor>_iff join criterion`);
  return { problems, declared: uniqueDeclared, observable, proofOnly, inversion,
    commitment: { declared: commitmentDeclared.length, bound: commitmentBound.length } };
}

// Exact concrete instances of the nine public inversion statements. These
// compare BOTH sides of each iff, including every flow and post-state field.
const INVERSION_NAMES = ['register', 'rotateKeepPaid', 'rotateKeepUnpaid',
  'rotateDepositPaid', 'rotateDepositUnpaid', 'poison', 'freeze', 'topUp',
  'convict'].map(n => `Step.${n}_iff`);
function inversionClaim(core, name, p, env, now, pre, action) {
  const ctor = name.slice(5, -4), kind = core.actionKind(action), d = action[kind] || {};
  const l = core.liveOf(pre), bits = core.evidenceBits(env, pre, action);
  const pay = (addr, dreg = 0, b = 0, pool = 0) => core.payment(addr, dreg, b, pool);
  const claim = (rhs, f, state) => ({ rhs, result: { flow: core.flow(f), state } });
  if (ctor === 'register') return kind === 'register' && pre === 'keyUnknown' ?
    claim(p.P <= d.pool0, { dregIn: p.D, bIn: p.B, poolIn: d.pool0 }, core.checkpointLive({ sn: 0, epoch: 0,
      poisoned: false, frozen: false, bornAt: now, refundTo: d.refund, pool: d.pool0, toppedUp: false })) : null;
  if (!l) return null;
  if (ctor === 'convict') return kind === 'convict' ? claim(bits[0] && core.entitles(env, d.commitment, l, d.payee, now),
    { refund: pay(l.refundTo, 0, core.bHeldOf(p, l), l.pool), convictor: pay(d.payee, p.D) }, { checkpointConvicted: { h: { epoch: l.epoch, sn: l.sn } } }) : null;
  if (ctor === 'poison') return kind === 'poison' ? claim(bits[0] && !l.poisoned, {}, core.checkpointLive({ ...l, poisoned: true })) : null;
  if (ctor === 'topUp') return kind === 'topUp' ? claim(!l.toppedUp && p.P <= d.x, { poolIn: d.x }, core.checkpointLive({ ...l, pool: l.pool + d.x, toppedUp: true })) : null;
  if (ctor === 'freeze') return kind === 'freeze' ? claim(bits[0] && l.sn < d["sn'"] && l.pool < p.P && !l.frozen && !l.poisoned,
    { hunter: pay(d.payee, 0, p.B) }, core.checkpointLive({ ...l, frozen: true })) : null;
  const paid = ctor.endsWith('Paid'), deposit = ctor.startsWith('rotateDeposit');
  if (ctor.startsWith('rotate')) {
    if (kind !== 'rotate' || d.op !== (deposit ? 'deposit' : 'keep')) return null;
    const rhs = bits[0] && l.sn < d["sn'"] && bits[1] && (paid ? p.P <= l.pool : l.pool < p.P);
    return claim(rhs, { ...(deposit ? { bIn: p.B - core.bHeldOf(p, l) } : {}),
      ...(paid ? { hunter: pay(d.payee, 0, 0, p.P) } : {}) },
    core.checkpointLive({ ...l, sn: d["sn'"], epoch: l.epoch + 1, poisoned: false, toppedUp: false,
      ...(deposit ? { frozen: false } : {}),
      pool: paid ? Math.max(0, l.pool - p.P) : l.pool }));
  }
  throw new Error('unmapped inversion ' + name);
}
const inversionHolds = (core, actual, claim) => (core.canon(actual) === core.canon(claim.result)) === claim.rhs;
function checkInversions(core, leanRoot, corpus, names = INVERSION_NAMES, compare = inversionHolds) {
  const inv = goalsClasses(leanRoot), problems = [...inv.problems];
  if (!corpus?.grid?.cells?.length) return { problems: [...problems, 'inversion corpus missing or empty'], checks: 0, controls: 0 };
  problems.push(...duplicateIdentityProblems(names, 'inversion mapping'));
  for (const n of each('inversions required in the mapping', inv.inversion)) if (!names.includes(n)) problems.push('inversion mapping missing ' + n);
  for (const n of each('mapped names looked up', names)) if (!inv.inversion.includes(n)) problems.push('inversion mapping names no constructor: ' + n);
  let checks = 0, controls = 0;
  for (const name of each('inversion statements compared', names)) {
    if (!inv.inversion.includes(name)) continue;
    let yes = 0, no = 0, control = false;
    for (const c of each('grid cells compared with an inversion statement', corpus.grid.cells)) {
      const g = corpus.grid, pre = g.states[c.s], action = g.actions[c.a], env = g.envs[c.e];
      const cl = inversionClaim(core, name, corpus.params, env, g.now, pre, action);
      if (!cl) continue;
      const got = core.step(corpus.params, env, action, g.now, pre);
      const actual = got.ok ? { flow: got.flow, state: got.state } : null;
      if (!compare(core, actual, cl) || !compare(core, c.result, cl)) problems.push(`${name}: iff differs at grid ${c.s}/${c.a}/${c.e}`);
      checks++;
      if (cl.rhs) {
        yes++;
        // A wrong flow must falsify this exact mapping, even at equal counts.
        const altered = structuredClone(cl.result); altered.flow.poolIn++;
        if (!compare(core, actual, { ...cl, result: altered })) control = true;
      } else no++;
    }
    if (!yes) problems.push(name + ': no positive instance');
    if (!no) problems.push(name + ': no refusal instance');
    if (!control) problems.push(name + ': changed-flow negative control did not fail'); else controls++;
  }
  return { problems, checks, controls };
}

/* --- story reconciliation ---------------------------------------------- */

const LABELS = { default: ['The chain checks', 'The predicate', 'Fails closed', 'What limits it'], 13: ['Action'], 14: ['*'], 15: ['Today', 'Direction (D-027, not yet ruled)'] };

function extractStoryClauses(md) {
  const out = {}; // story → [{label, text}]
  let story = null, bullets = [];
  const flush = () => { if (story !== null) out[story] = bullets; };
  for (const raw of md.split('\n')) {
    const h = raw.match(/^## (\d+)\. /);
    if (h) { flush(); story = Number(h[1]); bullets = []; continue; }
    if (/^## /.test(raw) || /^---/.test(raw)) { flush(); story = null; continue; }
    if (story === null) continue;
    if (/^- /.test(raw)) bullets.push(raw.slice(2));
    else if (/^  \S/.test(raw) && bullets.length) bullets[bullets.length - 1] += ' ' + raw.trim();
  }
  flush();
  const res = {};
  for (const [st, bs] of Object.entries(out)) {
    const labels = LABELS[st] || LABELS.default;
    res[st] = [];
    for (const b of bs) {
      const text = b.replace(/\s+/g, ' ').trim();
      if (labels.includes('*')) { res[st].push({ label: '*', text }); continue; }
      const m = text.match(/^\*\*([^*]+)\*\*:?\s*(.*)$/) || text.match(/^(Today|Direction \(D-027, not yet ruled\)):\s*(.*)$/);
      if (m && labels.includes(m[1])) res[st].push({ label: m[1], text: m[2] });
    }
  }
  return res;
}

// does a scenario timeline entry match a clause's `match` (the distinctive vocabulary)?
function recordMatches(core, m, t) {
  const r = t.record; if (!r) return false;
  const params = t.session.params;
  const dd = (r.action && typeof r.action === 'object') ? r.action[r.kind] : {};
  const lp = core.liveOf(r.pre), lq = core.liveOf(r.state);
  const fl = r.flow || core.flow({});
  return [
    m.ok === undefined || r.ok === m.ok,
    m.kind === undefined || r.kind === m.kind,
    m.reason === undefined || r.reason === m.reason,
    m.op === undefined || dd.op === m.op,
    m.preWord === undefined || core.stateWord(params, r.pre) === m.preWord,
    !m.prePoisoned || (lp && lp.poisoned === true),
    !m.refundUnchanged || (lp && lq && lp.refundTo === lq.refundTo),
    !m.hunterPool || (r.ok && fl.hunter && fl.hunter.pool > 0),
    !m.noFlow || (r.ok && core.canon(fl) === core.canon(core.flow({}))),
    !m.refundToAlice || (r.ok && fl.refund && fl.refund.addr === 1),
    !m.bornAtUnchanged || (lp && lq && lp.bornAt === lq.bornAt),
    m.hunterAddr === undefined || (r.ok && fl.hunter && fl.hunter.addr === m.hunterAddr),
  ].every(Boolean);
}
function findStep(core, story, m, scenarioTimelines) {
  for (const [file, tl] of Object.entries(scenarioTimelines)) {
    if (Number(file.match(/^(\d+)/)[1]) !== story) continue;
    for (let i = 0; i < tl.length; i++) if (recordMatches(core, m, tl[i])) return { file, step: i, record: tl[i].record };
  }
  return null;
}

// the refusal names against the Lean: every claim exists with its text inside
// the constructor (and inside the named binder), every `h`-binder of every
// Step constructor is claimed exactly once, every theorem named exists
function checkGuardTable(core, spans) {
  const problems = [];
  const claimed = new Map(); // 'decl/hyp' → reason
  const claim = (decl, hyp, by, text) => {
    const span = spans.get(decl);
    if (!span) { problems.push(`guard table: ${by} names ${decl}, which is not a declaration of the Lean`); return; }
    if (hyp) {
      const b = binders(span)[hyp];
      if (b === undefined) problems.push(`guard table: ${by} names ${decl}/${hyp}, but ${decl} (${where(span)}) has no binder ${hyp}`);
      else if (text && !within(b, text)) problems.push(`guard table: ${decl}/${hyp} is «${b}», not «${text}» (${by})`);
      const key = decl + '/' + hyp;
      if (claimed.has(key) && claimed.get(key) !== by) problems.push(`guard table: ${key} is claimed by both ${claimed.get(key)} and ${by}`);
      claimed.set(key, by);
    } else if (text && !within(span.text, text)) problems.push(`guard table: «${text}» is not inside ${decl} (${where(span)}) (${by})`);
  };
  for (const reason of each('refusal reasons looked up in the guard table', core.REASONS)) {
    const g = core.LEAN_GUARDS[reason];
    if (!g) { problems.push(`guard table: refusal ${reason} has no entry (which Lean guard is it?)`); continue; }
    for (const decl of g.decls) {
      if (g.hyp) claim(decl, g.hyp, reason, g.textByDecl?.[decl] ?? g.text);
      else if (g.hyps) for (const [h, t] of g.hyps) claim(decl, h, reason, t);
      else claim(decl, null, reason, g.text);
    }
    if (g.theorem && !spans.has(g.theorem)) problems.push(`guard table: ${reason} names theorem ${g.theorem}, which does not exist`);
  }
  for (const reason of each('guard table entries looked up in the core', Object.keys(core.LEAN_GUARDS))) if (!core.REASONS.includes(reason)) problems.push(`guard table: ${reason} is not a refusal the core can produce`);
  for (const s of each('guard splits claimed', core.LEAN_SPLITS)) claim(s.decl, s.hyp, 'split ' + s.hyp, s.text);
  // every guard hypothesis of every Step constructor is claimed
  let hyps = 0;
  for (const [name, span] of each('declarations searched for guard hypotheses', spans)) {
    if (!name.startsWith('Step.') || !/^  \| /.test(span.text)) continue;
    for (const h of Object.keys(binders(span))) {
      if (!/^h/.test(h)) continue;
      hyps++;
      if (!claimed.has(name + '/' + h)) problems.push(`guard table: ${name}/${h} (${where(span)}) is a guard the refusal names do not claim`);
    }
  }
  if (!hyps) problems.push('guard table: no Step constructor with a guard hypothesis found in the Lean (parser broken?)');
  return { problems, hyps, claimed };
}

// checkTheoremRows(core, leanRoot) → {problems, rows}: every `theorem` of
// CheckpointGoals.lean has a checker row keyed by its exact name in every
// step record, every row is a declaration, and the fourteen lamps list each
// declaration exactly once. A row without a checker, a checker without a
// declaration, a name missing from the lamps or listed twice: red.
function checkTheoremRows(core, leanRoot) {
  const problems = [];
  const inv = goalsClasses(leanRoot);
  problems.push(...inv.problems);
  if (!inv.declared.length) return { problems, rows: 0, observable: 0, proofOnly: 0, commitment: inv.commitment };
  const P = { D: 10, B: 5, P: 2, W: 3 };
  const samples = [
    core.attempt(core.newSession(P), { register: { refund: 7, pool0: 4 } }, 1).record,
    core.attempt(core.seed(core.newSession(P), { checkpointConvicted: { h: { epoch: 1, sn: 1 } } }), { topUp: { x: 1 } }, 1).record,
  ];
  const rowNames = [...new Set(samples.flatMap(r => Object.keys(r.theorems)))];
  const listed = core.THEOREMS.flatMap(g => g.lean);
  for (const n of each('theorems that need a checker row', inv.observable)) if (!rowNames.includes(n)) problems.push(`theorem ${n} is declared in the Lean but has no checker row in the step record`);
  for (const n of each('checker rows that need a theorem', rowNames)) if (!inv.observable.includes(n)) problems.push(`checker row ${n} names no theorem of CheckpointGoals.lean or bound theorem of CheckpointCommitmentGoals.lean`);
  for (const n of each('theorems that need one lamp', inv.observable)) { const k = listed.filter(x => x === n).length; if (k !== 1) problems.push(`theorem ${n} is listed by ${k} lamps, expected exactly one`); }
  for (const n of each('lamp entries that need a theorem', listed)) if (!inv.observable.includes(n)) problems.push(`lamp lists ${n}, which is not an observable theorem of CheckpointGoals.lean or a bound theorem of CheckpointCommitmentGoals.lean`);
  for (const r of each('sample records inspected', samples)) for (const n of each('rows of a sample record', Object.keys(r.theorems))) {
    const x = r.theorems[n];
    if (!x || typeof x.exhibited !== 'boolean' || typeof x.holds !== 'boolean' || !Array.isArray(x.notes) || !Array.isArray(x.by) || x.by[0] !== n) problems.push(`checker row ${n} is not a row {exhibited, holds, notes, by: [${n}]}`);
    if (!r.lamps || !Object.keys(r.lamps).length) problems.push('a record carries no lamps');
  }
  return { problems, rows: inv.declared.length, observable: inv.observable.length, proofOnly: inv.proofOnly.length, commitment: inv.commitment };
}
function checkClauses(core, clausesDoc, storiesMd, scenarioTimelines, leanRoot) {
  const problems = [];
  const clauses = clausesDoc.clauses || [];
  const files = {};
  for (const f of each('Lean files the clauses are read from', ['lean/CardanoKeri/Checkpoint.lean', 'lean/CardanoKeri/CheckpointGoals.lean'])) {
    try { files[f] = readFileSync(join(leanRoot, f), 'utf8'); } catch (e) { problems.push(`cannot read ${f}: ${e.message}`); }
  }
  const spans = leanSpans(files);
  const gt = checkGuardTable(core, spans);
  problems.push(...gt.problems);
  const byStory = {};
  for (const c of clauses) (byStory[c.story] = byStory[c.story] || []).push(c);
  const theoremGroup = decl => core.THEOREMS.find(t => t.lean.includes(decl));
  // the parts of a constructor: the conclusion `Step p env (action) now (input)
  // {flow} (post)` split into balanced groups; a claim's text must sit in the
  // part its kind names (a guard in a hypothesis binder, a payment in the flow
  // at the field that pays it, a post-state claim in the post-state expression)
  const KINDS = ['guard', 'refusal', 'payment', 'post-state', 'no-guard', 'verdict'];
  const TIES_OF = { guard: ['reason', 'match'], refusal: ['reason'], payment: ['match'], 'post-state': ['match'], 'no-guard': ['match'], verdict: ['verdict'] };
  const FLOW_FIELD = /^(dregIn|bIn|poolIn|refund|hunter|convictor)\s*:=/;
  let anchored = 0;
  for (const c of each('story clauses anchored', clauses)) {
    const tag = `story ${c.story} clause «${c.clause}»`;
    const fail = msg => problems.push(`${tag}: ${msg}`);
    if(c.scope==='system') {
      const span=spans.get(c.decl);
      if(!span||!span.text.includes(c.text))fail('system event source binding missing');
      const data=JSON.parse(readFileSync(join(HERE,'checkpoint-system-corpus.json'),'utf8'));
      const cell=data.traces.find(t=>t.name===c.system?.trace)?.cells.find(x=>x.name===c.system?.cell);
      if(!cell||!cell.result.ok)fail('actual accepted system cell missing');
      else {const row=systemProperties(cell)[c.system.property];if(!row?.exhibited||!row.holds)fail('system property premise/conclusion missing');}
      if(!['RegistrationEvent','LocalEvent'].includes(c.decl))fail('unmapped system event');
      if(cell && (c.decl==='RegistrationEvent'? !cell.command.register : !cell.command.local))fail('system command does not instantiate this event');
      anchored++; continue;
    }
    if (!['guard', 'omission', 'overrule'].includes(c.class)) { fail(`unknown class ${c.class}`); continue; }
    if (c.class === 'omission') { if (!c.note) fail('an omission needs a note'); if (c.decl || c.reason || c.verdict || c.match || c.kind) fail('an omission anchors nothing'); continue; }
    if (c.ref || c.token) fail('file:line anchors are gone; name a declaration (decl) and its text');
    if (!c.decl || !c.text) { fail(`a ${c.class} row names a Lean declaration (decl) and the exact text (text) that entails it`); continue; }
    const span = spans.get(c.decl);
    if (!span) { fail(`${c.decl} is not a declaration of the Lean`); continue; }
    const ties = ['reason', 'verdict', 'match'].filter(k => c[k] !== undefined);
    if (ties.length !== 1) { fail(`a ${c.class} row carries exactly one tie (reason, verdict or match), has ${ties.length ? ties.join('+') : 'none'}`); continue; }
    const tie = ties[0];
    // 0. the declaration decides the clause's tie at all
    if (tie === 'match' && !(c.decl.startsWith('Step.') || c.decl.startsWith('SysStep.') || theoremGroup(c.decl))) { fail(`a match tie needs a Step constructor, a SysStep constructor or a theorem, not ${c.decl}`); continue; }
    if (tie === 'reason') {
      const g = core.LEAN_GUARDS[c.reason];
      if (!g) { fail(`unknown reason ${c.reason}`); continue; }
      if (!g.decls.includes(c.decl)) { fail(`${c.reason} is decided by ${g.decls.join(' / ') || 'the simulator, not the Lean'}, not by ${c.decl}`); continue; }
    }
    if (tie === 'verdict' && c.decl !== 'consumableState') { fail(`a verdict claim lives in consumableState, not ${c.decl}`); continue; }
    if (!KINDS.includes(c.kind)) { fail(`a ${c.class} row names its claim kind (${KINDS.join(' / ')}), has ${c.kind}`); continue; }
    if (!TIES_OF[c.kind].includes(tie)) { fail(`a ${c.kind} claim ties by ${TIES_OF[c.kind].join(' or ')}, not by ${tie}`); continue; }
    const b = binders(span), parts = constructorParts(span);
    // 1. the text sits in the part its kind names
    let flowField = null, ok = true;
    if (c.kind === 'guard' || c.kind === 'refusal') {
      if (!c.hyp) { fail(`a ${c.kind} claim names the hypothesis (hyp) it lives in`); ok = false; }
      else if (b[c.hyp] === undefined) { fail(`${c.decl} (${where(span)}) has no binder ${c.hyp}`); ok = false; }
      else if (!within(b[c.hyp], c.text)) { fail(`«${c.text}» is not inside ${c.decl}/${c.hyp} : «${b[c.hyp]}»`); ok = false; }
    } else if (c.kind === 'payment') {
      if (!parts || parts.flow === null) { fail(`${c.decl} has no flow record for a payment claim`); ok = false; }
      else if (!within(parts.flow, c.text)) { fail(`«${c.text}» is not inside the flow of ${c.decl} : «${squash(parts.flow)}»`); ok = false; }
      else { const m = squash(c.text).match(FLOW_FIELD); if (!m) { fail(`a payment claim's text starts at the flow field that pays it (dregIn / bIn / poolIn / refund / hunter / convictor): «${c.text}»`); ok = false; } else flowField = m[1]; }
    } else if (c.kind === 'post-state') {
      if (!parts || parts.post === null) { fail(`${c.decl} has no post-state for a post-state claim`); ok = false; }
      else if (!within(parts.post, c.text)) { fail(`«${c.text}» is not inside the post-state of ${c.decl} : «${squash(parts.post)}»`); ok = false; }
      else if (c.updates !== undefined) {
        if (!parts.postUpdates) { fail(`the post-state of ${c.decl} is not «{ l with … }», it carries no untouched-except claim`); ok = false; }
        else { const want = [...c.updates].sort().join(','), got = [...parts.postUpdates].sort().join(','); if (want !== got) { fail(`the post-state of ${c.decl} updates ${got || 'nothing'}, the claim says ${want || 'nothing'}`); ok = false; } }
      }
    } else if (c.kind === 'no-guard') {
      const hs = Object.keys(b).filter(h => /^h/.test(h));
      if (hs.length) { fail(`${c.decl} has the guard hypotheses ${hs.join(', ')}; a no-guard claim needs none`); ok = false; }
      else if (!parts || !within(parts.action, c.text)) { fail(`«${c.text}» is not the action of ${c.decl}`); ok = false; }
    } else if (c.kind === 'verdict') {
      if (c.decl !== 'consumableState') { fail(`a verdict claim lives in consumableState, not ${c.decl}`); ok = false; }
      else if (!within(span.text, c.text)) { fail(`«${c.text}» is not inside consumableState`); ok = false; }
    }
    if (!ok) continue;
    // 2. the tie agrees with what decides the clause
    if (tie === 'reason') {
      const g = core.LEAN_GUARDS[c.reason];
      const hyps = g.hyp ? [g.hyp] : (g.hyps || []).map(x => x[0]);
      if (!hyps.includes(c.hyp)) { fail(`${c.reason} is the guard ${hyps.join('/')}, not ${c.hyp}`); continue; }
      if (c.kind === 'refusal' && !findStep(core, c.story, { ok: false, reason: c.reason }, scenarioTimelines)) { fail(`no step of story ${c.story}'s scenario is refused ${c.reason}`); continue; }
    } else if (tie === 'verdict') {
      const conj = core.VERDICT_CONJUNCTS[c.verdict];
      if (!conj) { fail(`${c.verdict} is not a conjunct verdict`); continue; }
      if (!conj.some(x => squash(x) === squash(c.text))) { fail(`«${c.text}» is not the conjunct of ${c.verdict} (${conj.join(' / ')})`); continue; }
    } else {
      const hit = findStep(core, c.story, c.match, scenarioTimelines);
      if (!hit) { fail(`no step of story ${c.story}'s scenario matches ${JSON.stringify(c.match)}`); continue; }
      const rec = hit.record, grp = theoremGroup(c.decl);
      if (c.decl.startsWith('Step.')) {
        const decided = rec.ok ? [core.constructorOf(rec)] : ((core.LEAN_GUARDS[rec.reason] || {}).decls || []);
        if (!decided.includes(c.decl)) { fail(`${hit.file} step ${hit.step} goes through ${decided.join(' / ') || 'no constructor'}, not ${c.decl}`); continue; }
      } else if (c.decl.startsWith('SysStep.')) {
        const sys = rec.ok && rec.kind === 'register' ? 'SysStep.register' : rec.ok ? 'SysStep.local' : null;
        if (sys !== c.decl) { fail(`${hit.file} step ${hit.step} is ${sys || 'no system step'}, not ${c.decl}`); continue; }
      } else {
        const th = rec.theorems[c.decl];
        if (!th || !th.exhibited || !th.holds) { fail(`${hit.file} step ${hit.step} does not exhibit ${c.decl} (${grp.id})`); continue; }
      }
      if (c.kind === 'payment') {
        const v = (rec.flow || {})[flowField]; const paid = typeof v === 'number' ? v > 0 : !!v;
        if (!paid) { fail(`${hit.file} step ${hit.step} pays nothing through ${flowField}`); continue; }
      }
      if (c.kind === 'post-state' && c.updates !== undefined) {
        const lp = core.liveOf(rec.pre), lq = core.liveOf(rec.state);
        if (!lp || !lq) { fail(`${hit.file} step ${hit.step} is not a present → present step; an untouched-except claim needs one`); continue; }
        const outside = [...each.noting('live fields compared across a claimed step', [...core.LIVE_NATS, ...core.LIVE_BOOLS], problems)].filter(k => lp[k] !== lq[k] && !c.updates.includes(k));
        if (outside.length) { fail(`${hit.file} step ${hit.step} changes ${outside.join(', ')}, outside the claimed updates ${c.updates.join(', ')}`); continue; }
      }
    }
    anchored++;
  }
  // every extracted fragment of the stories is covered by the clauses (longest
  // clause first, so "not poisoned" is taken before "poisoned"), and every
  // clause of the table occurs in its story
  const extracted = extractStoryClauses(storiesMd);
  let fragments = 0;
  const seen = new Set();
  for (const n of each('stories whose bullets are covered', PLAYED)) {
    const bs = extracted[n] || [];
    if (!bs.length) { problems.push(`story ${n}: no "chain checks" bullet found in M1-STORIES.md`); continue; }
    const cs = [...new Set((byStory[n] || []).map(c => c.clause))].sort((a, b) => b.length - a.length);
    for (const b of each('bullets of a story covered', bs)) {
      let rest = b.text;
      for (const cl of cs) { const i = rest.indexOf(cl); if (i >= 0) { rest = rest.slice(0, i) + ' ' + rest.slice(i + cl.length); fragments++; seen.add(n + ' ' + cl); } }
      const leftover = rest.replace(/[\s;:.,()—]/g, '');
      if (leftover.length) problems.push(`story ${n}: unclassified fragment in «${b.label}»: «${rest.trim().replace(/\s+/g, ' ').slice(0, 120)}»`);
    }
    if (!cs.length) problems.push(`story ${n}: no clauses in the reconciliation table`);
  }
  for (const c of each('clauses looked for in their story', clauses)) if (!seen.has(c.story + ' ' + c.clause)) problems.push(`story ${c.story} clause «${c.clause}» does not occur in the story's checked bullets`);
  // every atom has its own identity (its id, not its phrase): unique in the table, and exactly the set its story declares
  const ids = new Map();
  for (const c of each('atom identities', clauses)) {
    if (typeof c.id !== 'string' || !c.id) { problems.push(`story ${c.story} clause «${c.clause}»: atom without an id`); continue; }
    if (ids.has(c.id)) problems.push(`atom ${c.id} appears twice in the reconciliation table`);
    ids.set(c.id, c);
  }
  const atomsByStory = {};
  try { for (const f of readdirSync(SCENARIOS).filter(f => f.endsWith('.json')).sort()) { const sc = JSON.parse(readFileSync(join(SCENARIOS, f), 'utf8')); atomsByStory[sc.story] = sc.atoms; } } catch (e) { problems.push('cannot read the scenarios for their atoms: ' + e.message); }
  for (const n of each('stories whose atoms are compared', PLAYED)) {
    const declaredAtoms = atomsByStory[n];
    if (!Array.isArray(declaredAtoms)) { problems.push(`story ${n}: the scenario declares no atoms`); continue; }
    const have = new Set((byStory[n] || []).map(c => c.id));
    for (const id of each('atoms a story declares', declaredAtoms)) if (!have.has(id)) problems.push(`story ${n}: atom ${id} is declared by the story but absent from the reconciliation table`);
    for (const id of each('atoms the table gives a story', have)) if (id && !declaredAtoms.includes(id)) problems.push(`story ${n}: atom ${id} is in the table but not declared by the story`);
  }
  // distinctive clauses: each names a scenario step that exercises it
  const matrix = [];
  for (const d of each('distinctive clauses played', clausesDoc.distinctive || [])) {
    const hit = findStep(core, d.story, d.match || {}, scenarioTimelines);
    matrix.push({ id: d.id, story: d.story, clause: d.clause, hit: hit ? { file: hit.file, step: hit.step } : null });
    if (!hit) problems.push(`distinctive clause «${d.id}» (story ${d.story}: ${d.clause}) is not exercised by any scenario step`);
  }
  return { problems, clauses: clauses.length, anchored, fragments, matrix, hyps: gt.hyps };
}

function clausesMarkdown(clausesDoc) {
  const lines = ['| story | clause | class | kind | Lean declaration | text | tie | note |', '|---|---|---|---|---|---|---|---|'];
  const esc = s => String(s === undefined ? '' : s).replace(/\|/g, '\\|');
  for (const c of clausesDoc.clauses) {
    const tie = c.reason ? 'reason ' + c.reason : c.verdict ? 'verdict ' + c.verdict : c.match ? 'step ' + JSON.stringify(c.match) : '';
    lines.push(`| ${c.story} | ${esc(c.clause)} | ${c.class} | ${esc(c.kind)} | ${c.decl ? esc(c.decl + (c.hyp ? '/' + c.hyp : '')) : ''} | ${c.text ? '`' + esc(c.text) + '`' : ''} | ${esc(tie)} | ${esc(c.note)} |`);
  }
  return lines.join('\n');
}

/* --- page smoke under the minimal DOM ---------------------------------- */

function pageSmoke(core, html) {
  const problems = [];
  let win;
  try { win = createWindow(html, { search: '' }); }
  catch (e) { return { problems: ['page failed to load: ' + (e && e.stack || e)] }; }
  const doc = win.document;
  const $ = sel => doc.querySelector(sel);
  const errs = win.__errors || [];
  if (errs.length) problems.push('page raised on load: ' + errs.map(String).join(' | '));
  const net = html.match(/\b(src|href)\s*=\s*"(https?:)?\/\//g);
  if (net) problems.push('page references the network: ' + net.slice(0, 3).join(', '));
  const picker = $('#story-picker');
  if (!picker) { problems.push('no #story-picker'); return { problems }; }
  const opts = picker.querySelectorAll('option').filter(o => o.value !== '' && !/^c:/.test(o.value));
  if (opts.length !== PLAYED.length) problems.push(`picker lists ${opts.length} stories, expected ${PLAYED.length}`);
  const pick = n => { picker.value = String(n); picker.dispatchEvent(win.makeEvent('change')); };
  pick(3);
  const next = $('#hist-next');
  if (!next) problems.push('no #hist-next control');
  let guard = 0;
  while (next && !next.disabled && guard++ < 50) next.dispatchEvent(win.makeEvent('click'));
  const chips = doc.querySelectorAll('#tree .node');
  if (chips.length < 4) problems.push(`story 3 drew ${chips.length} tree nodes, expected the story's steps`);
  const stateName = ($('#state-name') || {}).textContent || '';
  if (!/frozen/i.test(stateName)) problems.push(`after story 3 the ladder shows «${stateName}», expected Frozen`);
  const verdictText = ($('#verdict') || {}).textContent || '';
  if (!/freeze bond/i.test(verdictText)) problems.push(`after story 3 the verdict says «${verdictText.slice(0, 80)}», expected the freeze bond conjunct`);
  const okChips = doc.querySelectorAll('#tree .node.ok');
  if (!okChips.length) problems.push('no accepted node in the tree');
  else okChips[okChips.length - 1].dispatchEvent(win.makeEvent('click'));
  const lit = doc.querySelectorAll('#ledger .thm.lit').map(e => e.dataset.id).sort();
  if (!lit.includes('T15')) problems.push(`ledger on the freeze step lights [${lit}], expected T15 among them`);
  if (!lit.includes('T7')) problems.push(`ledger on the freeze step lights [${lit}], expected T7 (a Lean story cell exists)`);
  if (!/frozen/i.test(($('#state-name') || {}).textContent || '')) problems.push('the last accepted chip does not show Frozen');
  while (next && !next.disabled && guard++ < 50) next.dispatchEvent(win.makeEvent('click'));
  const broken = doc.querySelectorAll('#ledger .thm.broken');
  if (broken.length) problems.push('ledger shows broken rows: ' + broken.map(e => e.dataset.id).join(','));
  const prev = $('#hist-prev'), first = $('#hist-first');
  if (!prev || !first) problems.push('no #hist-prev / #hist-first controls');
  else {
    prev.dispatchEvent(win.makeEvent('click'));
    const back1 = ($('#state-name') || {}).textContent || '';
    if (!/frozen/i.test(back1)) problems.push(`one step back the ladder shows «${back1}», expected Frozen`);
    first.dispatchEvent(win.makeEvent('click'));
    const start = ($('#state-name') || {}).textContent || '';
    if (!/key unknown/i.test(start)) problems.push(`at the start the ladder shows «${start}», expected Key unknown`);
  }
  // free play: reset, register, evidence rows, slot control
  const reset = $('#btn-reset');
  if (!reset) problems.push('no #btn-reset'); else reset.dispatchEvent(win.makeEvent('click'));
  const actorBtn = doc.querySelector('.actor[data-actor="anyone"]');
  if (!actorBtn) problems.push('no anyone actor chip'); else actorBtn.dispatchEvent(win.makeEvent('click'));
  const regBtn = doc.querySelector('.act[data-kind="register"]');
  if (!regBtn) problems.push('no register action for anyone');
  else if (regBtn.disabled) problems.push('register is disabled on a key-unknown checkpoint');
  else regBtn.dispatchEvent(win.makeEvent('click'));
  const goBtn = $('#act-submit');
  if (goBtn) goBtn.dispatchEvent(win.makeEvent('click'));
  const v0 = ($('#verdict') || {}).textContent || '';
  if (!/juvenile|young|born/i.test(v0)) problems.push(`after register the verdict says «${v0.slice(0, 80)}», expected juvenile`);
  const slotInput = $('#slot-input');
  if (!slotInput) problems.push('no #slot-input');
  else {
    slotInput.value = '10'; slotInput.dispatchEvent(win.makeEvent('change'));
    const v1 = ($('#verdict') || {}).textContent || '';
    if (!/consumable/i.test(v1) || /not consumable/i.test(v1)) problems.push(`after moving the slot to 10 the verdict says «${v1.slice(0, 80)}», expected consumable`);
    slotInput.value = '3'; slotInput.dispatchEvent(win.makeEvent('change'));
    if (($('#slot-now') || {}).textContent !== '10') problems.push('the slot control went backwards');
    slotInput.value = '9007199254740992'; slotInput.dispatchEvent(win.makeEvent('change'));
    if (($('#slot-now') || {}).textContent !== '10') problems.push('the slot control accepted 2^53');
    slotInput.value = '1e3'; slotInput.dispatchEvent(win.makeEvent('change'));
    if (($('#slot-now') || {}).textContent !== '10') problems.push('the slot control accepted an exponent literal');
  }
  const evKind = $('#ev-kind'), evAdd = $('#ev-add');
  if (!evKind || !evAdd) problems.push('no evidence controls');
  else {
    evKind.value = 'rotationTo'; evKind.dispatchEvent(win.makeEvent('change'));
    $('#ev-a').value = '0'; $('#ev-b').value = '0'; $('#ev-c').value = '9007199254740992';
    evAdd.dispatchEvent(win.makeEvent('click'));
    if (doc.querySelectorAll('#ev-rows .ev-row').length !== 0) problems.push('an evidence row with 2^53 was accepted');
    $('#ev-c').value = '1';
    evAdd.dispatchEvent(win.makeEvent('click'));
    const rows = doc.querySelectorAll('#ev-rows .ev-row');
    if (rows.length !== 1) problems.push(`evidence rows after add: ${rows.length}, expected 1`);
    const hal = doc.querySelector('.actor[data-actor="hal"]');
    if (hal) hal.dispatchEvent(win.makeEvent('click'));
    const rot = doc.querySelector('.act[data-kind="rotate"]');
    if (!rot) problems.push('no rotate action for hal');
    else if (rot.disabled) problems.push('rotate is disabled although the rotation evidence is present: ' + rot.title);
    const rm = doc.querySelector('#ev-rows .ev-rm');
    if (!rm) problems.push('no evidence remove control');
    else {
      rm.dispatchEvent(win.makeEvent('click'));
      if (doc.querySelectorAll('#ev-rows .ev-row').length !== 0) problems.push('evidence row not removed');
      const rot2 = doc.querySelector('.act[data-kind="rotate"]');
      if (rot2 && !rot2.disabled) problems.push('rotate stays enabled after the evidence was removed');
      if (rot2 && !/witness/i.test(rot2.title)) problems.push('disabled rotate does not explain the missing witnessed rotation: ' + rot2.title);
    }
  }
  // the scene: every entity drawn, the fx layer present; the tree: story 9's poisoned fork offers two branches, a chip switches to one
  if (!$('#where') || !(($('#where') || {}).textContent || '').includes(($('#state-name') || {}).textContent || '?')) problems.push('the where-we-are strip does not carry the state word');
  if (!$('#next-moves') || !doc.querySelectorAll('#next-moves .act').length) problems.push('the next panel offers no move on a fresh page');
  const entities = doc.querySelectorAll('#scene [data-obj]');
  if (entities.length < 14) problems.push(`the scene draws ${entities.length} entities, expected the cast, the checkpoint, the validator, the tray, the registry, the treasury and the clock`);
  if (!$('#scene #fx')) problems.push('the scene has no fx layer');
  for (const id of each('player controls present', ['btn-play', 'scrub', 'branches'])) if (!$('#' + id)) problems.push('no #' + id);
  pick(9);
  guard = 0; while (next && !next.disabled && guard++ < 50) next.dispatchEvent(win.makeEvent('click'));
  if (!/convicted/i.test(($('#state-name') || {}).textContent || '')) problems.push('story 9 played to its trunk leaf does not end convicted');
  const scrub = $('#scrub');
  if (scrub && Number(scrub.max) < 4) problems.push('the scrubber does not span the trunk (story 9: register, the rotation, the poison, the conviction): max ' + scrub.max);
  // the convicted page state shows the key state retained by the convicted output, and offers no move that requires a live checkpoint
  const datumText = (($('#datum') || {}).textContent || '') + ' ' + (($('#where') || {}).textContent || '');
  if (!/retained output holds key state/i.test(datumText) || !/representative \+ min-ADA retained/i.test(datumText) || !/registry key\s*active/i.test(datumText) || !/epoch 1/i.test(datumText) || !/sn 1/i.test(datumText)) problems.push('the convicted page state does not show the key state retained by the convicted output (key state epoch 1, sn 1): ' + datumText.slice(0, 200));
  const offered = doc.querySelectorAll('#next-moves .act[data-kind]').map(b => b.dataset.kind);
  if ([...each.noting('moves offered when convicted', offered, problems)].some(k => k === 'rotate' || k === 'freeze' || k === 'poison' || k === 'topUp')) problems.push('pending custody offers a move that requires a live checkpoint: ' + offered.join(','));
  const treeNodes = doc.querySelectorAll('#tree .node');
  if (treeNodes.length !== win.CK.app.nodes.length) problems.push(`the tree draws ${treeNodes.length} nodes for ${win.CK.app.nodes.length}`);
  const forkNode = treeNodes.filter(g => g.querySelector('.fork')).pop();   // the poisoned state's fork (Cora without the second rotation), the last one on story 9
  if (!forkNode) problems.push('the tree marks no fork on story 9'); else forkNode.dispatchEvent(win.makeEvent('click'));
  if (!/poisoned/i.test(($('#state-name') || {}).textContent || '')) problems.push('clicking the fork node of the tree does not land on the poisoned state');
  let bchips = doc.querySelectorAll('#branches .branch');
  if (bchips.length < 2) problems.push(`story 9 at its poisoned fork offers ${bchips.length} continuations, expected two`);
  else {
    const noProof = bchips.find(c => /without the second rotation/i.test(c.textContent || ''));
    if (!noProof) problems.push('story 9 at its poisoned fork offers no branch without a proof');
    (noProof || bchips[bchips.length - 1]).dispatchEvent(win.makeEvent('click'));
    while (next && !next.disabled && guard++ < 50) next.dispatchEvent(win.makeEvent('click'));
    if (!/poisoned/i.test(($('#state-name') || {}).textContent || '')) problems.push('the branch without a proof does not stay Poisoned: ' + (($('#state-name') || {}).textContent || ''));
    if (!doc.querySelectorAll('#tree .node.no').length) problems.push('the branch without a proof draws no refused node');
    prev.dispatchEvent(win.makeEvent('click'));
    if (!/poisoned/i.test(($('#state-name') || {}).textContent || '')) problems.push('one step back on the branch without a proof is not the poisoned state');
    bchips = doc.querySelectorAll('#branches .branch');
    if (!bchips.some(c => c.classList.contains('on'))) problems.push('no continuation is marked as the one › will take');
    next.dispatchEvent(win.makeEvent('click'));
    if (!/poisoned/i.test(($('#state-name') || {}).textContent || '')) problems.push('› after ‹ does not follow the branch last taken');
  }
  if (/withdraw/i.test(html)) problems.push('the page still names a withdraw');
  const theme = $('#btn-theme');
  if (!theme) problems.push('no #btn-theme');
  else {
    const before = doc.documentElement.dataset.theme || '';
    theme.dispatchEvent(win.makeEvent('click'));
    if ((doc.documentElement.dataset.theme || '') === before) problems.push('theme toggle did nothing');
  }
  const canvas = $('#value-chart');
  if (!canvas) problems.push('no #value-chart canvas');
  else if (!canvas.__ctx || canvas.__ctx.calls < 10) problems.push('the value chart drew nothing');
  if (win.__errors && win.__errors.length) problems.push('page raised during play: ' + win.__errors.map(String).join(' | '));
  try {
    const w2 = createWindow(html, { search: '?selftest=1' });
    if (w2.__errors.length) problems.push('selftest page raised: ' + w2.__errors.map(String).join(' | '));
    const title = w2.document.title;
    const pre = (w2.document.querySelector('#selftest-out') || {}).textContent || '';
    if (!/^PASS/.test(title) || /^FAIL/m.test(pre)) problems.push('the page selftest does not PASS: ' + title + ' — ' + pre.split('\n').filter(l => /^FAIL/.test(l)).join(' | '));
    if (!/Lean corpus/.test(pre)) problems.push('the page selftest did not replay the Lean corpus');
  } catch (e) { problems.push('selftest page failed to load: ' + (e && e.message)); }
  return { problems };
}

/* --- every checker row is itself falsifiable: a fabricated violation per declaration ---- */

// Rows whose predicate is a pure function of the core (two functions of the
// same state, or a projection that cannot be fabricated): no record can make
// them red; each names the --selftest control that mutates the core and reds it.
const STRUCTURAL_ROWS = {
  checkpoint_convicted_consumer_refused: 'convicted state admitted by consumableB (m-convicted-consumer)',
  checkpoint_convicted_custody_observations: 'convicted representative observation drops the token (m-convicted-token)',
  consumableStateB_iff: 'the consumer’s Bool mirror drops the freeze bit (m-consumableB)',
  T9_juvenility_is_consumer_only: 'transition that reads W (m-t9)',
  T10_bonds_are_observable: 'held() returns no conviction bond for a live checkpoint (m-held-dreg)',
  key_terminal_holds_no_bonds_or_pool: 'held() returns a pool for a key-terminal state (m-held-key-terminal)',
};
// fabricatedViolations(core) → [{name, make: () => {before, after, rec}}]: one record per
// non-structural declaration on which that exact row must report a violation
function fabricatedViolations(core) {
  const P = { D: 1000, B: 5, P: 2, W: 10 };
  const L = (o = {}) => ({ sn: 1, epoch: 1, poisoned: false, frozen: false, bornAt: 0, refundTo: 1, pool: 10, toppedUp: false, ...o });
  const pr = l => ({ checkpointLive: { l } });
  const env0 = core.emptyEnv();
  const rows = rs => rs.reduce((e, r) => core.envAdd(e, { [Object.keys(r)[0]]: r[Object.keys(r)[0]] }), core.emptyEnv());
  const pay = (addr, dreg = 0, b = 0, pool = 0) => ({ addr, dreg, b, pool });
  const TOP = { topUp: { x: 1 } };
  const ROT = (sn2, op, payee = 2) => ({ rotate: { "sn'": sn2, op, payee } });
  const rotEnv = rows([{ rotationTo: [1, 1, 2] }]);
  const dupEnv = rows([{ duplicityAt: [1, 1] }]);
  // one fabricated step: `before` and `after` are sessions, `rec` the record theoremReport reads
  const mk = o => {
    const slot = o.slot === undefined ? 12 : o.slot, pre = o.pre, post = o.post === undefined ? pre : o.post, action = o.action;
    const kind = o.kind === undefined ? core.actionKind(action) : o.kind, env = o.env || env0, ok = o.ok === undefined ? true : o.ok;
    const before = { params: P, env, envAll: env, now: slot, state: pre, aid: 1, others: {}, leaves: o.leavesBefore || { 1: core.leafOf(pre) }, history: o.historyBefore || [], origin: o.origin === undefined ? 'keyUnknown' : o.origin, originSlot: 0, records: o.records || [], corpus: o.corpus || null };
    const st = ok ? post : pre;
    const after = { ...before, state: st, leaves: o.leavesAfter || { 1: core.leafOf(st) }, history: o.history || (ok ? [[slot, action]] : []) };
    const rec = { slot, action, kind, actor: o.actor === undefined ? core.actorOf(action) : o.actor, pre, now: slot, aid: 1, ok, stepped: true, state: st };
    if (ok) rec.flow = core.flow(o.flow || {}); else rec.reason = o.reason || 'fabricated';
    return { before, after, rec };
  };
  const live = pr(L()), poisoned = pr(L({ poisoned: true })), frozen = pr(L({ frozen: true }));
  const toppedUp = pr(L({ toppedUp: true })), TOP2 = { topUp: { x: 2 } };
  const rotated = (o = {}) => pr(L({ sn: 2, epoch: 2, pool: 8, ...o }));
  const cases = {
    T1_sn_monotone: () => mk({ pre: pr(L({ sn: 5 })), post: pr(L({ sn: 3, pool: 11 })), action: TOP, flow: { poolIn: 1 } }),
    T1_rotate_strict: () => mk({ pre: live, post: pr(L({ sn: 1, epoch: 2, pool: 8 })), action: ROT(2, 'keep'), env: rotEnv, flow: { hunter: pay(2, 0, 0, 2) } }),
    T1_sn_monotone_all: () => mk({ pre: pr(L({ sn: 5 })), post: pr(L({ sn: 3, pool: 11 })), action: TOP, flow: { poolIn: 1 } }),
    trace_sn_monotone_all: () => mk({ pre: pr(L({ sn: 9 })), post: pr(L({ sn: 3, pool: 11 })), action: TOP, flow: { poolIn: 1 }, records: [{ ok: true, aid: 1, state: pr(L({ sn: 9 })) }] }),
    T1_trace_sn_monotone: () => mk({ pre: pr(L({ sn: 9 })), post: pr(L({ sn: 3, pool: 11 })), action: TOP, flow: { poolIn: 1 }, origin: pr(L({ sn: 9 })) }),
    T2_epoch_only_by_rotation: () => mk({ pre: live, post: pr(L({ epoch: 2, pool: 11 })), action: TOP, flow: { poolIn: 1 } }),
    T3_rotation_clears: () => mk({ pre: live, post: rotated({ poisoned: true }), action: ROT(2, 'keep'), env: rotEnv, flow: { hunter: pay(2, 0, 0, 2) } }),
    T3_only_rotation_clears: () => mk({ pre: poisoned, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1 } }),
    T3_only_poison_sets: () => mk({ pre: live, post: pr(L({ poisoned: true, pool: 11 })), action: TOP, flow: { poolIn: 1 } }),
    trace_poison_fold: () => mk({ pre: live, post: live, action: 'poison', env: rows([{ quorum: [1] }]), origin: live, history: [[12, 'poison']] }),
    T3_epoch_local: () => mk({ pre: live, post: live, action: 'poison', env: rows([{ quorum: [1] }]), history: [[0, { register: { refund: 1, pool0: 10 } }], [12, 'poison']] }),
    T4_poisoned_blocks_quorum_and_freeze: () => mk({ pre: poisoned, post: poisoned, action: 'poison', env: rows([{ quorum: [1] }]) }),
    T4_poisoned_nonrotation_inert: () => mk({ pre: poisoned, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1 } }),
    T4_current_quorum_only_poisons: () => mk({ pre: live, post: pr(L({ pool: 11 })), action: TOP, actor: 'currentQuorum', flow: { poolIn: 1 } }),
    T4_current_key_thief_cannot_rotate_or_freeze: () => mk({ pre: live, post: rotated(), action: ROT(2, 'keep'), flow: { hunter: pay(2, 0, 0, 2) } }),
    T5_every_bond_option: () => mk({ pre: live, action: ROT(2, 'keep'), env: rotEnv, ok: false, reason: 'no-quorum' }),
    T5_keep_is_rotated: () => mk({ pre: live, post: rotated(), action: ROT(2, 'keep'), env: rotEnv, flow: { hunter: pay(2, 0, 0, 3) } }),
    T5_deposit_on_full_is_keep: () => mk({ pre: live, post: rotated({ bornAt: 99 }), action: ROT(2, 'deposit'), env: rows([{ rotationTo: [1, 1, 2] }, { depositAuthorized: [2] }]), flow: { hunter: pay(2, 0, 0, 2) } }),
    T5_keep_needs_no_intent: () => mk({ pre: live, action: ROT(2, 'keep'), env: rotEnv, ok: false, reason: 'no-quorum' }),
    T5_poison_enabled: () => mk({ pre: live, action: 'poison', env: rows([{ quorum: [1] }]), ok: false, reason: 'no-quorum' }),
    T5_freeze_enabled: () => mk({ pre: pr(L({ pool: 1 })), action: { freeze: { "sn'": 2, payee: 2 } }, env: rotEnv, ok: false, reason: 'poisoned' }),
    T5_convict_enabled: () => mk({ pre: live, action: { convict: { payee: 3, commitment: core.commitmentFor(L(), 3, 11, 1) } }, env: dupEnv, ok: false, reason: 'no-duplicity-proof' }),
    convict_requires_entitlement: () => mk({ pre: live, post: { checkpointConvicted: { h: { epoch: 1, sn: 1 } } }, action: { convict: { payee: 3, commitment: core.commitmentFor(L(), 4, 11, 1) } }, env: dupEnv, flow: { refund: pay(1, 0, 5, 10), convictor: pay(3, 1000) } }),
    commitment_survives_topUp: () => mk({ pre: live, post: pr(L({ epoch: 2, pool: 11, toppedUp: true })), action: TOP, flow: { poolIn: 1 } }),
    commitment_survives_freeze: () => mk({ pre: pr(L({ pool: 1 })), post: pr(L({ pool: 1, frozen: true, sn: 2 })), action: { freeze: { "sn'": 2, payee: 2 } }, env: rotEnv, flow: { hunter: pay(2, 0, 5) } }),
    commitment_survives_poison: () => mk({ pre: live, post: pr(L({ poisoned: true, epoch: 2 })), action: 'poison', env: rows([{ quorum: [1] }]) }),
    rotation_voids_commitment: () => mk({ pre: live, post: pr(L({ pool: 8 })), action: ROT(2, 'keep'), env: rotEnv, flow: { hunter: pay(2, 0, 0, 2) } }),
    T6_component_conservation: () => mk({ pre: live, post: pr(L({ pool: 17 })), action: TOP, flow: { poolIn: 1 } }),
    T6_dreg_never_a_fee: () => mk({ pre: live, post: rotated(), action: ROT(2, 'keep'), env: rotEnv, flow: { hunter: pay(2, 1, 0, 2) } }),
    T6_dreg_never_moves_between_checkpoint_live_states: () => mk({ pre: live, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1, dregIn: 1 } }),
    T6_dreg_enters_only_at_birth: () => mk({ pre: live, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1, dregIn: 1000 } }),
    T6_refund_fixed: () => mk({ pre: live, post: pr(L({ pool: 11, refundTo: 9 })), action: TOP, flow: { poolIn: 1 } }),
    step_from_checkpoint_live_keeps_refund: () => mk({ pre: live, post: pr(L({ pool: 11, refundTo: 9 })), action: TOP, flow: { poolIn: 1 } }),
    T6_refund_fixed_along_trace: () => mk({ pre: live, post: pr(L({ pool: 11, refundTo: 9 })), action: TOP, flow: { poolIn: 1 }, origin: live }),
    T6_refund_is_registration_address: () => mk({ pre: live, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1 }, history: [[0, { register: { refund: 6, pool0: 10 } }], [12, TOP]] }),
    T6_conviction_refunds_registration_address: () => mk({ pre: live, post: { checkpointConvicted: { h: { epoch: 1, sn: 1 } } }, action: { convict: { payee: 3, commitment: core.commitmentFor(L(), 3, 11, 1) } }, env: dupEnv, flow: { refund: pay(1, 0, 5, 10), convictor: pay(3, 1000) }, history: [[0, { register: { refund: 6, pool0: 10 } }], [12, { convict: { payee: 3, commitment: core.commitmentFor(L(), 3, 11, 1) } }]] }),
    T6_frozen_flips_only_by_rotation_or_freeze: () => mk({ pre: live, post: pr(L({ pool: 11, frozen: true })), action: TOP, flow: { poolIn: 1 } }),
    T6_deposit_requires_new_keys: () => mk({ pre: live, post: rotated(), action: ROT(2, 'deposit'), env: rotEnv, flow: { hunter: pay(2, 0, 0, 2) } }),
    T6_relayer_cannot_park_age_or_close: () => mk({ pre: live, post: rotated(), action: ROT(2, 'deposit'), env: rotEnv, flow: { hunter: pay(2, 0, 0, 2) } }),
    T7_step_iff_stepFn: () => mk({ pre: live, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1 }, corpus: { params: P, traces: [{ name: 'fab', env: env0, steps: [{ now: 12, input: live, action: TOP, result: null }] }] } }),
    T7_trace_iff_replay: () => mk({ pre: live, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1 }, corpus: { params: P, traces: [{ name: 'fab', env: env0, steps: [{ now: 12, input: live, action: TOP, result: { flow: core.flow({ poolIn: 1 }), state: pr(L({ pool: 11 })) } }] }] } }),
    T8_key_unknown_only_registers: () => mk({ pre: 'keyUnknown', post: live, action: TOP, flow: { poolIn: 1 } }),
    local_progress_unless_checkpoint_convicted_or_key_terminal: () => mk({ pre: live, post: pr(L({ pool: 2 ** 53 })), action: TOP, flow: { poolIn: 1 } }),
    T8_freeze_and_convict_actors_are_proof: () => mk({ pre: live, action: 'poison', kind: 'freeze', ok: false, reason: 'no-quorum' }),
    T10_inert_without_next_keys: () => mk({ pre: frozen, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1 } }),
    T10_only_deposit_restores: () => mk({ pre: frozen, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1 } }),
    T10_current_quorum_never_restores: () => mk({ pre: live, post: pr(L({ pool: 11 })), action: TOP, actor: 'currentQuorum', flow: { poolIn: 1 } }),
    checkpoint_convicted_only_by_conviction: () => mk({ pre: live, action: TOP, post: {checkpointConvicted:{h:{epoch:1,sn:1}}} }),
    trace_to_checkpoint_convicted: () => mk({ pre: live, origin: live, action: TOP, post: {checkpointConvicted:{h:{epoch:1,sn:1}}} }),
    reachable_checkpoint_convicted: () => mk({ pre: 'keyUnknown', origin: 'keyUnknown', action: {register:{refund:1,pool0:10}}, post: {checkpointConvicted:{h:{epoch:1,sn:1}}} }),
    checkpoint_convicted_step_impossible: () => mk({ pre: { checkpointConvicted: { h: { epoch: 1, sn: 1 } } }, post: live, action: TOP }),
    checkpoint_convicted_has_no_local_exit: () => mk({ pre: { checkpointConvicted: { h: { epoch: 1, sn: 1 } } }, post: live, action: TOP }),
    trace_from_checkpoint_convicted: () => mk({ pre: { checkpointConvicted: { h: { epoch: 1, sn: 1 } } }, post: live, action: TOP }),
    T12_key_terminal_is_permanent: () => mk({ pre: 'keyTerminal', post: live, action: TOP, flow: { poolIn: 1 } }),
    trace_from_key_terminal: () => mk({ pre: live, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1 }, origin: 'keyTerminal' }),
    T12_convict_exact: () => mk({ pre: live, post: 'keyTerminal', action: { convict: { payee: 3, commitment: core.commitmentFor(L(), 3, 11, 1) } }, env: dupEnv, flow: {} }),
    T14_pool_decreases_only_by_premium: () => mk({ pre: live, post: pr(L({ pool: 9 })), action: TOP, flow: { poolIn: 1 } }),
    T14_pool_increases_only_by_topup: () => mk({ pre: live, post: rotated({ pool: 20 }), action: ROT(2, 'keep'), env: rotEnv, flow: { hunter: pay(2, 0, 0, 2) } }),
    T15_b_leaves_only_by_freeze: () => mk({ pre: live, post: pr(L({ pool: 11, frozen: true })), action: TOP, flow: { poolIn: 1 } }),
    T15_b_returns_only_by_deposit: () => mk({ pre: frozen, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1 } }),
    T15_freeze_makes_inert: () => mk({ pre: pr(L({ pool: 1 })), post: pr(L({ pool: 1 })), action: { freeze: { "sn'": 2, payee: 2 } }, env: rotEnv, flow: { hunter: pay(2, 0, 5, 0) } }),
    T16_payments_are_named: () => mk({ pre: live, post: pr(L({ pool: 11 })), action: TOP, flow: { poolIn: 1, hunter: pay(2, 0, 0, 3) } }),
    topUp_adds_at_least_premium: () => mk({ pre: live, post: pr(L({ pool: 11, toppedUp: true })), action: TOP, flow: { poolIn: 1 } }),
    second_topUp_refused: () => mk({ pre: toppedUp, post: pr(L({ pool: 12, toppedUp: true })), action: TOP2, flow: { poolIn: 2 } }),
    rotation_clears_topped_up: () => mk({ pre: toppedUp, post: rotated({ toppedUp: true }), action: ROT(2, 'keep'), env: rotEnv, flow: { hunter: pay(2, 0, 0, 2) } }),
    topped_up_set_only_by_topUp: () => mk({ pre: live, post: pr(L({ poisoned: true, toppedUp: true })), action: 'poison', env: rows([{ quorum: [1] }]) }),
    topped_up_cleared_only_by_rotation: () => mk({ pre: toppedUp, post: pr(L({ poisoned: true })), action: 'poison', env: rows([{ quorum: [1] }]) }),
    topped_up_kept_by_poison_and_freeze: () => mk({ pre: pr(L({ pool: 1, toppedUp: true })), post: pr(L({ pool: 1, frozen: true })), action: { freeze: { "sn'": 2, payee: 2 } }, env: rotEnv, flow: { hunter: pay(2, 0, 5, 0) } }),
    topped_up_moves_only_on_evidence: () => mk({ pre: toppedUp, post: pr(L({ pool: 12, toppedUp: true })), action: TOP2, flow: { poolIn: 2 } }),
    at_most_one_topUp_between_rotations: () => mk({ pre: toppedUp, post: pr(L({ pool: 12, toppedUp: true })), action: TOP2, flow: { poolIn: 2 }, origin: live, history: [[3, TOP2], [12, TOP2]] }),
    registration_pool_at_least_premium: () => mk({ pre: 'keyUnknown', post: pr(L({ sn: 0, epoch: 0, pool: 1 })), action: { register: { refund: 1, pool0: 1 } }, flow: { dregIn: 1000, bIn: 5, poolIn: 1 } }),
  };
  return Object.keys(cases).map(name => ({ name, make: cases[name] }));
}
// checkFabricated(core, leanRoot) → {problems, rows, structural}: every declaration of the goals file is
// either a fabricated-violation row that its exact checker reds on, or a structural row naming its falsifier
function checkFabricated(core, leanRoot, skip) {
  const problems = [];
  const inv = goalsClasses(leanRoot);
  problems.push(...inv.problems);
  if (!inv.declared.length) return { problems, rows: 0, structural: 0 };
  const fab = fabricatedViolations(core).filter(f => f.name !== skip);   // `skip`: the removed-thing control
  const have = new Set(fab.map(f => f.name));
  for (const n of each('declarations that need a falsifier', inv.observable)) if (!have.has(n) && !STRUCTURAL_ROWS[n]) problems.push(`declaration ${n} has neither a fabricated violation nor a structural falsifier: its checker can go vacuous unnoticed`);
  for (const n of each('structural rows looked up', Object.keys(STRUCTURAL_ROWS))) { if (!inv.declared.includes(n)) problems.push(`structural row ${n} is not a declaration`); if (have.has(n)) problems.push(`${n} is listed both as structural and as fabricated`); }
  let ran = 0;
  for (const f of fab) {
    ran++;
    if (!inv.observable.includes(f.name)) { problems.push(`fabricated violation ${f.name} names no declaration`); continue; }
    let row;
    try { const { before, after, rec } = f.make(); row = core.theoremReport(before, after, rec)[f.name]; }
    catch (e) { problems.push(`fabricated violation ${f.name}: the checker threw (${e && e.message})`); continue; }
    if (!row) { problems.push(`fabricated violation ${f.name}: no row`); continue; }
    if (!row.exhibited) problems.push(`fabricated violation ${f.name}: the row is not exhibited on its fabricated record (the antecedent did not hold)`);
    else if (row.holds) problems.push(`fabricated violation ${f.name}: the row holds on a record built to violate it (a vacuous checker)`);
  }
  problems.push(...executedAll('fabricated violations', fab.length, ran));
  return { problems, rows: fab.length, structural: Object.keys(STRUCTURAL_ROWS).length };
}
// vacuityPass(coreText, work, leanRoot) → {problems, rows}: each non-structural row's predicates replaced
// with `true` in a scratch core, one at a time; the fabricated table must red on exactly that row
const ROW_NEEDLE = '  const row = (name, exhibited, checks) => {\n';
async function vacuityPass(coreText, work, leanRoot) {
  const problems = [];
  if (!coreText.includes(ROW_NEEDLE)) return { problems: ['vacuity pass: the row() needle is not in the core'], rows: 0 };
  const base = await import(pathToFileURL(CORE).href + '?v=' + Date.now());
  const names = fabricatedViolations(base).map(f => f.name);
  let ran = 0;
  for (const name of names) {
    ran++;
    const t = coreText.replace(ROW_NEEDLE, () => `${ROW_NEEDLE}    if (name === '${name}') { const c0 = checks; checks = () => c0().map(x => [true, x[1]]); }\n`);
    const p = join(work, 'vac-' + name + '.mjs'); writeFileSync(p, t);
    const core = await import(pathToFileURL(p).href);
    const r = checkFabricated(core, leanRoot);
    const hit = r.problems.find(x => x.startsWith(`fabricated violation ${name}:`) && /holds on a record built to violate it/.test(x));
    if (!hit) problems.push(`vacuity: ${name} made unconditionally true was not caught by its fabricated violation (${r.problems.length ? r.problems.slice(0, 2).join(' | ') : 'no problem reported'})`);
    const others = [...each('problems of the vacuous core sorted', r.problems)].filter(x => !x.startsWith(`fabricated violation ${name}:`));
    if (others.length) problems.push(`vacuity: making ${name} true reddened other rows: ${others.slice(0, 2).join(' | ')}`);
  }
  problems.push(...executedAll('vacuity rows', names.length, ran));
  return { problems, rows: ran };
}

/* --- the suite ------------------------------------------------------------ */

async function runSuite(opts) {
  opts = { ...opts, leanRoot: opts.leanRoot || LEAN_ROOT };
  const core = await import(pathToFileURL(opts.core || CORE).href + '?t=' + Date.now() + Math.random());
  const rows = [], problems = [];
  let corpus = null;
  try { corpus = core.parseJsonExact(readFileSync(CORPUS, 'utf8')); } catch (e) { problems.push('corpus unreadable or lossy: ' + e.message); }
  const files = readdirSync(opts.scenarios || SCENARIOS).filter(f => f.endsWith('.json')).sort();
  if (files.length !== PLAYED.length) problems.push(`scenario files: ${files.length}, expected ${PLAYED.length}`);
  const asserted = new Set(), stories = new Set(), timelines = {};
  let steps = 0, replayed = 0;
  for (const f of files) {
    let sc;
    try { sc = core.parseJsonExact(readFileSync(join(opts.scenarios || SCENARIOS, f), 'utf8')); }
    catch (e) { problems.push(`${f}: unreadable or lossy: ${e.message}`); continue; }
    if (!Number.isInteger(sc.story) || stories.has(sc.story)) problems.push(`${f}: story number missing or duplicated`);
    stories.add(sc.story);
    if (!Array.isArray(sc.steps) || !sc.steps.length) { problems.push(`${f}: no steps`); continue; }
    const r = runScenario(core, sc, f, corpus);
    replayed++;
    problems.push(...executedAll(`${f}: steps replayed`, sc.steps.length + (sc.forks || []).reduce((n, fork) => n + fork.steps.length, 0), r.timeline.length));
    r.asserted.forEach(x => asserted.add(x));
    steps += r.stepsRun; timelines[f] = r.timeline;
    rows.push({ item: `story ${String(sc.story).padStart(2)} ${sc.title}`, steps: r.stepsRun, exhibits: r.exhibitedIds.size, ok: !r.problems.length });
    problems.push(...r.problems);
  }
  problems.push(...executedAll('scenario files replayed', files.length, replayed));
  for (const n of each('played stories that need a scenario', PLAYED)) if (!stories.has(n)) problems.push(`story ${n} has no scenario`);
  for (const n of each('retired stories that must have none', RETIRED)) if (stories.has(n)) problems.push(`story ${n} is retired but still has a scenario`);
  if (STORY_NUMBERS.length !== 15 || [...each.noting('story numbers held in order', STORY_NUMBERS, problems)].some((n, i) => n !== i + 1)) problems.push('the story register does not keep the numbers 1 to 15');
  // exact Nat
  const nat = checkExactNat(core, corpus);
  nat.asserted.forEach(x => asserted.add(x));
  rows.push({ item: `exact Nat: ${nat.boundaries} non-Nat values refused by name at every real entry point (step, replay, attempt, consumable, checkCorpus); 2^53 arithmetic refused, never rounded`, ok: !nat.problems.length });
  problems.push(...nat.problems);
  // the system level
  const sys = checkLocalSessions(core, corpus);
  (sys.asserted || new Set()).forEach(x => asserted.add(x));
  rows.push({ item: `local sessions: ${sys.transitions} multi-AID transitions (${sys.accepted || 0} accepted, ${sys.nonRegisterShown || 0} non-registration); frame checks, no SysStep claim`, ok: !sys.problems.length });
  problems.push(...sys.problems);
  // The actual system has proof-carrying registration and associated receipts.
  try { execFileSync(process.execPath, [join(HERE, 'checkpoint-system-checks.mjs')], {stdio:'pipe'}); rows.push({item:'associated SysStep replay: 33 cells; all eight system rows and their checker controls',ok:true}); } catch(e) { problems.push('associated system checks RED: '+String(e.stderr)); }
  // Local terminal refusal is checked on the exact model grid; the actual
  // system journey independently reaches the terminal key through its receipt.
  const terminal=core.step(corpus.params,core.emptyEnv(),{topUp:{x:0}},0,'keyTerminal');
  if(terminal.ok||terminal.reason!=='key-terminal')problems.push('terminal local state admitted an action');else asserted.add(terminal.reason);
  // Key terminal is reached only through the associated system fold, so no local
  // story step starts there. Every Lean grid action is attempted from the grid's
  // key-terminal state (a seeded component fixture, not a connected journey) and
  // every checker row must hold; the value row of a terminal key must be exhibited.
  let terminalShown = 0, terminalAttempts = 0;
  for (const st of corpus.grid.states.filter(s => core.stateKind(s) === 'keyTerminal')) for (const a of corpus.grid.actions) {
    const rec = core.attempt(core.seed(core.newSession(corpus.params, { corpus }), st), a, 0).record;
    terminalAttempts++;
    const failing = [...each.noting('theorems of an attempt from Key terminal', Object.keys(rec.theorems), problems)].filter(id => !rec.theorems[id].holds);
    if (failing.length) problems.push(`key-terminal state, action ${core.canon(a)}: theorem VIOLATED: ` + failing.map(id => id + ' (' + rec.theorems[id].notes.join('; ') + ')').join(' · '));
    if (rec.theorems.key_terminal_holds_no_bonds_or_pool && rec.theorems.key_terminal_holds_no_bonds_or_pool.exhibited) terminalShown++;
  }
  problems.push(...executedAll('key-terminal grid attempts', corpus.grid.states.filter(s => core.stateKind(s) === 'keyTerminal').length * corpus.grid.actions.length, terminalAttempts));
  rows.push({ item: `key-terminal state observations: ${terminalAttempts} grid actions attempted from Key terminal, every row holding`, ok: terminalAttempts > 0 && terminalShown === terminalAttempts });
  if (!terminalAttempts || terminalShown !== terminalAttempts) problems.push(`key_terminal_holds_no_bonds_or_pool exhibited on ${terminalShown} of ${terminalAttempts} attempts from Key terminal`);
  // reason coverage
  const missing = [...each.noting('refusal reasons looked for among the asserted', core.REASONS, problems)].filter(r => !asserted.has(r));
  rows.push({ item: `refusal reasons asserted ${asserted.size}/${core.REASONS.length}`, ok: !missing.length });
  if (missing.length) problems.push('refusal reasons never asserted: ' + missing.join(', '));
  const unknown = [...each.noting('asserted reasons looked for in the core', [...asserted], problems)].filter(r => !core.REASONS.includes(r));
  if (unknown.length) problems.push('scenarios assert reasons the core cannot produce: ' + unknown.join(', '));
  const dumb = [...each.noting('refusal reasons explained', core.REASONS, problems)].filter(r => typeof core.explain({ ok: false, reason: r, action: 'poison', pre: 'keyUnknown', field: 'x', slot: 0, now: 0 }, core.newSession({ D: 1, B: 1, P: 1, W: 1 })) !== 'string');
  if (dumb.length) problems.push('reasons without explanation: ' + dumb.join(', '));
  const bare = [...each.noting('theorem groups read for a statement and Lean names', core.THEOREMS, problems)].filter(t => !t.plain || !t.lean || !t.lean.length);
  if (bare.length) problems.push('theorems without plain statement or Lean names: ' + bare.map(t => t.id).join(', '));
  rows.push({ item: `theorem groups ${core.THEOREMS.length} (T11, T13 absent from the Lean)`, ok: core.THEOREMS.length === 14 });
  if (core.THEOREMS.length !== 14) problems.push(`theorem groups: ${core.THEOREMS.length}, expected 14`);
  // reconciliation
  let clausesDoc = null;
  try { clausesDoc = core.parseJsonExact(readFileSync(opts.clauses || CLAUSES, 'utf8')); } catch (e) { problems.push('clauses table unreadable: ' + e.message); }
  if (clausesDoc) {
    const tr = checkTheoremRows(core, opts.leanRoot || LEAN_ROOT);
    problems.push(...tr.problems);
    rows.push({ item: `theorem rows: ${tr.observable} step-record / ${tr.proofOnly} inversion of ${tr.rows} declarations (CheckpointGoals.lean, and ${tr.commitment.bound} of the ${tr.commitment.declared} theorems of CheckpointCommitmentGoals.lean, bound by name); step-record identities match checker rows and lamps exactly`, ok: !tr.problems.length });
    const inversions = checkInversions(core, opts.leanRoot || LEAN_ROOT, corpus);
    problems.push(...inversions.problems);
    rows.push({ item: `inversions: ${inversions.checks} iff instances; ${inversions.controls} changed-flow negative controls`, ok: !inversions.problems.length });
    const cl = checkClauses(core, clausesDoc, readFileSync(STORIES, 'utf8'), timelines, opts.leanRoot || LEAN_ROOT);
    rows.push({ item: `story reconciliation: ${cl.clauses} clauses, ${cl.anchored} atomic claims anchored in the part of a Lean declaration their kind names, with a semantic tie, ${cl.fragments} story fragments classified; ${cl.hyps} Step guard hypotheses all claimed by a refusal name; ${cl.matrix.length} distinctive clauses exercised`, ok: !cl.problems.length });
    problems.push(...cl.problems);
    if (opts.printMatrix) for (const m of cl.matrix) console.log(`  ${m.hit ? '✓' : '✗'}  ${m.id.padEnd(32)} story ${String(m.story).padStart(2)}  ${m.hit ? m.hit.file + ' step ' + m.hit.step : '—'}  ${m.clause}`);
  }
  // every checker row is falsifiable: the fabricated violations (structural rows name their falsifier)
  const fb = checkFabricated(core, opts.leanRoot || LEAN_ROOT, opts.fabricatedSkip);
  rows.push({ item: `fabricated violations: ${fb.rows} declarations each red on a record built to violate its exact checker row; ${fb.structural} structural rows (${Object.keys(STRUCTURAL_ROWS).join(', ')}) name the --selftest control that reds them`, ok: !fb.problems.length });
  problems.push(...fb.problems);
  // build --check
  if (!opts.skipBuild) {
    try {
      execFileSync(process.execPath, [BUILD, '--check', ...(opts.html ? ['--html', opts.html] : []), ...(opts.core ? ['--core', opts.core] : [])], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
      rows.push({ item: 'build --check (core slices, scenarios, corpus, docs copy)', ok: true });
    } catch (e) { rows.push({ item: 'build --check', ok: false }); problems.push('build --check RED: ' + String(e.stdout || '').trim() + ' ' + String(e.stderr || '').trim()); }
  }
  // the reference template: the page and the stored assets are one identity
  if (!opts.skipTemplate) {
    try {
      execFileSync(process.execPath, [TEMPLATE_TOOL, 'check', opts.html || HTML, opts.templateDir || TEMPLATE_DIR], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
      rows.push({ item: 'page template check (page.css, page-skeleton.html, page-ids.txt, page-template.html identical to the page)', ok: true });
    } catch (e) { rows.push({ item: 'page template check', ok: false }); problems.push('page template check RED: ' + (String(e.stdout || '') + String(e.stderr || '')).trim().split('\n').slice(0, 5).join(' | ')); }
  }
  // page smoke
  let html;
  try { html = readFileSync(opts.html || HTML, 'utf8'); } catch (e) { problems.push('page unreadable: ' + e.message); }
  if (html) {
    const s = pageSmoke(core, html);
    rows.push({ item: 'page smoke (minimal DOM: picker, tree, where, next moves, play, scene, scrubber, evidence, slot, lamps, theme, chart, ?selftest=1)', ok: !s.problems.length });
    problems.push(...s.problems);
  }
  return { rows, problems, steps };
}

function printTable(r) {
  const w = Math.max(...r.rows.map(x => x.item.length));
  for (const row of r.rows) console.log(`${row.ok ? 'PASS' : 'FAIL'}  ${row.item.padEnd(w)}` + (row.steps !== undefined ? `  steps=${row.steps} exhibits=${row.exhibits}` : ''));
  console.log(`${r.problems.length ? 'RED' : 'GREEN'}: ${r.rows.length} items, ${r.steps} story steps replayed` + (r.problems.length ? `, ${r.problems.length} problems` : ''));
  r.problems.forEach(p => console.error(' - ' + p));
}

/* --- selftest: negative controls, then GREEN ---------------------------- */

// The four sections of the suite, known by these names and not by their place in the roster
const SUITE = {
  substituted: 'inversion mappings missing or substituted are refused',
  vacuousComparator: 'an inversion comparator that agrees with everything is caught',
  vacuityRows: 'vacuity pass over the checker rows',
  production: 'the production suite is green',
};

// --part k/n runs that share of the roster (checkpoint-simulator-selftest-roster.txt); --receipt FILE says what ran
async function selftest(work) {
  const part = argPath('--part') || '1/1';
  const names = roster(), mine = share(names.all, part), ran = [];
  const coreText = readFileSync(CORE, 'utf8');
  const htmlText = readFileSync(HTML, 'utf8');
  const controlCore = await import(pathToFileURL(CORE).href);
  const controlCorpus = JSON.parse(readFileSync(CORPUS, 'utf8'));
  const counts = [...controlsOf.checkpointScenario, ...loopControls('checkpoint-simulator-scenario-gate.mjs', { modes: { 'problems of the vacuous core sorted': ['--vacuity'] } }), ...loopControls('checkpoint-system-checks.mjs')];
  const unlisted = [...listProblems('suite controls', names.suite, Object.values(SUITE)),
    ...listProblems('count controls', names.count, counts.map(c => c.name))];
  if (unlisted.length) { console.error('SELFTEST RED: ' + unlisted.join('; ')); return 1; }
  const countsHere = counts.filter(c => mine.has(c.name));
  // one job each when the parts already run side by side
  if (countsHere.length) ran.push(...await countControls(countsHere, { jobs: part === '1/1' ? 6 : 1 }));
  if (mine.has(SUITE.substituted)) {
    const wrongMappings = [INVERSION_NAMES.slice(1), INVERSION_NAMES.map(n => n === 'Step.register_iff' ? 'Step.registerx_iff' : n)];
    let wrongMappingsRefused = 0;
    for (const names of wrongMappings) {
      const r = checkInversions(controlCore, LEAN_ROOT, controlCorpus, names);
      if (!r.problems.includes('inversion mapping missing Step.register_iff')) throw new Error('inversion identity control was not caught');
      wrongMappingsRefused++;
    }
    const uncaught = executedAll('inversion identity controls', wrongMappings.length, wrongMappingsRefused);
    if (uncaught.length) throw new Error(uncaught.join('; '));
    ran.push(SUITE.substituted);
    console.log('negative controls: missing and same-count substituted inversion mappings refused');
  }
  if (mine.has(SUITE.vacuousComparator)) {
    const vacuousInversions = checkInversions(controlCore, LEAN_ROOT, controlCorpus, INVERSION_NAMES, () => true);
    const caughtOn = INVERSION_NAMES.filter(n => vacuousInversions.problems.includes(n + ': changed-flow negative control did not fail'));
    const missedOn = executedAll('inversion names an agreeable comparator is caught on', INVERSION_NAMES.length, caughtOn.length);
    if (vacuousInversions.controls !== 0 || missedOn.length)
      throw new Error('vacuous inversion comparator escaped its negative controls: ' + missedOn.join('; '));
    ran.push(SUITE.vacuousComparator);
    console.log('negative controls: an inversion comparator that agrees with everything is caught');
  }
  const mutant = (name, edits) => {
    let t = coreText;
    for (const [needle, repl] of edits) { if (!t.includes(needle)) throw new Error(`selftest ${name}: needle not found: ${needle.slice(0, 60)}`); t = t.replace(needle, repl); }
    const p = join(work, name + '.mjs'); writeFileSync(p, t); return p;
  };
  const scenariosCopy = (edit) => { const d = join(work, 'sc-' + Math.random().toString(36).slice(2)); mkdirSync(d, { recursive: true }); cpSync(SCENARIOS, d, { recursive: true }); edit(d); return d; };
  const topUp = "const pool2 = natAdd(l.pool, a.topUp.x); if (pool2 === null) return refuse('invalid-nat', 'pool');";
  const withClauses = (name, edit) => { const j = JSON.parse(readFileSync(CLAUSES, 'utf8')); edit(j); const p = join(work, name); writeFileSync(p, JSON.stringify(j)); return { clauses: p, skipBuild: true }; };
  const leanScratch = (name, file, needle, repl) => {
    const root = join(work, name);
    mkdirSync(join(root, 'lean', 'CardanoKeri'), { recursive: true });
    for (const f of ['Checkpoint.lean', 'CheckpointGoals.lean', 'CheckpointCommitmentGoals.lean']) {
      let s = readFileSync(join(LEAN_ROOT, 'lean', 'CardanoKeri', f), 'utf8');
      if (f === file) {
        if (!s.includes(needle)) throw new Error(`selftest ${name}: needle not found: ${needle.slice(0, 80)}`);
        const n = s.split(needle).length - 1;
        if (n !== 1) throw new Error(`selftest ${name}: needle hits ${n}, expected 1`);
        s = s.replace(needle, repl);
        if (s.includes(needle)) throw new Error(`selftest ${name}: mutation did not apply`);
      }
      writeFileSync(join(root, 'lean', 'CardanoKeri', f), s);
    }
    return { leanRoot: root, skipBuild: true, skipTemplate: true };
  };
  const leanDups = (name, edits) => {
    const root = join(work, name);
    mkdirSync(join(root, 'lean', 'CardanoKeri'), { recursive: true });
    for (const f of ['Checkpoint.lean', 'CheckpointGoals.lean', 'CheckpointCommitmentGoals.lean']) {
      let s = readFileSync(join(LEAN_ROOT, 'lean', 'CardanoKeri', f), 'utf8');
      const e = edits.find(x => x.file === f);
      if (e) {
        if (!s.includes(e.needle)) throw new Error(`selftest ${name}: needle not found: ${e.needle.slice(0, 80)}`);
        const before = s.split(e.needle).length - 1;
        if (before !== 1) throw new Error(`selftest ${name}: needle hits ${before}, expected 1`);
        s = s.replace(e.needle, e.repl);
        const after = s.split(e.needle).length - 1;
        if (after !== 2) throw new Error(`selftest ${name}: mutation did not yield 2 occurrences (got ${after})`);
      }
      writeFileSync(join(root, 'lean', 'CardanoKeri', f), s);
    }
    return { leanRoot: root, skipBuild: true, skipTemplate: true };
  };
  const dupTh = { file: 'CheckpointGoals.lean', needle: 'theorem T1_sn_monotone (p : Params)', repl: 'theorem T1_sn_monotone (p : Params)\ntheorem T1_sn_monotone (p : Params)' };
  const dupCtor = { file: 'Checkpoint.lean', needle: '| register (now : Slot)', repl: '| register (now : Slot)\n  | register (now : Slot)' };
  const controls = [
    { name: 'duplicate theorem and Step constructor identities both applied', expect: /duplicate theorem identity T1_sn_monotone[\s\S]*duplicate Step constructor identity Step\.register/,
      make: () => leanDups('m-dup-both', [dupTh, dupCtor]) },
    { name: 'duplicate theorem identity: T1_sn_monotone occurs twice', expect: /duplicate theorem identity T1_sn_monotone/,
      make: () => leanDups('m-dup-th', [dupTh]) },
    { name: 'duplicate Step constructor identity: Step.register occurs twice', expect: /duplicate Step constructor identity Step\.register/,
      make: () => leanDups('m-dup-ctor', [dupCtor]) },
    { name: 'dotted discovery: T1_sn_monotone becomes T1.sn_monotone', expect: /theorem T1\.sn_monotone is declared in the Lean but has no checker row/,
      make: () => leanScratch('m-dotted', 'CheckpointGoals.lean', 'theorem T1_sn_monotone (p : Params)', 'theorem T1.sn_monotone (p : Params)') },
    { name: 'same-count observable substitution: T1_sn_monotone → T1_sn_monotonex', expect: /theorem T1_sn_monotonex is declared in the Lean but has no checker row/,
      make: () => leanScratch('m-obs-sub', 'CheckpointGoals.lean', 'theorem T1_sn_monotone (p : Params)', 'theorem T1_sn_monotonex (p : Params)') },
    { name: 'inversion substitution: Step.register_iff → Step.registerx_iff', expect: /proof-only identity missing Step\.register_iff/,
      make: () => leanScratch('m-inv-sub', 'CheckpointGoals.lean', 'theorem Step.register_iff', 'theorem Step.registerx_iff') },
    { name: 'inversion removal: Step.register_iff is no longer a theorem', expect: /proof-only identity missing Step\.register_iff/,
      make: () => leanScratch('m-inv-del', 'CheckpointGoals.lean', 'theorem Step.register_iff', 'def Step.register_iff') },
    { name: 'invalid proof-only entry: T1_sn_monotone renamed Step.fake_iff', expect: /proof-only: Step\.fake_iff does not meet the Step\.<constructor>_iff join criterion/,
      make: () => leanScratch('m-inv-fake', 'CheckpointGoals.lean', 'theorem T1_sn_monotone (p : Params)', 'theorem Step.fake_iff (p : Params)') },
    { name: 'class boundary: Step.register constructor renamed, join breaks', expect: /proof-only identity missing Step\.registerx_iff|proof-only: Step\.register_iff does not meet the Step\.<constructor>_iff join criterion/,
      make: () => leanScratch('m-ctor-renamed', 'Checkpoint.lean', '| register (now : Slot)', '| registerx (now : Slot)') },
    { name: 'scenario with a flipped expectation', expect: /expected ok=false, got ok=true/,
      make: () => ({ scenarios: scenariosCopy(d => { const f = join(d, '02-hal-lands-and-is-paid.json'); const sc = JSON.parse(readFileSync(f, 'utf8')); sc.steps[2].expect.ok = false; sc.steps[2].expect.reason = 'no-quorum'; writeFileSync(f, JSON.stringify(sc)); }), skipBuild: true }) },
    { name: 'core guard flipped: a rotation at a sequence not later than the checkpoint’s lands', expect: /expected ok=false, got ok=true|theorem VIOLATED: .*T(1|7)/,
      make: () => ({ core: mutant('m-rotate-sequence', [["      if (!(l.sn < sn2)) return refuse('sequence-not-later');\n      const epoch2 = natAdd(l.epoch, 1);", "      const epoch2 = natAdd(l.epoch, 1);"]]), skipBuild: true }) },
    { name: 'core effect changed: a paid rotation pays the premium to the refund address, not to the payee', expect: /flow mismatch|theorem VIOLATED: .*T(16|7)/,
      make: () => ({ core: mutant('m-rotate-payee', [["      if (p.P <= l.pool) return some({ bIn, hunter: payment(payee, 0, 0, p.P) }, checkpointLive({ ...next, pool: l.pool - p.P }));", "      if (p.P <= l.pool) return some({ bIn, hunter: payment(l.refundTo, 0, 0, p.P) }, checkpointLive({ ...next, pool: l.pool - p.P }));"]]), skipBuild: true }) },
    { name: 'core guard flipped: a checkpoint is convicted without a proof against its key state', expect: /expected ok=false, got ok=true|theorem VIOLATED: .*T(12|5|7)/,
      make: () => ({ core: mutant('m-convict', [["      if (!envAcceptsRival(env, l.epoch, l.sn, aid)) return refuse('no-duplicity-proof');\n", ""]]), skipBuild: true }) },
    { name: 'core guard flipped: a convicted checkpoint takes a local step', expect: /expected reason «checkpoint-convicted»|expected ok=false, got ok=true|theorem VIOLATED: .*pending/,
      make: () => ({ core: mutant('m-convicted-local', [["  if (sk === 'checkpointConvicted') return refuse('checkpoint-convicted');\n", "  if (sk === 'checkpointConvicted') return refuse('key-unknown-needs-register');\n"]]), skipBuild: true }) },
    { name: 'core effect changed: a deposit restarts juvenility (D-040 says it does not)', expect: /live datum mismatch|theorem VIOLATED: .*T(5|10|7)/,
      make: () => ({ core: mutant('m-deposit-ages', [["      if (op === 'deposit') next.frozen = false;", "      if (op === 'deposit') { next.frozen = false; next.bornAt = now; }"]]), skipBuild: true }) },
    { name: 'core effect changed: a rotation moves the refund address to its payee (T6_refund_fixed)', expect: /theorem VIOLATED: .*T6|live datum mismatch|state mismatch/,
      make: () => ({ core: mutant('m-refund-moved', [["      const next = { ...l, sn: sn2, epoch: epoch2, poisoned: false, toppedUp: false };", "      const next = { ...l, sn: sn2, epoch: epoch2, poisoned: false, toppedUp: false, refundTo: payee };"]]), skipBuild: true }) },
    { name: 'core guard weakened: a deposit lands without the new keys’ signature (T6_deposit_requires_new_keys)', expect: /expected ok=false, got ok=true|theorem VIOLATED: .*T(6|7)/,
      make: () => ({ core: mutant('m-deposit-unsigned', [["const bondOpOk = (env, e, op) => op === 'keep' || envDepositAuthorized(env, e);", "const bondOpOk = (env, e, op) => true;"]]), skipBuild: true }) },
    { name: 'a theorem row deleted from the core (T1_rotate_strict has no checker)', expect: /theorem T1_rotate_strict is declared in the Lean but has no checker row/,
      make: () => ({ core: mutant('m-row-deleted', [["  row('T1_rotate_strict', ok && pp && rot, () => [[lp.sn < lq.sn, 'a rotation did not increase the sequence']]);\n", ""]]), skipBuild: true }) },
    { name: 'a theorem row renamed in the core (T1_rotate_strict → T1_rotate_strictly)', expect: /theorem T1_rotate_strict is declared in the Lean but has no checker row|checker row T1_rotate_strictly names no theorem/,
      make: () => ({ core: mutant('m-row-renamed', [["  row('T1_rotate_strict', ok && pp && rot,", "  row('T1_rotate_strictly', ok && pp && rot,"]]), skipBuild: true }) },
    { name: 'a declaration dropped from its lamp (the auditor’s delete_mapping)', expect: /theorem T1_rotate_strict is listed by 0 lamps/,
      make: () => ({ core: mutant('m-lamp-drop', [["    lean: ['T1_sn_monotone', 'T1_rotate_strict', 'T1_sn_monotone_all',", "    lean: ['T1_sn_monotone', 'T1_sn_monotone_all',"]]), skipBuild: true }) },
    { name: 'story 15’s first atom deleted (the pair shares a phrase; identity is the id)', expect: /story 15: atom 15\.consumable-present is declared by the story but absent/,
      make: () => withClauses('clauses-atom-deleted.json', j => { const i = j.clauses.findIndex(c => c.id === '15.consumable-present'); j.clauses.splice(i, 1); }) },
    { name: 'story 15’s second atom deleted', expect: /story 15: atom 15\.consumable-frozen is declared by the story but absent/,
      make: () => withClauses('clauses-atom-deleted-2.json', j => { const i = j.clauses.findIndex(c => c.id === '15.consumable-frozen'); j.clauses.splice(i, 1); }) },
    { name: 'story 15’s first atom duplicated in place of the second', expect: /atom 15\.consumable-present appears twice|atom 15\.consumable-frozen is declared by the story but absent/,
      make: () => withClauses('clauses-atom-duplicated.json', j => { const i = j.clauses.findIndex(c => c.id === '15.consumable-frozen'); j.clauses[i] = JSON.parse(JSON.stringify(j.clauses.find(c => c.id === '15.consumable-present'))); }) },
    { name: 'theorem property seeded to lie: T6 conservation on the pool', expect: /theorem VIOLATED: .*T6/,
      make: () => ({ core: mutant('m-t6', [['[big(hi.pool) + big(f.poolIn) === big(ho.pool)', '[big(hi.pool) + big(f.poolIn) + 1n === big(ho.pool)']]), skipBuild: true, skipTemplate: true }) },
    { name: 'a checker made vacuous: T1_sn_monotone’s predicate replaced by true (the auditor’s survivor)', expect: /fabricated violation T1_sn_monotone: the row holds on a record built to violate it/,
      make: () => ({ core: mutant('m-vacuous-t1', [[ROW_NEEDLE, ROW_NEEDLE + "    if (name === 'T1_sn_monotone') { const c0 = checks; checks = () => c0().map(x => [true, x[1]]); }\n"]]), skipBuild: true, skipTemplate: true }) },
    { name: 'a fabricated violation dropped from the table (T14_pool_decreases_only_by_premium has no falsifier)', expect: /declaration T14_pool_decreases_only_by_premium has neither a fabricated violation nor a structural falsifier/,
      make: () => ({ fabricatedSkip: 'T14_pool_decreases_only_by_premium', skipBuild: true, skipTemplate: true }) },
    { name: 'structural row m-consumableB: the consumer’s Bool mirror drops the freeze bit (consumableStateB_iff must red)', expect: /theorem VIOLATED: .*consumableStateB_iff/,
      make: () => ({ core: mutant('m-consumableB', [["const consumableB = (p, now, s) => { const l = liveOf(s); return !!l && l.frozen === false && l.poisoned === false", "const consumableB = (p, now, s) => { const l = liveOf(s); return !!l && l.poisoned === false"]]), skipBuild: true, skipTemplate: true }) },
    { name: 'convicted consumer observation admits custody', expect: /theorem VIOLATED: .*checkpoint_convicted_consumer_refused/,
      make: () => ({ core: mutant('m-convicted-consumer', [["const consumableB = (p, now, s) => {", "const consumableB = (p, now, s) => { if (stateKind(s) === 'checkpointConvicted') return true;"]]), skipBuild: true, skipTemplate: true }) },
    { name: 'convicted custody observation drops its representative', expect: /theorem VIOLATED: .*checkpoint_convicted_custody_observations/,
      make: () => ({ core: mutant('m-convicted-token', [["const representativeHeld = s => hasOutput(s) ? 1 : 0;", "const representativeHeld = s => stateKind(s) === 'checkpointConvicted' ? 0 : hasOutput(s) ? 1 : 0;"]]), skipBuild: true, skipTemplate: true }) },
    { name: 'structural row m-held-dreg: held() returns no conviction bond for a live checkpoint (T10_bonds_are_observable must red)', expect: /theorem VIOLATED: .*T10_bonds_are_observable/,
      make: () => ({ core: mutant('m-held-dreg', [["return l ? { dreg: p.D, b: bHeldOf(p, l), pool: l.pool }", "return l ? { dreg: 0, b: bHeldOf(p, l), pool: l.pool }"]]), skipBuild: true, skipTemplate: true }) },
    { name: 'structural row m-held-key-terminal: held() returns a pool for a key-terminal state (key_terminal_holds_no_bonds_or_pool must red)', expect: /theorem VIOLATED: .*key_terminal_holds_no_bonds_or_pool/,
      make: () => ({ core: mutant('m-held-key-terminal', [["pool: l.pool } : { dreg: 0, b: 0, pool: 0 }; };", "pool: l.pool } : s === 'keyTerminal' ? { dreg: 0, b: 0, pool: 1 } : { dreg: 0, b: 0, pool: 0 }; };"]]), skipBuild: true, skipTemplate: true }) },
    { name: 'the stored template drifts from the page (page.css with one rule changed)', expect: /page template check RED: .*DRIFT/,
      make: () => { const d = join(work, 'tpl-' + Math.random().toString(36).slice(2)); cpSync(TEMPLATE_DIR, d, { recursive: true }); const css = join(d, 'page.css'); writeFileSync(css, readFileSync(css, 'utf8').replace('#scene .utxo.absent', '#scene .utxo.gone')); return { templateDir: d, skipBuild: true }; } },
    { name: 'page with its tree removed', expect: /page raised on load|the tree draws/,
      make: () => { const p = join(work, 'page-m3.html'); writeFileSync(p, htmlText.replace('<svg id="tree"', '<svg id="tre"')); return { html: p, skipBuild: true }; } },
    { name: 'page with its scene removed', expect: /the scene draws 0 entities|page raised on load|no fx layer/,
      make: () => { const p = join(work, 'page-m2.html'); writeFileSync(p, htmlText.replace('<svg id="scene"', '<svg id="scen"')); return { html: p, skipBuild: true }; } },
    { name: 'page with the story picker removed', expect: /no #story-picker|picker lists|page raised on load/,
      make: () => { const p = join(work, 'page-m1.html'); writeFileSync(p, htmlText.replace('id="story-picker"', 'id="story-pickr"')); return { html: p, skipBuild: true }; } },
    { name: 'core that rounds at 2^53 (isNat relaxed, sum unguarded)', expect: /isNat accepts 9007199254740992|accepted a top-up .* T6\/T14 flagged|precision/,
      make: () => ({ core: mutant('m-nat', [["const isNat = v => typeof v === 'number' && Number.isSafeInteger(v) && v >= 0;", "const isNat = v => typeof v === 'number' && Number.isInteger(v) && v >= 0;"],
        ['const natAdd = (a, b) => { const s = a + b; return isNat(s) && BigInt(a) + BigInt(b) === BigInt(s) ? s : null; };', 'const natAdd = (a, b) => a + b;']]), skipBuild: true }) },
    { name: 'step skips the state and evidence validation (the helper stays; the real boundary is open)', expect: /step topUp 2 on a live state with sn=9007199254740992: expected invalid-nat\/sn, got ok/,
      make: () => ({ core: mutant('m-step-boundary', [["  const sv = validateState(state); if (sv) return refuse(sv.reason, sv.field);\n  const ev = validateEnv(env); if (ev) return refuse(ev.reason, ev.field);\n  const a = na.action, kind = na.kind;", "  const a = na.action, kind = na.kind;"]]), skipBuild: true }) },
    { name: 'replay skips its own boundary (a corrupted origin with no steps passes)', expect: /replay with no steps from a live state with sn=9007199254740992: expected invalid-nat\/sn, got ok/,
      make: () => ({ core: mutant('m-replay-boundary', [["  const sv = validateState(state); if (sv) return refuse(null, sv.reason, sv.field);\n  const ev = validateEnv(env); if (ev) return refuse(null, ev.reason, ev.field);\n", ""]]), skipBuild: true }) },
    { name: 'consumable reads a non-state (verdict on a 2^53 bornAt)', expect: /consumable on a live state with bornAt=9007199254740992: expected verdict invalid-nat\/bornAt, got/,
      make: () => ({ core: mutant('m-consumable-boundary', [["  const sv = validateState(state); if (sv) return refused(sv.reason, sv.field);\n  const l = liveOf(state);", "  const l = liveOf(state);"]]), skipBuild: true }) },
    { name: 'the state boundary accepts two constructors at once and strangers beside one', expect: /step on non-state .*"checkpointConvicted".*"checkpointLive".*: expected invalid-state\/checkpointLive, got ok/,
      make: () => ({ core: mutant('m-state-ctor', [["  const stranger = keys.find(x => !STATE_CTORS.includes(x));\n  if (stranger !== undefined) return bad('invalid-state', stranger, `${stranger} is not a constructor of State`);\n  if (keys.length !== 1) return bad('invalid-state', keys.length ? keys[1] : 'state', keys.length ? `${keys[0]} and ${keys[1]} at once: a state is one constructor` : 'unknown state shape');\n  const k = keys[0];", "  const k = keys.find(x => STATE_CTORS.includes(x)) || 'state';"]]), skipBuild: true }) },
    { name: 'the trace verifier validates inputs only, so a Lean-side result beyond the bound is a parity difference', expect: /checkCorpus on a corpus with grid cell result state pool=9007199254740992: no invalid-nat\/pool reason/,
      make: () => ({ core: mutant('m-corpus-results', [["  const badResult = (where, r) => { if (r === null) return false;", "  const badResult = (where, r) => { if (true) return false;"]]), skipBuild: true }) },
    { name: 'the trace verifier replays a corrupted corpus cell without refusing it by name', expect: /checkCorpus on a corpus with grid state \d+ pool=9007199254740992(: no invalid-nat\/pool reason| threw instead of refusing)/,
      make: () => ({ core: mutant('m-corpus-boundary', [["  if (reasons.length) return { applied, refused, cons, theoremChecks, storyCells: 0, reasons };\n", "  reasons.length = 0;\n"]]), skipBuild: true }) },
    { name: 'wrong transition: top-up adds one more (T7 must red against the Lean cell)', expect: /theorem VIOLATED: .*T7\w* \(.*differs from Lean/,
      make: () => ({ core: mutant('m-t7', [[topUp, "const pool2 = natAdd(l.pool, a.topUp.x + 1); if (pool2 === null) return refuse('invalid-nat', 'pool');"]]), skipBuild: true }) },
    { name: 'the local session cache drops another AID leaf', expect: /local session frame: another AID leaf changed/,
      make: () => ({ core: mutant('m-t8', [["const leaves = res.ok ? { ...s.leaves, [aid]: leafOf(record.state) } : s.leaves;", "const leaves = res.ok ? { [aid]: leafOf(record.state) } : s.leaves;"]]), skipBuild: true }) },
    { name: 'transition that reads W (differs at W = 2; T9 must red)', expect: /theorem VIOLATED: .*T9\w* \(the transition read W/,
      make: () => ({ core: mutant('m-t9', [[topUp, "const pool2 = natAdd(l.pool, a.topUp.x + (p.W === 2 ? 1 : 0)); if (pool2 === null) return refuse('invalid-nat', 'pool');"]]), skipBuild: true }) },
    { name: 'a story clause dropped from the reconciliation table', expect: /unclassified fragment/,
      make: () => { const j = JSON.parse(readFileSync(CLAUSES, 'utf8')); j.clauses = j.clauses.filter(c => !(c.story === 1 && /inception parses/.test(c.clause))); const p = join(work, 'clauses-m.json'); writeFileSync(p, JSON.stringify(j)); return { clauses: p, skipBuild: true }; } },
    { name: "the auditor's survivor: the inception clause re-anchored to Action.actor, an existing but unrelated declaration", expect: /story 1 clause «the inception parses and self-addresses»: .*not Action\.actor/,
      make: () => withClauses('clauses-survivor.json', j => { const c = j.clauses.find(c => c.story === 1 && /inception parses/.test(c.clause)); Object.assign(c, { class: 'guard', decl: 'Action.actor', text: '| .register .. => .anyone', match: { ok: true, kind: 'register' } }); delete c.note; }) },
    { name: 'a reason row re-anchored to another constructor that carries the same text (hpool → rotateKeepUnpaid/hnopay)', expect: /pool-covers-premium is decided by Step\.freeze, not by Step\.rotateKeepUnpaid/,
      make: () => withClauses('clauses-hnopay.json', j => { const c = j.clauses.find(c => c.story === 3 && /below `P`/.test(c.clause)); c.decl = 'Step.rotateKeepUnpaid'; c.hyp = 'hnopay'; }) },
    { name: 'a text that exists in the file but outside the named hypothesis', expect: /«env\.quorum l\.epoch = true» is not inside Step\.freeze\/hpool/,
      make: () => withClauses('clauses-outside.json', j => { const c = j.clauses.find(c => c.story === 3 && /below `P`/.test(c.clause)); c.text = 'env.quorum l.epoch = true'; }) },
    { name: "the auditor's survivor: story 3's payment claim re-tied to the post-state text inside the same Step.freeze", expect: /story 3 clause «Then it pays `B` to Hal»: «\(\.checkpointLive \{ l with b := 0 \}\)» is not inside the flow of Step\.freeze/,
      make: () => withClauses('clauses-survivor-2.json', j => { const c = j.clauses.find(c => c.story === 3 && /pays `B` to Hal/.test(c.clause)); c.text = '(.checkpointLive { l with b := 0 })'; }) },
    { name: 'a payment claim whose text is in the flow but does not start at a paying field', expect: /a payment claim's text starts at the flow field that pays it/,
      make: () => withClauses('clauses-payfield.json', j => { const c = j.clauses.find(c => c.story === 3 && /pays `B` to Hal/.test(c.clause)); c.text = 'b := p.B'; }) },
    { name: 'an untouched-except claim naming the wrong field (story 3: the freeze updates frozen, the claim says pool)', expect: /the post-state of Step\.freeze updates frozen, the claim says pool/,
      make: () => withClauses('clauses-updates.json', j => { const c = j.clauses.find(c => c.story === 3 && c.decl === 'Step.freeze' && c.kind === 'post-state'); c.updates = ['pool']; }) },
    { name: 'a guard claim moved out of its hypothesis into the flow', expect: /a guard claim names the hypothesis \(hyp\) it lives in/,
      make: () => withClauses('clauses-guard-flow.json', j => { const c = j.clauses.find(c => c.story === 3 && /below `P`/.test(c.clause)); delete c.hyp; c.text = 'hunter := some { addr := payee, b := p.B }'; }) },
    { name: 'a refusal claim whose story never refuses for that reason', expect: /no step of story 3's scenario is refused pool-covers-premium/,
      make: () => withClauses('clauses-refusal.json', j => { const c = j.clauses.find(c => c.story === 3 && /below `P`/.test(c.clause)); c.kind = 'refusal'; }) },
    { name: 'a payment claim tied by a refusal name instead of a step', expect: /a payment claim ties by match, not by reason/,
      make: () => withClauses('clauses-kind-tie.json', j => { const c = j.clauses.find(c => c.story === 3 && /pays `B` to Hal/.test(c.clause)); delete c.match; c.reason = 'freeze-bond-missing'; }) },
    { name: 'a step tie whose scenario step goes through another constructor', expect: /goes through Step\.freeze, not Step\.rotateKeepPaid/,
      make: () => withClauses('clauses-ctor.json', j => { const c = j.clauses.find(c => c.story === 3 && /pays `B` to Hal/.test(c.clause)); c.decl = 'Step.rotateKeepPaid'; c.text = 'hunter := some { addr := payee, pool := p.P }'; }) },
    { name: 'a clause the story does not contain', expect: /clause «that the pool is below `Q`» does not occur in the story/,
      make: () => withClauses('clauses-absent.json', j => { const c = j.clauses.find(c => c.story === 3 && /below `P`/.test(c.clause)); c.clause = 'that the pool is below `Q`'; }) },
    { name: 'a Step guard hypothesis renamed in the Lean (scratch copy: hpool → hpoolx) that no refusal name claims', expect: /Step\.freeze\/hpoolx .* is a guard the refusal names do not claim|Step\.freeze .* has no binder hpool/,
      make: () => { const root = join(work, 'lean-root'); mkdirSync(join(root, 'lean', 'CardanoKeri'), { recursive: true }); for (const f of ['Checkpoint.lean', 'CheckpointGoals.lean', 'CheckpointCommitmentGoals.lean']) { let s = readFileSync(join(LEAN_ROOT, 'lean', 'CardanoKeri', f), 'utf8'); if (f === 'Checkpoint.lean') { if (!s.includes('(hpool : l.pool < p.P)')) throw new Error('selftest: hpool binder not found'); s = s.replace('(hpool : l.pool < p.P)', '(hpoolx : l.pool < p.P)'); } writeFileSync(join(root, 'lean', 'CardanoKeri', f), s); } return { leanRoot: root, skipBuild: true }; } },
    { name: 'a distinctive scenario step dropped (conviction from a poisoned state)', expect: /distinctive clause «convict-from-poisoned».*not exercised/,
      make: () => ({ scenarios: scenariosCopy(d => { const f = join(d, '09-cora-convicts.json'); const sc = JSON.parse(readFileSync(f, 'utf8')); const i = sc.steps.findIndex(s => s.action === 'poison'); if (i < 0) throw new Error('poison control missing'); sc.steps.splice(i, 1); sc.steps.forEach(s => { delete s.expect.exhibits; delete s.expect.verdict; }); writeFileSync(f, JSON.stringify(sc)); }), skipBuild: true }) },
  ];
  const prepared=[];let setupFailures=0;
  const listed = [...executedAll('negative controls', controls.length, controls.length), ...listProblems('negative controls', names.negative, controls.map(c => c.name))];
  if (listed.length) { console.error('SELFTEST RED: ' + listed.join('; ')); return 1; }
  const chosen = controls.filter(c => mine.has(c.name));
  for(const control of chosen) {
    try {const opts=control.make();if(opts.core)execFileSync(process.execPath,['--check',opts.core],{stdio:'pipe'});prepared.push({control,opts});}
    catch(error){console.error('CONTROL SETUP FAILED: '+control.name+': '+error.message);setupFailures++;}
  }
  if(setupFailures)return 1;
  if(process.argv.includes('--preflight')){console.log('control setup: '+prepared.length+' controls prepared; --preflight runs none of them and gives no verdict');return 0;}
  let done = 0;
  for (const {control:c,opts} of prepared) {
    done++;
    ran.push(c.name);
    const r = await runSuite(opts);
    if (!r.problems.length) { console.error(`SELFTEST RED: control «${c.name}» ACCEPTED by the gate`); return 1; }
    const text = r.problems.join('\n');
    if (!c.expect.test(text)) { console.error(`SELFTEST RED: «${c.name}» failed for the wrong reason:\n${text.slice(0, 900)}`); return 1; }
    const hit = text.split('\n').find(l => c.expect.test(l));
    console.log(`negative control «${c.name}»: RED as expected — ${(hit || text).slice(0, 160)}`);
  }
  const short = executedAll('negative controls', chosen.length, done);
  if (short.length) { console.error('SELFTEST RED: ' + short.join('; ')); return 1; }
  // the vacuity pass: every non-structural row made unconditionally true, one at a time, is caught by its fabricated violation
  let rows = null;
  if (mine.has(SUITE.vacuityRows)) {
    const vac = await vacuityPass(coreText, work, LEAN_ROOT);
    if (vac.problems.length) { console.error('SELFTEST RED: the vacuity pass found a checker nobody can falsify:\n' + vac.problems.join('\n')); return 1; }
    rows = vac.rows;
    ran.push(SUITE.vacuityRows);
    console.log(`vacuity pass GREEN: ${vac.rows} checker rows each made unconditionally true in turn, each caught by its own fabricated violation`);
  }
  if (mine.has(SUITE.production)) {
    const green = await runSuite({});
    printTable(green);
    if (green.problems.length) { console.error('SELFTEST RED: production does not return GREEN'); return 1; }
    ran.push(SUITE.production);
  }
  const unrun = listProblems('part ' + part, [...mine], ran);
  if (unrun.length) { console.error('SELFTEST RED: ' + unrun.join('; ')); return 1; }
  const receipt = argPath('--receipt');
  if (receipt) writeFileSync(receipt, JSON.stringify({ part, ran }));
  console.log(part === '1/1'
    ? `selftest GREEN: ${done} negative controls RED for the expected reason, the vacuity pass over ${rows} rows, then production GREEN`
    : `selftest part ${part} GREEN: ${ran.length} controls of the roster, ${done} of them negative controls`);
  return 0;
}

const work = mkdtempSync(join(tmpdir(), 'ck-scenario-gate-'));
for (const dependency of ['attestation.mjs','checkpoint-conviction.mjs', 'registry-economic-core.mjs', 'registry-wire.mjs'])
  cpSync(join(HERE, dependency), join(work, dependency));
let code = 1;
try {
  if (process.argv.includes('--clauses-md')) {
    console.log(clausesMarkdown(JSON.parse(readFileSync(CLAUSES, 'utf8')))); code = 0;
  } else if (process.argv.includes('--vacuity')) {
    const vac = await vacuityPass(readFileSync(CORE, 'utf8'), work, LEAN_ROOT);
    vac.problems.forEach(p => console.error(' - ' + p));
    console.log(`${vac.problems.length ? 'RED' : 'GREEN'}: vacuity pass over ${vac.rows} checker rows` + (vac.problems.length ? `, ${vac.problems.length} problems` : ''));
    code = vac.problems.length ? 1 : 0;
  } else if ((process.argv.includes('--selftest') || process.argv.includes('--preflight'))) code = await selftest(work);
  else {
    const r = await runSuite({ core: argPath('--core'), html: argPath('--html'), scenarios: argPath('--scenarios'), clauses: argPath('--clauses'),
      skipBuild: process.argv.includes('--skip-build'), printMatrix: process.argv.includes('--matrix') });
    printTable(r);
    code = r.problems.length ? 1 : 0;
  }
} finally {
  // the scratch copies are evidence of a failure; a passing run leaves none behind
  if (code === 0) rmSync(work, { recursive: true, force: true });
  else console.log('Control artifacts: '+work);
}
process.exit(code);
