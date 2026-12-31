/*
 * checkpoint-simulator-core.mjs — the pure core of the M1 checkpoint
 * simulator: a JavaScript transcription of `stepFn`, `replay` and
 * `consumableStateB` (the decidable mirror of `consumableState`) from
 * lean/CardanoKeri/Checkpoint.lean, and the
 * theorems of lean/CardanoKeri/CheckpointGoals.lean as executable properties
 * over steps and traces — one checker row per Lean declaration, keyed by its
 * name, folded into fourteen lamps for the page.
 *
 * There is no owner exit: no close, no parking, no revival. A checkpoint is
 * alive until it is convicted. Conviction enters checkpointConvicted; only an associated
 * consuming Registry fold makes the key terminal, in CheckpointSystem.
 * This module executes the local Step facet. checkpoint-system-core.mjs
 * executes registration, booking and completion with their actual receipts.
 *
 * No DOM, no storage, no clock. Evidence (the Lean `Env`) is a table of
 * primitive decisions supplied by the scenario or by the person playing.
 * Position rows select a spent tip and one signed rival. Separate KERI cases
 * do not verify wire bytes or cryptography. Every Nat-typed field is a non-negative integer
 * or the action is refused by name.
 *
 * JSON shapes follow Lean's derived `ToJson` exactly, so the corpus the
 * Lean driver emits is compared byte-for-byte after key sorting:
 *   state   'keyUnknown' | {checkpointLive:{l:{sn,epoch,poisoned,frozen,bornAt,refundTo,pool,toppedUp}}}
 *           | {checkpointConvicted:{h:{epoch,sn}}} | 'keyTerminal'
 *   action  {register:{refund,pool0}} | {rotate:{"sn'",op,payee}} | 'poison'
 *           | {freeze:{"sn'",payee}} | {topUp:{x}} | {convict:{payee}}
 *   flow    {dregIn,bIn,poolIn,refund,hunter,convictor}   payment {addr,dreg,b,pool}
 *   env     {rotationTo:[[e,sn,sn']], depositAuthorized:[[e]], quorum:[[e]], duplicityAt:[[e,sn]]}
 *
 * The slices between `@@CORE:<id>@@` markers are inlined verbatim into
 * checkpoint-simulator.html by checkpoint-simulator-build.mjs; the page
 * runs this code, not a copy of it.
 */

import * as checkpointAttestation from './attestation.mjs';
import * as checkpointEvidence from './checkpoint-conviction.mjs';
import * as checkpointWire from './registry-wire.mjs';

/* @@CORE:model@@ */
// ---- canonical JSON ---------------------------------------------------------
function canon(x) {
  if (x === null || typeof x !== 'object') return JSON.stringify(x);
  if (Array.isArray(x)) return '[' + x.map(canon).join(',') + ']';
  return '{' + Object.keys(x).sort().map(k => JSON.stringify(k) + ':' + canon(x[k])).join(',') + '}';
}
// A Lean Nat is unbounded; this simulator represents it exactly only up to
// 2^53 − 1 (Number.MAX_SAFE_INTEGER). Anything else is refused by name at
// every boundary, and an arithmetic result beyond the bound is refused too,
// so no value ever loses an increment silently (LEAN-CLARITY: "Nat is bounded here").
const MAX_NAT = Number.MAX_SAFE_INTEGER;
const isNat = v => typeof v === 'number' && Number.isSafeInteger(v) && v >= 0;
// exact addition of two Nats, or null when the sum is not representable
const natAdd = (a, b) => { const s = a + b; return isNat(s) && BigInt(a) + BigInt(b) === BigInt(s) ? s : null; };
const big = v => BigInt(v);
// parse a decimal string as a Nat; null for anything else (signs, fractions, exponents, loss)
function parseNat(str) {
  const s = String(str).trim();
  if (!/^\d{1,16}$/.test(s)) return null;
  const n = Number(s);
  return isNat(n) && BigInt(s) === BigInt(n) ? n : null;
}
// number literals in a JSON text that JSON.parse would not round-trip exactly
// (integers beyond 2^53 − 1, or any literal whose value re-serializes differently)
function lossyJsonNumbers(text) {
  const bad = [];
  let i = 0, inStr = false;
  while (i < text.length) {
    const ch = text[i];
    if (inStr) { if (ch === '\\') i++; else if (ch === '"') inStr = false; i++; continue; }
    if (ch === '"') { inStr = true; i++; continue; }
    if (/[-0-9]/.test(ch)) {
      let j = i; while (j < text.length && /[-+0-9.eE]/.test(text[j])) j++;
      const tok = text.slice(i, j);
      if (/^-?\d/.test(tok)) {
        const n = Number(tok);
        const intTok = /^-?\d+$/.test(tok);
        if (!Number.isFinite(n) || (intTok && (BigInt(tok) !== BigInt(Math.trunc(n)) || Math.abs(n) > MAX_NAT))) bad.push(tok);
      }
      i = j; continue;
    }
    i++;
  }
  return bad;
}
// parse JSON refusing lossy number literals
function parseJsonExact(text) {
  const bad = lossyJsonNumbers(text);
  if (bad.length) throw new Error('lossy number literal(s) in JSON: ' + bad.slice(0, 3).join(', '));
  return JSON.parse(text);
}

// ---- refusal reasons: the conjuncts of stepFn, in the order it states them
// (the Lean returns `none` without a name; the naming is the simulator's)
const REASONS = [
  'invalid-params', 'invalid-nat', 'invalid-action', 'invalid-state', 'invalid-evidence',
  'key-terminal', 'checkpoint-convicted', 'key-unknown-needs-register', 'pool-below-premium', 'already-present',
  'no-witnessed-rotation', 'sequence-not-later', 'deposit-not-authorized',
  'no-quorum', 'already-poisoned', 'poisoned', 'pool-covers-premium', 'freeze-bond-missing',
  'already-topped-up', 'top-up-below-premium', 'no-duplicity-proof', 'commitment-not-entitling', 'slot-regression',
];
// the consumer's verdicts; the last three are boundary refusals (a consumer
// reading a non-state or under non-params decides nothing)
const VERDICTS = ['consumable', 'not-checkpoint-live', 'frozen', 'poisoned', 'juvenile', 'invalid-params', 'invalid-nat', 'invalid-state'];

// ---- the Lean guards behind the refusal names ------------------------------
// Each refusal name stands for the hypothesis binder(s) of the `Step`
// constructors it refuses on (Checkpoint.lean), or for the absence of any
// constructor (stepFn's fall-through, made exact by T7). The scenario gate
// reconciles this table with the Lean source: every `h`-binder of every Step
// constructor must be claimed here (or by SPLITS), and every claim must exist
// with its text inside that constructor. The naming is the simulator's; the
// binders are the Lean's.
const ROTATES = ['Step.rotateKeepPaid', 'Step.rotateKeepUnpaid', 'Step.rotateDepositPaid', 'Step.rotateDepositUnpaid'];
const LEAN_GUARDS = {
  'pool-below-premium': { decls: ['Step.register'], hyp: 'hpool', text: 'p.P ≤ pool0' },
  'no-witnessed-rotation': { decls: [...ROTATES, 'Step.freeze'], hyp: 'hev', text: 'env.rotationTo', textByDecl: {'Step.freeze': 'env.freezeTo'} },
  'sequence-not-later': { decls: [...ROTATES, 'Step.freeze'], hyp: 'hsn', text: "< sn'" },
  'deposit-not-authorized': { decls: ['Step.rotateDepositPaid', 'Step.rotateDepositUnpaid'], hyp: 'hauth', text: 'env.depositAuthorized (l.epoch + 1)' },
  'no-quorum': { decls: ['Step.poison'], hyp: 'hq', text: 'env.quorum l.epoch = true' },
  'already-poisoned': { decls: ['Step.poison'], hyp: 'hclean', text: 'l.poisoned = false' },
  'poisoned': { decls: ['Step.freeze'], hyp: 'hclean', text: 'l.poisoned = false' },
  'pool-covers-premium': { decls: ['Step.freeze'], hyp: 'hpool', text: 'l.pool < p.P' },
  'freeze-bond-missing': { decls: ['Step.freeze'], hyp: 'hb', text: 'l.frozen = false' },
  'already-topped-up': { decls: ['Step.topUp'], hyp: 'hfresh', text: 'l.toppedUp = false' },
  'top-up-below-premium': { decls: ['Step.topUp'], hyp: 'hx', text: 'p.P ≤ x' },
  'no-duplicity-proof': { decls: ['Step.convict'], hyp: 'hdup', text: 'env.acceptsRival' },
  'commitment-not-entitling': { decls: ['Step.convict'], hyp: 'hent', text: 'c.entitles env l payee now' },
  'slot-regression': { decls: ['Trace.cons'], hyp: 'hle', text: "t ≤ t'" },
  // no constructor has the (action, state): stepFn's fall-through, the theorem names it
  'checkpoint-convicted': { decls: ['stepFn'], text: '| _, _ => none', theorem: 'checkpoint_convicted_has_no_local_exit' },
  'key-terminal': { decls: ['stepFn'], text: '| _, _ => none', theorem: 'T12_key_terminal_is_permanent' },
  'key-unknown-needs-register': { decls: ['stepFn'], text: '| _, _ => none', theorem: 'T8_key_unknown_only_registers' },
  'already-present': { decls: ['stepFn'], text: '| _, _ => none', theorem: 'T8_mint_once' },
  // the two proof fields of Params
  'invalid-params': { decls: ['Params'], hyps: [['hD', '0 < D'], ['hB', '0 < B']] },
  // the simulator's own boundary (a Lean Nat is unbounded; a Lean value has its type)
  'invalid-nat': { decls: [] }, 'invalid-action': { decls: [] }, 'invalid-state': { decls: [] }, 'invalid-evidence': { decls: [] },
};
// guard hypotheses that are not refusals: the paid / unpaid split of a keep and a deposit
const LEAN_SPLITS = [
  { decl: 'Step.rotateKeepPaid', hyp: 'hpay', text: 'p.P ≤ l.pool' },
  { decl: 'Step.rotateKeepUnpaid', hyp: 'hnopay', text: 'l.pool < p.P' },
  { decl: 'Step.rotateDepositPaid', hyp: 'hpay', text: 'p.P ≤ l.pool' },
  { decl: 'Step.rotateDepositUnpaid', hyp: 'hnopay', text: 'l.pool < p.P' },
];
// the conjunct of consumableState each verdict names
const VERDICT_CONJUNCTS = {
  'not-checkpoint-live': ['| .checkpointLive l =>', '| .checkpointConvicted _ => False', '| .keyUnknown | .keyTerminal => False'], frozen: ['l.frozen = false'],
  poisoned: ['l.poisoned = false'], juvenile: ['l.bornAt + p.W ≤ now'],
};
// the Step constructor an accepted record went through (the paid/unpaid split is
// visible in the flow), or null for a refused / non-transition record
function constructorOf(rec) {
  if (!rec || !rec.ok) return null;
  const d = (rec.action && typeof rec.action === 'object') ? rec.action[rec.kind] : {};
  const paidBy = rec.flow && rec.flow.hunter && rec.flow.hunter.pool > 0;
  switch (rec.kind) {
    case 'register': return 'Step.register';
    case 'rotate': return d.op === 'deposit' ? (paidBy ? 'Step.rotateDepositPaid' : 'Step.rotateDepositUnpaid') : (paidBy ? 'Step.rotateKeepPaid' : 'Step.rotateKeepUnpaid');
    case 'poison': return 'Step.poison';
    case 'freeze': return 'Step.freeze';
    case 'topUp': return 'Step.topUp';
    case 'convict': return 'Step.convict';
  }
  return null;
}

// ---- Params: D B P W with 0 < D and 0 < B (the two proof fields) -----------
let validatingParams = false;   // the T9 trap lets W be read only here
function validateParams(p) {
  validatingParams = true;
  try {
    if (!p || typeof p !== 'object') return 'params missing';
    for (const k of ['D', 'B', 'P', 'W']) if (!isNat(p[k])) return `${k} is not a non-negative integer (at most 2^53 − 1)`;
    if (p.D === 0) return 'D must be positive';
    if (p.B === 0) return 'B must be positive';
    return null;
  } finally { validatingParams = false; }
}

// ---- Actions ---------------------------------------------------------------
const ACTION_KINDS = ['register', 'rotate', 'poison', 'freeze', 'topUp', 'convict'];
const BOND_OPS = ['keep', 'deposit'];
// the named arguments of each constructor of Action; any other key is refused by name
const ACTION_FIELDS = { register: ['refund', 'pool0'], rotate: ["sn'", 'op', 'payee'], freeze: ["sn'", 'payee'], topUp: ['x'], convict: ['payee', 'commitment'] };
// the fields of Commitment: the identifier, deployment, key state and evidence it names, its payee,
// its window and its marker
const COMMITMENT_FIELDS = ['aid', 'deployment', 'keyState', 'evidence', 'payee', 'openedAt', 'eligibleAfter', 'expiresAt', 'marker'];
const COMMITMENT_NATS = ['aid', 'deployment', 'payee', 'openedAt', 'eligibleAfter', 'expiresAt', 'marker'];

function actionKind(a) {
  if (a === 'poison') return a;
  if (a && typeof a === 'object' && !Array.isArray(a)) {
    const ks = Object.keys(a);
    if (ks.length === 1 && ACTION_KINDS.includes(ks[0]) && ks[0] !== 'poison') return ks[0];
  }
  return null;
}

// validates the Lean shape and every Nat field; returns the action or a refusal
function normalizeAction(a) {
  const kind = actionKind(a);
  if (!kind) return { ok: false, reason: 'invalid-action', field: 'action' };
  const nat = (v, f) => (isNat(v) ? null : { ok: false, reason: 'invalid-nat', field: f });
  const bad = (...fs) => fs.map(([v, f]) => nat(v, f)).find(Boolean);
  const d = a[kind];
  if (kind !== 'poison' && (!d || typeof d !== 'object' || Array.isArray(d))) return { ok: false, reason: 'invalid-action', field: kind };
  const extra = kind === 'poison' ? undefined : Object.keys(d).find(k => !ACTION_FIELDS[kind].includes(k));
  if (extra !== undefined) return { ok: false, reason: 'invalid-action', field: extra };
  switch (kind) {
    case 'poison': return { ok: true, kind, action: kind };
    case 'register': {
      const e = bad([d.refund, 'refund'], [d.pool0, 'pool0']); if (e) return e;
      return { ok: true, kind, action: { register: { refund: d.refund, pool0: d.pool0 } } };
    }
    case 'rotate': {
      const e = bad([d["sn'"], "sn'"], [d.payee, 'payee']); if (e) return e;
      if (!BOND_OPS.includes(d.op)) return { ok: false, reason: 'invalid-action', field: 'op' };
      return { ok: true, kind, action: { rotate: { "sn'": d["sn'"], op: d.op, payee: d.payee } } };
    }
    case 'freeze': {
      const e = bad([d["sn'"], "sn'"], [d.payee, 'payee']); if (e) return e;
      return { ok: true, kind, action: { freeze: { "sn'": d["sn'"], payee: d.payee } } };
    }
    case 'topUp': {
      const e = bad([d.x, 'x']); if (e) return e;
      return { ok: true, kind, action: { topUp: { x: d.x } } };
    }
    case 'convict': {
      const e = bad([d.payee, 'payee']); if (e) return e;
      const c = d.commitment;
      if (!c || typeof c !== 'object' || Array.isArray(c)) return { ok: false, reason: 'invalid-action', field: 'commitment' };
      const cextra = Object.keys(c).find(k => !COMMITMENT_FIELDS.includes(k));
      if (cextra !== undefined) return { ok: false, reason: 'invalid-action', field: 'commitment.' + cextra };
      const ce = bad(...COMMITMENT_NATS.map(k => [c[k], 'commitment.' + k])); if (ce) return ce;
      const ks = c.keyState;
      if (!ks || typeof ks !== 'object' || Array.isArray(ks) || Object.keys(ks).length !== 2 || !('epoch' in ks) || !('sn' in ks))
        return { ok: false, reason: 'invalid-action', field: 'commitment.keyState' };
      const ke = bad([ks.epoch, 'commitment.keyState.epoch'], [ks.sn, 'commitment.keyState.sn']); if (ke) return ke;
      try { checkpointWire.validateRival(c.evidence); }
      catch { return { ok: false, reason: 'invalid-action', field: 'commitment.evidence' }; }
      return { ok: true, kind, action: { convict: { payee: d.payee, commitment: c } } };
    }
  }
  return { ok: false, reason: 'invalid-action', field: 'action' };
}

// Action.touchesLeaf: the partition of D-037
const TOUCHES_LEAF = new Set(['register']);
// Action.actor
function actorOf(a) {
  switch (actionKind(a)) {
    case 'register': case 'topUp': return 'anyone';
    case 'rotate': return 'nextKeys';
    case 'poison': return 'currentQuorum';
    case 'freeze': case 'convict': return 'proof';
  }
  return null;
}

// ---- Env: decision tables ----------------------------------------------------
// rotationTo [e, sn, sn'] · depositAuthorized [e] · quorum [e] · duplicityAt [e, sn]
const EV_KINDS = ['rotationTo', 'depositAuthorized', 'quorum', 'duplicityAt'];
const EV_ARITY = { rotationTo: 3, depositAuthorized: 1, quorum: 1, duplicityAt: 2 };
const entryOk = v => isNat(v);
const emptyEnv = () => ({ mintTransactions: {advances: [], convictions: []}, rotationTo: [], depositAuthorized: [], quorum: [], duplicityAt: [] });
// validateEnv(env) → null | {reason, field, message}: the complete table — exactly
// the four Lean predicates (a missing one is empty), every row of the right
// arity, every entry of its type — checked before any predicate is consulted
function validateEnv(env) {
  const bad = (reason, field, message) => ({ reason, field, message });
  if (!env || typeof env !== 'object' || Array.isArray(env)) return bad('invalid-evidence', 'env', 'the evidence is not a table');
  if ('mintTransactions' in env) {
    try { checkpointWire.validateMints(env.mintTransactions); }
    catch (error) { return bad('invalid-evidence', 'mintTransactions', error.message); }
  }
  if ('stated' in env) {
    try { checkpointWire.validateStated(env.stated); }
    catch (error) { return bad('invalid-evidence', 'stated', error.message); }
  }
  for (const k of Object.keys(env)) if (k !== 'mintTransactions' && k !== 'stated' && !EV_KINDS.includes(k)) return bad('invalid-evidence', k, `${k} is not one of the four evidence predicates`);
  for (const k of EV_KINDS) {
    const rows = env[k];
    if (rows === undefined) continue;
    if (!Array.isArray(rows)) return bad('invalid-evidence', k, `${k} is not a list of rows`);
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      if (!Array.isArray(r) || r.length !== EV_ARITY[k]) return bad('invalid-evidence', `${k}[${i}]`, `${k}[${i}] is not a row of ${EV_ARITY[k]}`);
      for (let j = 0; j < r.length; j++)
        if (!entryOk(r[j])) return bad('invalid-nat', `${k}[${i}][${j}]`, `${k}[${i}][${j}] is not a non-negative integer`);
    }
  }
  return null;
}
const envHas = (env, kind, args) => (env[kind] || []).some(r => canon(r) === canon(args));
function envRotationTo(env, e, sn, next, kind = 'advance') {
  const row = env.mintTransactions?.advances.find(r =>
    r.kind === kind && r.epoch === e && r.sn === sn && r.next === next);
  return checkpointAttestation.spendAttested(row?.observation, kind);
}
const envDepositAuthorized = (env, e) => envHas(env, 'depositAuthorized', [e]);
const envQuorum = (env, e) => envHas(env, 'quorum', [e]);
// Concrete transcription of CardanoKeri.Duplicity. The public scenario table
// selects a documented example pair; it does not assert a duplicity verdict.
const { admittedWeights, thresholdSatisfied, verifiedSigners, derivedWitnesses, signingValid, receiptsValid, rotationValid } = checkpointEvidence;
function concreteDuplicityAt(epoch, sn, context, rival) {
  return context.epoch === epoch && context.accepted.event.sn === sn &&
    rotationValid(context.prior, context.accepted) && rotationValid(context.prior, rival) &&
    context.accepted.event.sn === rival.event.sn && context.accepted.event.eventDigest !== rival.event.eventDigest;
}
// The trace table selects the finite observation for the already selected identifier: the comparison it states at this
// position, or the sample pair.
function observedSpend(env, aid, epoch, sn) {
  if (!envHas(env, 'duplicityAt', [epoch, sn])) return null;
  const stated = (env.stated ?? []).find(row => canon([row.epoch, row.sn]) === canon([epoch, sn]));
  const row = stated?.comparison ?? checkpointEvidence.convictionFixture(aid, epoch, sn);
  return checkpointAttestation.convictionAttested(env.mintTransactions?.convictions ?? [], row.output) ? row : null;
}
function commitmentFor(l, payee, openedAt, aid = 0) {
  const {rival} = checkpointEvidence.convictionFixture(aid, l.epoch, l.sn).comparison;
  return { aid, deployment: 0, keyState: { epoch: l.epoch, sn: l.sn }, evidence: rival, payee, openedAt,
    eligibleAfter: openedAt + 1, expiresAt: openedAt + 18, marker: 1 };
}
function entitles(env, c, l, payee, now, aid = 0) {
  const rival = observedSpend(env, aid, l.epoch, l.sn)?.comparison.rival;
  return c.keyState.epoch === l.epoch && c.keyState.sn === l.sn && rival !== undefined &&
    rival.event.aid === c.aid && canon(rival) === canon(c.evidence) && c.payee === payee &&
    c.eligibleAfter <= now && now <= c.expiresAt;
}
function envAcceptsRival(env, epoch, sn, aid = 0) {
  const comparison = observedSpend(env, aid, epoch, sn)?.comparison;
  return !!comparison && comparison.tip.epoch === epoch && comparison.tip.sn === sn &&
    checkpointEvidence.acceptsComparison(comparison);
}
// Env.bondOpOk: a keep needs nothing; a deposit needs the new keys' signature (D-038)
const bondOpOk = (env, e, op) => op === 'keep' || envDepositAuthorized(env, e);
// a row is {kind:[args]}; returns the env with the row added / removed
function envAdd(env, row, aid = 0) {
  const [kind] = Object.keys(row); const args = row[kind];
  if (!EV_KINDS.includes(kind) || !Array.isArray(args) || args.length !== EV_ARITY[kind] || !args.every(entryOk)) throw new Error('bad evidence row ' + JSON.stringify(row));
  const present = envHas(env, kind, args);
  if (present && kind !== 'duplicityAt') return env;
  const mints = env.mintTransactions ?? {advances: [], convictions: []};
  let mintTransactions = mints;
  if (kind === 'rotationTo') mintTransactions = {...mints, advances: [...mints.advances, ...checkpointAttestation.sampleAdvances(args)]};
  if (kind === 'duplicityAt') {
    const {output} = checkpointEvidence.convictionFixture(aid, ...args);
    if (!mints.convictions.some(row => canon(row.output) === canon(output)))
      mintTransactions = {...mints, convictions: [...mints.convictions, checkpointAttestation.sampleConviction(output, aid)]};
    else if (present) return env;
  }
  return { ...env, mintTransactions, [kind]: present ? env[kind] : [...env[kind], args] };
}
function envRemove(env, row) {
  const [kind] = Object.keys(row); const args = row[kind];
  const next = {...env, [kind]: (env[kind] || []).filter(r => canon(r) !== canon(args))};
  const mints = env.mintTransactions;
  if (mints && kind === 'rotationTo') next.mintTransactions = {...mints, advances: mints.advances.filter(
    r => canon([r.epoch, r.sn, r.next]) !== canon(args))};
  if (mints && kind === 'duplicityAt' && !next.duplicityAt.length) next.mintTransactions = {...mints, convictions: []};
  return next;
}
function envUnion(a, b) {
  let out = a;
  for (const k of EV_KINDS) for (const r of b[k] || []) out = envAdd(out, { [k]: r });
  return out;
}

// ---- States, flows ---------------------------------------------------------
const stateKind = s => (s === 'keyUnknown' || s === 'keyTerminal') ? s : (s && s.checkpointLive ? 'checkpointLive' : (s && s.checkpointConvicted ? 'checkpointConvicted' : null));
const liveOf = s => (s && s.checkpointLive ? s.checkpointLive.l : null);
const checkpointLive = l => ({ checkpointLive: { l } });
const checkpointConvicted = h => ({ checkpointConvicted: { h: { epoch: h.epoch, sn: h.sn } } });
const hasOutput = s => ['checkpointLive', 'checkpointConvicted'].includes(stateKind(s));
const representativeHeld = s => hasOutput(s) ? 1 : 0;
const payment = (addr, dreg, b, pool) => ({ addr, dreg, b, pool });
const flow = f => Object.assign({ dregIn: 0, bIn: 0, poolIn: 0, refund: null, hunter: null, convictor: null }, f);
// Live.bHeld: B unless frozen
const bHeldOf = (p, l) => (l.frozen ? 0 : p.B);
// State.dregHeld / bHeld / poolHeld: a live checkpoint holds D always and B
// unless frozen; convicted and key-terminal states hold no bonds or pool.
// Retained output min-ADA and its representative are separate observations.
const held = (p, s) => { const l = liveOf(s); return l ? { dreg: p.D, b: bHeldOf(p, l), pool: l.pool } : { dreg: 0, b: 0, pool: 0 }; };
// Payment?.dreg etc.
const paid = q => (q ? { dreg: q.dreg, b: q.b, pool: q.pool } : { dreg: 0, b: 0, pool: 0 });
// State.sn?: the sequence a state records, or null
const snOf = s => { const k = stateKind(s); const l = liveOf(s); return k === 'checkpointLive' ? (l && typeof l === 'object' ? l.sn : null) : k === 'checkpointConvicted' ? (s[k].h && s[k].h.sn) : null; };
// Live.hash: the key state a live checkpoint records
const hashOfLive = l => ({ epoch: l.epoch, sn: l.sn });
// Live.rotated: the datum a rotation to sn' leaves before its bond option
const rotated = (p, l, sn2) => ({ ...l, sn: sn2, epoch: l.epoch + 1, poisoned: false, toppedUp: false, pool: p.P <= l.pool ? l.pool - p.P : l.pool });
// Params.premium: P to the payee when the pool covers it, nothing otherwise
const premium = (p, l, payee) => (p.P <= l.pool ? payment(payee, 0, 0, p.P) : null);
// State.leaf: keyUnknown | keyActive (including a convicted checkpoint) | keyTerminal
const leafOf = s => hasOutput(s) ? 'keyActive' : stateKind(s) === 'keyTerminal' ? 'keyTerminal' : 'keyUnknown';
const leafKind = lf => ['keyUnknown', 'keyActive', 'keyTerminal'].includes(lf) ? lf : null;

const LIVE_NATS = ['sn', 'epoch', 'bornAt', 'refundTo', 'pool'];
const LIVE_BOOLS = ['poisoned', 'frozen', 'toppedUp'];
const LIVE_FIELDS = [...LIVE_NATS, ...LIVE_BOOLS];
const STATE_CTORS = ['checkpointLive', 'checkpointConvicted'];
// validateState(s) → null | {reason, field, message}: the complete state — one
// of the four Lean shapes, exactly one constructor with nothing beside it,
// every Nat field a Nat, the three bits booleans, no field the Lean does not
// have — checked before anything reads it
function validateState(s) {
  const bad = (reason, field, message) => ({ reason, field, message });
  if (s === 'keyUnknown' || s === 'keyTerminal') return null;
  if (!s || typeof s !== 'object' || Array.isArray(s)) return bad('invalid-state', 'state', 'unknown state shape');
  const keys = Object.keys(s);
  const stranger = keys.find(x => !STATE_CTORS.includes(x));
  if (stranger !== undefined) return bad('invalid-state', stranger, `${stranger} is not a constructor of State`);
  if (keys.length !== 1) return bad('invalid-state', keys.length ? keys[1] : 'state', keys.length ? `${keys[0]} and ${keys[1]} at once: a state is one constructor` : 'unknown state shape');
  const k = keys[0];
  if (k === 'checkpointLive') {
    const w = s.checkpointLive;
    if (!w || typeof w !== 'object' || Array.isArray(w)) return bad('invalid-state', 'checkpointLive', 'live without a datum');
    for (const f of Object.keys(w)) if (f !== 'l') return bad('invalid-state', 'checkpointLive.' + f, `checkpointLive.${f} is not a field of checkpointLive (only l)`);
    const l = w.l;
    if (!l || typeof l !== 'object' || Array.isArray(l)) return bad('invalid-state', 'l', 'live without a datum');
    for (const f of LIVE_NATS) if (!isNat(l[f])) return bad('invalid-nat', f, `${f} is not a non-negative integer`);
    for (const f of LIVE_BOOLS) if (typeof l[f] !== 'boolean') return bad('invalid-state', f, `${f} is not a boolean`);
    for (const f of Object.keys(l)) if (!LIVE_FIELDS.includes(f)) return bad('invalid-state', f, `${f} is not a field of the datum`);
    return null;
  }
  const w = s[k];
  if (!w || typeof w !== 'object' || Array.isArray(w)) return bad('invalid-state', k, `${k} without its hash`);
  for (const f of Object.keys(w)) if (f !== 'h') return bad('invalid-state', k + '.' + f, `${k}.${f} is not a field of ${k} (only h)`);
  const hh = w.h;
  if (!hh || typeof hh !== 'object' || Array.isArray(hh)) return bad('invalid-state', 'h', `${k} without its hash`);
  for (const f of ['epoch', 'sn']) if (!isNat(hh[f])) return bad('invalid-nat', f, `${f} is not a non-negative integer`);
  for (const f of Object.keys(hh)) if (!['epoch', 'sn'].includes(f)) return bad('invalid-state', f, `${f} is not a field of the key state`);
  return null;
}

// validateFlow(f) → null | {reason, field, message}: the complete Lean Flow —
// three Nat inflows and three optional payments of four Nats, nothing else
const FLOW_NATS = ['dregIn', 'bIn', 'poolIn'], FLOW_PAYS = ['refund', 'hunter', 'convictor'], PAY_FIELDS = ['addr', 'dreg', 'b', 'pool'];
function validateFlow(f) {
  const bad = (reason, field, message) => ({ reason, field, message });
  if (!f || typeof f !== 'object' || Array.isArray(f)) return bad('invalid-flow', 'flow', 'not a flow');
  for (const k of Object.keys(f)) if (!FLOW_NATS.includes(k) && !FLOW_PAYS.includes(k)) return bad('invalid-flow', k, `${k} is not a field of Flow`);
  for (const k of FLOW_NATS) if (!isNat(f[k])) return bad('invalid-nat', k, `${k} is not a non-negative integer`);
  for (const k of FLOW_PAYS) {
    const q = f[k];
    if (q === null || q === undefined) continue;
    if (typeof q !== 'object' || Array.isArray(q)) return bad('invalid-flow', k, `${k} is not a payment or null`);
    for (const pf of Object.keys(q)) if (!PAY_FIELDS.includes(pf)) return bad('invalid-flow', k + '.' + pf, `${k}.${pf} is not a field of Payment`);
    for (const pf of PAY_FIELDS) if (!isNat(q[pf])) return bad('invalid-nat', k + '.' + pf, `${k}.${pf} is not a non-negative integer`);
  }
  return null;
}

// ---- stepFn ----------------------------------------------------------------
// step(params, env, action, now, state) → {ok:true, kind, flow, state} | {ok:false, reason, field?}
// The boundary, in this order and before anything is evaluated: params, slot,
// action, the complete state, the complete evidence table. Each refuses by
// name (`invalid-params` / `invalid-nat` / `invalid-action` / `invalid-state`
// / `invalid-evidence`) with the offending field.
function step(p, env, action, now, state, aid = 0) {
  const refuse = (reason, field) => (field ? { ok: false, reason, field } : { ok: false, reason });
  const pv = validateParams(p); if (pv) return refuse('invalid-params', pv);
  if (!isNat(now)) return refuse('invalid-nat', 'now');
  const na = normalizeAction(action); if (!na.ok) return refuse(na.reason, na.field);
  const sv = validateState(state); if (sv) return refuse(sv.reason, sv.field);
  const ev = validateEnv(env); if (ev) return refuse(ev.reason, ev.field);
  const a = na.action, kind = na.kind;
  const some = (f, s) => ({ ok: true, kind, flow: flow(f), state: s });
  const sk = stateKind(state);
  if (sk === 'keyTerminal') return refuse('key-terminal');
  if (sk === 'checkpointConvicted') return refuse('checkpoint-convicted');
  if (sk === 'keyUnknown') {
    if (kind !== 'register') return refuse('key-unknown-needs-register');
    const { refund, pool0 } = a.register;
    if (!(p.P <= pool0)) return refuse('pool-below-premium');
    return some({ dregIn: p.D, bIn: p.B, poolIn: pool0 },
      checkpointLive({ sn: 0, epoch: 0, poisoned: false, frozen: false, bornAt: now, refundTo: refund, pool: pool0, toppedUp: false }));
  }
  const l = state.checkpointLive.l;
  switch (kind) {
    case 'register': return refuse('already-present');
    case 'rotate': {
      const { "sn'": sn2, op, payee } = a.rotate;
      if (!envRotationTo(env, l.epoch, l.sn, sn2, kind === 'freeze' ? 'freeze' : 'advance')) return refuse('no-witnessed-rotation');
      if (!(l.sn < sn2)) return refuse('sequence-not-later');
      const epoch2 = natAdd(l.epoch, 1); if (epoch2 === null) return refuse('invalid-nat', 'epoch');
      if (!bondOpOk(env, epoch2, op)) return refuse('deposit-not-authorized');
      const next = { ...l, sn: sn2, epoch: epoch2, poisoned: false, toppedUp: false };
      const bIn = op === 'deposit' ? p.B - bHeldOf(p, l) : 0;
      if (op === 'deposit') next.frozen = false;
      if (p.P <= l.pool) return some({ bIn, hunter: payment(payee, 0, 0, p.P) }, checkpointLive({ ...next, pool: l.pool - p.P }));
      return some({ bIn }, checkpointLive(next));
    }
    case 'poison':
      if (!envQuorum(env, l.epoch)) return refuse('no-quorum');
      if (l.poisoned) return refuse('already-poisoned');
      return some({}, checkpointLive({ ...l, poisoned: true }));
    case 'freeze': {
      const { "sn'": sn2, payee } = a.freeze;
      if (!envRotationTo(env, l.epoch, l.sn, sn2, kind === 'freeze' ? 'freeze' : 'advance')) return refuse('no-witnessed-rotation');
      if (!(l.sn < sn2)) return refuse('sequence-not-later');
      if (!(l.pool < p.P)) return refuse('pool-covers-premium');
      if (l.frozen) return refuse('freeze-bond-missing');
      if (l.poisoned) return refuse('poisoned');
      return some({ hunter: payment(payee, 0, p.B, 0) }, checkpointLive({ ...l, frozen: true }));
    }
    case 'topUp': {
      if (l.toppedUp) return refuse('already-topped-up');
      if (!(p.P <= a.topUp.x)) return refuse('top-up-below-premium');
      const pool2 = natAdd(l.pool, a.topUp.x); if (pool2 === null) return refuse('invalid-nat', 'pool');
      return some({ poolIn: a.topUp.x }, checkpointLive({ ...l, pool: pool2, toppedUp: true }));
    }
    case 'convict': {
      if (!envAcceptsRival(env, l.epoch, l.sn, aid)) return refuse('no-duplicity-proof');
      if (!entitles(env, a.convict.commitment, l, a.convict.payee, now, aid)) return refuse('commitment-not-entitling');
      return some({ refund: payment(l.refundTo, 0, bHeldOf(p, l), l.pool), convictor: payment(a.convict.payee, p.D, 0, 0) }, checkpointConvicted(hashOfLive(l)));
    }
  }
  return refuse('invalid-action', 'action');
}

// ---- consumableState -------------------------------------------------------
// the state-side conjuncts, in the Lean's order; the first failing one names the verdict
function consumable(p, now, state) {
  // the boundary first: a consumer reading a non-state, or under non-params, decides nothing
  const refused = (verdict, field) => ({ ok: false, verdict, field, failing: [verdict], conjuncts: {} });
  const pv = validateParams(p); if (pv) return refused('invalid-params', pv);
  if (!isNat(now)) return refused('invalid-nat', 'now');
  const sv = validateState(state); if (sv) return refused(sv.reason, sv.field);
  const l = liveOf(state);
  const conjuncts = {
    checkpointLive: !!l,
    b: !!l && l.frozen === false,
    unpoisoned: !!l && l.poisoned === false,
    mature: !!l && big(l.bornAt) + big(p.W) <= big(now),
  };
  const failing = [];
  if (!conjuncts.checkpointLive) failing.push('not-checkpoint-live');
  else {
    if (!conjuncts.b) failing.push('frozen');
    if (!conjuncts.unpoisoned) failing.push('poisoned');
    if (!conjuncts.mature) failing.push('juvenile');
  }
  return { ok: !failing.length, verdict: failing.length ? failing[0] : 'consumable', failing, conjuncts };
}
// consumableStateB, transcribed as one Boolean: the mirror the theorem consumableStateB_iff ties to the conjuncts
const consumableB = (p, now, s) => { const l = liveOf(s); return !!l && l.frozen === false && l.poisoned === false && big(l.bornAt) + big(p.W) <= big(now); };
// ∀ t', ¬ consumableState p t' s  ⇔  the two structural conjuncts cannot both hold
const consumableEver = (p, s) => { const l = liveOf(s); return !!l && !l.frozen && !l.poisoned; };

// ---- replay ----------------------------------------------------------------
// replay(params, env, t0, state, [[slot, action], …]) mirrors the Lean: refuses a
// decreasing slot or a refused step; returns the final state on success
function replay(p, env, t0, state, list, aid = 0) {
  // the boundary first, even for an empty list: params, origin slot, the complete
  // origin state, the complete evidence table (at: null = before any step)
  const refuse = (at, reason, field) => (field ? { ok: false, at, reason, field } : { ok: false, at, reason });
  const pv = validateParams(p); if (pv) return refuse(null, 'invalid-params', pv);
  if (!isNat(t0)) return refuse(null, 'invalid-nat', 't0');
  const sv = validateState(state); if (sv) return refuse(null, sv.reason, sv.field);
  const ev = validateEnv(env); if (ev) return refuse(null, ev.reason, ev.field);
  if (!Array.isArray(list)) return refuse(null, 'invalid-action', 'list');
  let t = t0, s = state;
  for (let i = 0; i < list.length; i++) {
    const e = list[i];
    if (!Array.isArray(e) || e.length !== 2) return refuse(i, 'invalid-action', `list[${i}]`);
    const [t2, a] = e;
    if (!isNat(t2)) return refuse(i, 'invalid-nat', 'slot');
    if (!(t <= t2)) return refuse(i, 'slot-regression');
    const r = step(p, env, a, t2, s, aid);
    if (!r.ok) return refuse(i, r.reason, r.field);
    t = t2; s = r.state;
  }
  return { ok: true, state: s };
}

// poisonAfter / poisonSinceLastRotation: register and rotate open an
// epoch (clear), poison marks it, everything else keeps it
function poisonAfter(b, list) {
  for (const [, a] of list) {
    const k = actionKind(a);
    if (k === 'poison') b = true;
    else if (k === 'rotate' || k === 'register') b = false;
  }
  return b;
}
const poisonSinceLastRotation = list => poisonAfter(false, list);
/* @@CORE:model:END@@ */

/* @@CORE:session@@ */
// ---- a session: params, evidence, slot, state, the registry leaves, history ----
// Sessions are immutable values; every operation returns a new one, so a page
// can keep them for time travel.
// The session is the Lean `Sys` for one deployment: the registry as a map from
// AID to a leaf (`leaves`: absent when missing) and each AID's state
// (`others`), plus the AID the page plays (`aid`, whose state is `state`).
// `corpus` is the embedded Lean corpus the T7 checker consults; without it T7
// is never exhibited.
function newSession(params, opts) {
  const aid = opts?.aid ?? 1;
  return { params, env: emptyEnv(), envAll: emptyEnv(), now: 0, state: 'keyUnknown', aid, others: {},
    leaves: {}, history: [], origin: 'keyUnknown', originSlot: 0, records: [], corpus: (opts && opts.corpus) || null };
}
const stateOfAid = (s, aid) => (aid === s.aid ? s.state : (s.others[aid] !== undefined ? s.others[aid] : 'keyUnknown'));
const leafOfAid = (s, aid) => (s.leaves[aid] !== undefined ? s.leaves[aid] : 'keyUnknown');
const allAids = s => [...new Set([s.aid, ...Object.keys(s.others).map(Number), ...Object.keys(s.leaves).map(Number)])];
// seed another AID's state (a system-level fixture); its leaf follows the state
function seedOther(s, aid, state) {
  const bad = validateState(state); if (bad) throw new Error('seedOther: ' + bad.reason + ' ' + bad.message);
  if (aid === s.aid) return seed(s, state);
  return { ...s, others: { ...s.others, [aid]: state }, leaves: { ...s.leaves, [aid]: leafOf(state) } };
}
const withParams = (s, params) => ({ ...s, params });
const addEvidence = (s, row, aid = s.aid) => ({ ...s, env: envAdd(s.env, row, aid), envAll: envAdd(s.envAll, row, aid) });
const removeEvidence = (s, row) => ({ ...s, env: envRemove(s.env, row) });
// a seeded state starts a new origin for the fold theorems; the leaf follows it
function seed(s, state) {
  const bad = validateState(state); if (bad) throw new Error('seed: ' + bad.reason + ' ' + bad.message);
  return { ...s, state, origin: state, originSlot: s.now, history: [], leaves: { ...s.leaves, [s.aid]: leafOf(state) } };
}
function setSlot(s, slot) {
  if (!isNat(slot)) return { ok: false, reason: 'invalid-nat' };
  if (slot < s.now) return { ok: false, reason: 'slot-regression' };
  return { ok: true, session: { ...s, now: slot } };
}
// Local Step session with a cached State.leaf projection. Registration origins
// and associated system events are executed by checkpoint-system-core.mjs.
function attempt(s, action, slot, aid) {
  if (aid === undefined) aid = s.aid;
  const kind = actionKind(action);
  const pre = stateOfAid(s, aid);
  const record = { slot, action, kind, actor: actorOf(action), pre, now: s.now, aid };
  let res;
  if (!isNat(slot)) res = { ok: false, reason: 'invalid-nat', field: 'slot' };
  else if (slot < s.now) res = { ok: false, reason: 'slot-regression' };
  else {
    res = step(s.params, s.env, action, slot, pre, aid);
  }
  record.ok = res.ok;
  if (res.ok) { record.flow = res.flow; record.state = res.state; }
  else { record.reason = res.reason; if (res.field) record.field = res.field; record.state = pre; }
  record.stepped = res.reason !== 'slot-regression' && !(res.reason === 'invalid-nat' && res.field === 'slot');
  const now = record.stepped ? Math.max(s.now, slot) : s.now;
  const mine = aid === s.aid;
  const history = res.ok && mine ? [...s.history, [slot, action]] : s.history;
  const leaves = res.ok ? { ...s.leaves, [aid]: leafOf(record.state) } : s.leaves;
  const next = { ...s, now, history, leaves,
    state: mine ? record.state : s.state,
    others: mine ? s.others : { ...s.others, [aid]: record.state } };
  record.theorems = theoremReport(s, next, record);
  record.lamps = lampsOf(record.theorems);
  next.records = [...s.records, record];
  return { session: next, record };
}
// per theorem: how many records exhibited it and how many of those held
function heldSoFar(s) {
  const out = {};
  for (const t of THEOREMS) out[t.id] = { exhibited: 0, held: 0, broken: 0 };
  for (const r of s.records) for (const id of Object.keys(r.lamps)) {
    const x = r.lamps[id];
    if (x.exhibited) { out[id].exhibited++; if (x.holds) out[id].held++; }
    if (!x.holds) out[id].broken++;
  }
  return out;
}
/* @@CORE:session:END@@ */

/* @@CORE:words@@ */
// ---- the story vocabulary --------------------------------------------------
const CAST = {
  alice: { name: 'Alice', role: 'the owner', addr: 1, aid: 1, blurb: 'She has a KERI identity with three witnesses. She rotates her keys with kli and never touches Cardano except to put money in.' },
  hal: { name: 'Hal', role: 'a hunter', addr: 2, blurb: 'He watches Alice’s witnesses and lands her rotations on Cardano for a fee. When she does not pay, he freezes her instead.' },
  treasury: { name: 'The treasury', role: 'a consumer', addr: 5, blurb: 'A Cardano validator that authorizes payments against Alice’s current keys by reading her checkpoint as a reference input.' },
  cora: { name: 'Cora', role: 'a convictor', addr: 3, blurb: 'She holds two of Alice’s rotations at the same sequence, both receipted by Alice’s witnesses.' },
  mallory: { name: 'Mallory', role: 'a thief', addr: 4, blurb: 'Sometimes she has Alice’s current keys; sometimes the next ones too.' },
  anyone: { name: 'A sponsor', role: 'pays for her presence', addr: 6, blurb: 'Someone who wants Alice served on Cardano — a service, a friend, a DAO. Registers her public inception, tops up her pool; the machine asks no signature of him. The refund address he names at registration is fixed for the checkpoint’s life: on conviction his bonds and the pool go back to it, whatever Alice rotates.' },
};
const whoAddr = addr => Object.values(CAST).find(c => c.addr === addr) || { name: 'address ' + addr };
const STATE_WORDS = {
  keyUnknown: 'Key unknown', live: 'Live', poisoned: 'Poisoned', frozen: 'Frozen', checkpointConvicted: 'Convicted', keyTerminal: 'Key terminal',
};
// the story's state table, read off the datum: the three registry states of
// D-040 (active = live / poisoned / frozen, convicted; keyTerminal = the consuming fold is done) and keyUnknown
function stateWord(p, s) {
  const k = stateKind(s);
  if (k !== 'checkpointLive') return k;
  const l = liveOf(s);
  if (l.frozen) return 'frozen';
  if (l.poisoned) return 'poisoned';
  return 'live';
}
// a bond option in words: 'keep' | 'deposit'
const BOND_OP_WORDS = { keep: 'keep the bonds', deposit: 'deposit (unfreeze)' };
const bondOpWord = op => BOND_OP_WORDS[op] || String(op);
const VERDICT_WORDS = {
  consumable: 'Consumable: bonded, not frozen, not poisoned, past the juvenility window.',
  'not-checkpoint-live': 'Not consumable: only a live checkpoint can qualify; key-unknown, convicted and key-terminal states are refused.',
  frozen: 'Not consumable: the freeze bond is missing (frozen).',
  poisoned: 'Not consumable: the current keys are declared poisoned.',
  juvenile: 'Not consumable yet: juvenile, born too recently.',
  'invalid-params': 'Nothing to read: the deployment parameters are not a valid Params (both bonds positive, whole numbers).',
  'invalid-nat': 'Nothing to read: a field that must be a non-negative whole number at most 2^53 − 1 is not.',
  'invalid-state': 'Nothing to read: this is not a checkpoint state.',
};
// every refusal in the story's words, with the numbers that decided it
function explain(rec, s) {
  const p = s.params, a = rec.action;
  const l = liveOf(rec.pre) || { epoch: '?', sn: '?', pool: '?', frozen: '?' };
  const k = actionKind(a);
  const d = (a && typeof a === 'object' && a[k] && typeof a[k] === 'object') ? a[k] : {};
  switch (rec.reason) {
    case 'invalid-params': return 'The deployment parameters are refused: both bonds must be positive, or "bond missing" could not be told from "bond full".';
    case 'invalid-nat': return (rec.field === 'pool' || rec.field === 'epoch')
      ? `The resulting ${rec.field} would exceed 2^53 − 1, the largest whole number this simulator represents exactly; the Lean's Nat is unbounded, so the step is refused rather than rounded.`
      : `"${rec.field}" must be a non-negative whole number at most 2^53 − 1: lovelace, slots and sequence numbers do not go negative, fractional or beyond what is represented exactly.`;
    case 'invalid-action': return 'The validator does not know this redeemer; only register, rotate, poison, freeze, top-up and convict exist. There is no owner exit.';
    case 'invalid-state': return `"${rec.field}" is not part of a checkpoint state: a state is Key unknown, Checkpoint live with its eight datum fields, Checkpoint convicted with its key state, or Key terminal. Nothing is evaluated on a non-state.`;
    case 'invalid-evidence': return `"${rec.field}" is not part of an evidence table: the four predicates (witnessed rotation, signed deposit, quorum, duplicity) as rows of 3, 1, 1 and 2 entries. Nothing is evaluated under a non-table.`;
    case 'checkpoint-convicted': return 'The checkpoint is convicted: only the associated imported fold makes its key terminal.';
    case 'key-terminal': return 'The key is terminal: no rotation, no poison, no registration, ever. No KERI event un-duplicates an identifier.';
    case 'key-unknown-needs-register': return 'This key is unknown: there is no checkpoint state to act on. The only step is a registration.';
    case 'pool-below-premium': return `The initial pool (${d.pool0}) is less than one premium (${p.P}): a registration delivers at least one premium, so the first rotation is paid.`;
    case 'already-present': return 'This AID already has its checkpoint. The token is minted once, ever.';
    case 'no-witnessed-rotation': return `No witnessed rotation from epoch ${l.epoch} at sequence ${l.sn} to sequence ${d["sn'"]} was presented: signatures at the current threshold, revealed keys matching the pre-committed digests, receipts from the witnesses.`;
    case 'sequence-not-later': return `The presented rotation is at sequence ${d["sn'"]}, not later than the checkpoint’s ${l.sn}: the checkpoint cannot roll back.`;
    case 'deposit-not-authorized': return `The keys of epoch ${l.epoch + 1} — the ones this rotation reveals — did not sign the deposit. Public data lands a rotation that keeps the bonds; unfreezing is the owner’s, signed at the rotation (D-038).`;
    case 'no-quorum': return `The current keys of epoch ${l.epoch} did not sign at their threshold. Keys of a retired epoch count for nothing.`;
    case 'already-poisoned': return 'This epoch is already poisoned; the poison is declared once per epoch and only a rotation clears it.';
    case 'poisoned': return 'A poisoned checkpoint cannot be frozen: it is already unconsumable, there is nothing to freeze.';
    case 'pool-covers-premium': return `The pool (${l.pool}) covers the premium (${p.P}): there is nothing to freeze. Land the rotation and be paid instead.`;
    case 'freeze-bond-missing': return `The freeze bond is not there to take: the checkpoint is already frozen (the bond is ${p.B} when held, nothing now).`;
    case 'already-topped-up': return 'This key state was already topped up: a top-up is allowed once between two rotations, so a stream of tiny top-ups cannot keep the checkpoint busy. The next touch needs KERI evidence: a rotation, a poison, a freeze or a conviction.';
    case 'top-up-below-premium': return `The top-up (${d.x}) is less than one premium (${p.P}): a top-up refills at least one premium.`;
    case 'commitment-not-entitling': return `The conviction reveals no commitment entitling its payee now: the commitment must name this key state (epoch ${l.epoch}, sequence ${l.sn}), the evidence shown at it and the payee paid, and the slot must lie in its window, after the upper bound of its opening transaction’s validity range and no later than it expires. The pool and the poison, freeze and top-up marks do not matter; a rotation changes the key state.`;
    case 'no-duplicity-proof': return `No accepted rival was presented at sequence ${l.sn}, epoch ${l.epoch}. A distinct rotation must meet the carried previous commitments and its own signing and witness rules.`;
    case 'slot-regression': return `Slot ${rec.slot} is before the last accepted slot ${rec.now}: the chain does not go backwards.`;
  }
  return 'Refused: ' + rec.reason;
}
/* @@CORE:words:END@@ */

/* @@CORE:theorems@@ */
// ---- the theorems as executable properties ---------------------------------
const THEOREMS = [
  { id: 'T1', title: 'The checkpoint cannot roll back',
    lean: ['T1_sn_monotone', 'T1_rotate_strict', 'T1_sn_monotone_all', 'trace_sn_monotone_all', 'T1_trace_sn_monotone'],
    plain: 'No step decreases the sequence a state records — between live states and at conviction; every rotation strictly increases it; along any trace the sequence never goes down.' },
  { id: 'T2', title: 'Keys change only by rotation',
    lean: ['T2_epoch_only_by_rotation'],
    plain: 'The key epoch changes only under a rotation, authorized by the next keys, and then by exactly one.' },
  { id: 'T3', title: 'Poison is local to one epoch',
    lean: ['T3_rotation_clears', 'T3_only_rotation_clears', 'T3_only_poison_sets', 'trace_poison_fold', 'T3_epoch_local'],
    plain: 'A rotation always yields an unpoisoned state; only a rotation clears the poison; only the poison sets it, from a clean state, changing nothing else and moving no value; along any play the checkpoint is poisoned exactly when the last epoch-relevant action was a poison.' },
  { id: 'T4', title: 'Poisoned keys can only be rotated; a thief of the current keys cannot rotate or freeze',
    lean: ['T4_poisoned_blocks_quorum_and_freeze', 'T4_poisoned_nonrotation_inert', 'T4_current_quorum_only_poisons', 'T4_current_key_thief_cannot_rotate_or_freeze'],
    plain: 'From a poisoned state the current quorum can do nothing and no proof can freeze it; nothing but the next keys yields a consumable state. The current keys’ only Cardano power is the poison. When the next keys never signed a rotation, no step is by the next keys and none freezes the checkpoint.' },
  { id: 'T5', title: 'Every ruled transition is enabled when its evidence is',
    lean: ['T5_every_bond_option', 'T5_keep_is_rotated', 'T5_deposit_on_full_is_keep', 'T5_keep_needs_no_intent', 'T5_poison_enabled', 'T5_freeze_enabled', 'T5_convict_enabled'],
    plain: 'Given a witnessed rotation (and, for a deposit, the new keys’ signature on it), both bond options are enabled whatever the pool holds (payment is never a gate); a keep is exactly the rotated datum plus the premium, and a deposit on full bonds is a keep; given the quorum an unpoisoned state can be poisoned; given a later rotation, a short pool, the freeze bond held and no poison the freeze is enabled; an accepted rival and an entitling commitment enable conviction from a live checkpoint.' },
  { id: 'T6', title: 'Three value components that never mix; the refund address is fixed; a deposit is signed by the new keys',
    lean: ['T6_component_conservation', 'T6_dreg_never_a_fee', 'T6_dreg_never_moves_between_checkpoint_live_states', 'T6_dreg_enters_only_at_birth', 'T6_refund_fixed', 'step_from_checkpoint_live_keeps_refund', 'T6_refund_fixed_along_trace', 'T6_refund_is_registration_address', 'T6_conviction_refunds_registration_address', 'T6_frozen_flips_only_by_rotation_or_freeze', 'T6_deposit_requires_new_keys', 'T6_relayer_cannot_park_age_or_close'],
    plain: 'For each of the conviction bond, the freeze bond and the pool: held plus in equals held after plus out. The conviction bond is never a fee, never moves between live states, and enters only at the registration. The refund address is the one the registration named and no step changes it: a conviction pays the freeze bond held and the pool to exactly that address. A deposit carries the new keys’ signature (D-038): a relayer with public data alone lands a keep and nothing else.' },
  { id: 'T7', title: 'The state is the fold of the accepted actions',
    lean: ['T7_step_iff_stepFn', 'T7_trace_iff_replay'],
    plain: 'The transition relation and the functional step agree exactly, and a trace is exactly a successful replay: replaying every accepted action from the origin reproduces the current state.' },
  { id: 'T8', title: 'One incarnation per AID: local custody and the connected registry',
    lean: ['T8_key_unknown_only_registers', 'local_progress_unless_checkpoint_convicted_or_key_terminal', 'T8_freeze_and_convict_actors_are_proof'],
    plain: 'Local registration is the only step from Key unknown. There is no owner exit: a live checkpoint leaves only by conviction. A convicted checkpoint has no local exit. Registration origins and the fold that makes the key terminal are checked in the connected system player.' },
  { id: 'T9', title: 'Juvenility is consumer policy',
    lean: ['consumableStateB_iff', 'T9_juvenility_is_consumer_only'],
    plain: 'No transition depends on the window W: the same action from the same state is accepted or refused identically under any W. The registry’s grace window is not this machine’s.' },
  { id: 'T10', title: 'A frozen checkpoint is inert to everyone but the next keys; one whose key is terminal holds no bonds or pool',
    lean: ['T10_inert_without_next_keys', 'T10_only_deposit_restores', 'T10_current_quorum_never_restores', 'T10_bonds_are_observable', 'key_terminal_holds_no_bonds_or_pool'],
    plain: 'If the freeze bond is missing, no step by anyone but the next keys yields a consumable state; only a depositing rotation restores consumability, and it does not restart juvenility; the current quorum never produces a consumable state; the bonds are positive, so a live checkpoint and a convicted identity are observably different in value; a convicted identity holds no bonds or pool.' },
  { id: 'T12', title: 'Conviction needs a proof and is exact',
    lean: ['checkpoint_convicted_only_by_conviction', 'trace_to_checkpoint_convicted', 'reachable_checkpoint_convicted', 'T12_key_terminal_is_permanent', 'trace_from_key_terminal', 'T12_convict_exact', 'convict_requires_entitlement', 'commitment_survives_topUp', 'commitment_survives_freeze', 'commitment_survives_poison', 'rotation_voids_commitment', 'checkpoint_convicted_step_impossible', 'trace_from_checkpoint_convicted', 'checkpoint_convicted_has_no_local_exit', 'checkpoint_convicted_consumer_refused', 'checkpoint_convicted_custody_observations'],
    plain: 'No local step leaves Convicted or Key terminal. An accepted rival comparison leaves the checkpoint convicted, with the retained representative, and only for the payee of a commitment naming this key state and this evidence, inside its window. A top-up, a freeze and a poison keep an open commitment; a rotation voids it. A conviction pays D to the convictor and the remaining bonds and pool to the refund address. Only an associated Registry fold makes the key terminal.' },
  { id: 'T14', title: 'The pool moves only by premium or top-up; a top-up is once per key state, at least one premium',
    lean: ['T14_pool_decreases_only_by_premium', 'T14_pool_increases_only_by_topup', 'topUp_adds_at_least_premium', 'second_topUp_refused', 'rotation_clears_topped_up', 'topped_up_set_only_by_topUp', 'topped_up_cleared_only_by_rotation', 'topped_up_kept_by_poison_and_freeze', 'topped_up_moves_only_on_evidence', 'at_most_one_topUp_between_rotations', 'registration_pool_at_least_premium'],
    plain: 'Between live states the pool decreases only by the premium under a paid rotation, and increases only by a top-up that changes nothing but the pool and the top-up mark. A registration delivers at least one premium. A top-up adds at least one premium, at most once between two rotations: it marks the key state, every rotation clears the mark, poison and freeze keep it, and a marked checkpoint moves only on KERI evidence.' },
  { id: 'T15', title: 'The freeze bond leaves only by freeze',
    lean: ['T15_b_leaves_only_by_freeze', 'T15_b_returns_only_by_deposit', 'T15_freeze_makes_inert'],
    plain: 'Between live states the freeze bond leaves only by a freeze (a later rotation presented, pool short, exactly B to the hunter, datum otherwise untouched); it returns only by a depositing rotation, in full; a freeze makes the checkpoint unconsumable.' },
  { id: 'T16', title: 'Every payment is named',
    lean: ['T16_payments_are_named'],
    plain: 'A hunter is paid only the premium or the freeze bond, a convictor only the conviction bond.' },
];

// ---- the Lean oracle: cells of the embedded corpus, keyed by what stepFn reads
// A step is identified by (params, slot, input state, action) and the values
// of the evidence predicates stepFn consults for it; two Env tables that agree
// on those are the same oracle for that step.
function evidenceBits(env, state, action, aid = 0, now = 0) {
  const k = actionKind(action); const d = (action && typeof action === 'object' && action[k] && typeof action[k] === 'object') ? action[k] : {};
  const l = liveOf(state);
  if (!l) return [];
  const e1 = natAdd(l.epoch, 1);
  switch (k) {
    case 'rotate': return [envRotationTo(env, l.epoch, l.sn, d["sn'"]), bondOpOk(env, e1, d.op)];
    case 'freeze': return [envRotationTo(env, l.epoch, l.sn, d["sn'"], 'freeze')];
    case 'poison': return [envQuorum(env, l.epoch)];
    case 'convict': return [envAcceptsRival(env, l.epoch, l.sn, aid), entitles(env, d.commitment, l, d.payee, now, aid)];
  }
  return [];
}
const cellKey = (params, now, input, action, env, aid = 0) => canon([{ D: params.D, B: params.B, P: params.P }, now, input, action, evidenceBits(env, input, action, aid, now)]);
const corpusIndexes = new WeakMap();
function corpusIndex(corpus) {
  if (!corpus || typeof corpus !== 'object') return null;
  let idx = corpusIndexes.get(corpus);
  if (idx) return idx;
  idx = new Map();
  const put = (params, now, input, action, env, result, where) => idx.set(cellKey(params, now, input, action, env), { result, where });
  const p = corpus.params;
  for (const tr of corpus.traces || []) (tr.steps || []).forEach((st, i) => put(p, st.now, st.input, st.action, tr.env, st.result, 'trace ' + tr.name + ' step ' + i));
  const g = corpus.grid;
  if (g) for (const c of g.cells || []) put(p, g.now, g.states[c.s], g.actions[c.a], g.envs[c.e], c.result, 'grid cell ' + c.s + '/' + c.a + '/' + c.e);
  for (const sc of corpus.stories || []) (sc.steps || []).forEach(st => put(st.params, st.now, st.input, st.action, st.env, st.result, 'story ' + sc.story + ' step ' + st.index));
  corpusIndexes.set(corpus, idx);
  return idx;
}
function leanCell(corpus, params, now, input, action, env, aid = 0) {
  const idx = corpusIndex(corpus); if (!idx) return undefined;
  return idx.get(cellKey(params, now, input, action, env, aid));
}

// theoremReport(before, after, record) → one row per Lean declaration of
// CheckpointGoals.lean, keyed by its exact name: {exhibited, holds, notes, by}.
// `exhibited`: the theorem's antecedent held on this step, so the play shows
// it; `holds`: its consequent held (vacuously true when not exhibited); `by`
// names the declaration the row instantiates. The page's lamps are the
// fourteen groups of THEOREMS, folded over the rows by lampsOf.
function theoremReport(before, after, rec) {
  const p = before.params, env = before.env, aid = rec.aid;
  const pre = rec.pre, post = rec.state, ok = rec.ok, kind = rec.kind, actor = rec.actor;
  const lp = liveOf(pre), lq = liveOf(post);
  const preK = stateKind(pre), postK = stateKind(post);
  const pp = preK === 'checkpointLive' && postK === 'checkpointLive';
  const a = rec.action, d = (a && typeof a === 'object' && a[Object.keys(a)[0]] && typeof a[Object.keys(a)[0]] === 'object') ? a[Object.keys(a)[0]] : {};
  const f = rec.flow || flow({});
  // the step crossed the boundary: everything it read is a Lean value (the
  // theorems quantify over Lean values only, so a boundary refusal exhibits none)
  const boundaryOk = !validateParams(p) && !validateEnv(env) && !validateState(pre) && isNat(rec.slot) && normalizeAction(a).ok;
  const stepped = boundaryOk && rec.stepped;
  const out = {};
  const row = (name, exhibited, checks) => {
    const notes = exhibited ? checks().filter(c => !c[0]).map(c => c[1]) : [];
    out[name] = { exhibited: !!exhibited, holds: !exhibited || !notes.length, notes, by: [name] };
  };
  const eq = (x, y) => canon(x) === canon(y);
  const e1 = boundaryOk && lp ? natAdd(lp.epoch, 1) : null;
  const mine = rec.aid === after.aid;
  const origin = after.origin, lo = liveOf(origin);
  // the first live checkpoint of this play and the accepted actions after it: the
  // trace theorems quantify traces from a live checkpoint, and a play from Key unknown
  // carries one from its first accepted step that produced a checkpoint
  const accepted = before.records.filter(r => r.ok && r.aid === rec.aid);
  const firstPresent = lo ? { l: lo, es: after.history } : (() => { const k = accepted.findIndex(r => stateKind(r.state) === 'checkpointLive'); return k < 0 ? null : { l: liveOf(accepted[k].state), es: after.history.slice(k + 1) }; })();
  const snPre = snOf(pre), snPost = ok ? snOf(post) : null;
  const rot = kind === 'rotate', op = rot ? d.op : null;
  const rotEv = !!lp && stepped && envRotationTo(env, lp.epoch, lp.sn, d["sn'"], kind === 'freeze' ? 'freeze' : 'advance') && lp.sn < d["sn'"];
  // what a thief of the current keys can present: no rotation from the key state at all
  const noRotFrom = (e, sn) => boundaryOk && !(env.mintTransactions?.advances ?? []).some(r => r.epoch === e && r.sn === sn &&
    ['freeze','advance'].includes(r.kind) && envRotationTo(env, e, sn, r.next, r.kind));
  const heldZero = x => x.dreg === 0 && x.b === 0 && x.pool === 0;
  const hi = held(p, pre), ho = held(p, post);
  const pr = paid(f.refund), ph = paid(f.hunter), pc = paid(f.convictor);
  const keepShaped = () => { const bIn0 = f.bIn === 0 && f.dregIn === 0 && f.poolIn === 0; const fl = eq(f, flow({ hunter: premium(p, lp, d.payee) })); const st = eq(post, checkpointLive(rotated(p, lp, d["sn'"]))); return [bIn0, fl, st]; };

  // ---- T1: the checkpoint cannot roll back
  row('T1_sn_monotone', ok && pp, () => [[lp.sn <= lq.sn, 'sequence decreased between live states']]);
  row('T1_rotate_strict', ok && pp && rot, () => [[lp.sn < lq.sn, 'a rotation did not increase the sequence']]);
  row('T1_sn_monotone_all', ok && snPre !== null && snPost !== null, () => [[snPre <= snPost, 'the recorded sequence decreased']]);
  const snSeen = mine ? before.records.filter(r => r.ok && r.aid === rec.aid).map(r => snOf(r.state)).filter(x => x !== null) : [];
  row('trace_sn_monotone_all', ok && mine && snPost !== null && (snOf(origin) !== null || snSeen.length > 0), () => [
    [(snOf(origin) === null || snOf(origin) <= snPost) && snSeen.every(x => x <= snPost), 'along this play a recorded sequence was higher than the one now recorded']]);
  row('T1_trace_sn_monotone', ok && mine && !!lq && !!firstPresent && firstPresent.es.length > 0, () => [[firstPresent.l.sn <= lq.sn, 'the sequence is below the first checkpoint of this play']]);
  // ---- T2: keys change only by rotation
  row('T2_epoch_only_by_rotation', ok && pp && lq.epoch !== lp.epoch, () => [
    [actor === 'nextKeys', 'the epoch changed without the next keys'], [lq.epoch === lp.epoch + 1, 'the epoch did not move by one']]);
  // ---- T3: poison is epoch-local
  row('T3_rotation_clears', ok && pp && rot, () => [[lq.poisoned === false, 'a rotation left the poison']]);
  row('T3_only_rotation_clears', ok && pp && lp.poisoned && !lq.poisoned, () => [[actor === 'nextKeys', 'the poison was cleared by something else than a rotation']]);
  row('T3_only_poison_sets', ok && pp && !lp.poisoned && lq.poisoned, () => [
    [kind === 'poison' && eq(lq, { ...lp, poisoned: true }) && eq(f, flow({})), 'the poison was set by something else, or it changed more than the bit']]);
  row('trace_poison_fold', ok && mine && !!lq && !!firstPresent && firstPresent.es.length > 0, () => [[lq.poisoned === poisonAfter(firstPresent.l.poisoned, firstPresent.es), 'the poison bit is not the fold of the actions over the bit this play started with']]);
  row('T3_epoch_local', ok && mine && !!lq && stateKind(origin) === 'keyUnknown', () => [[lq.poisoned === poisonAfter(false, after.history), 'poisoned, but the last epoch-relevant action was not a poison (or the reverse)']]);
  // ---- T4: poisoned keys can only be rotated; the current quorum only poisons; the thief
  const quorumOrFreeze = actor === 'currentQuorum' || kind === 'freeze';
  row('T4_poisoned_blocks_quorum_and_freeze', boundaryOk && !!lp && lp.poisoned && (ok || quorumOrFreeze), () => [[!ok || !quorumOrFreeze, 'the current quorum acted, or a freeze landed, on a poisoned checkpoint']]);
  row('T4_poisoned_nonrotation_inert', ok && !!lp && lp.poisoned && actor !== 'nextKeys', () => [[!consumableEver(p, post), 'a non-rotation made a poisoned checkpoint consumable']]);
  row('T4_current_quorum_only_poisons', ok && actor === 'currentQuorum', () => [[kind === 'poison', 'the current quorum did something other than poison']]);
  row('T4_current_key_thief_cannot_rotate_or_freeze', ok && !!lp && noRotFrom(lp.epoch, lp.sn), () => [
    [actor !== 'nextKeys', 'with no rotation from the key state, a next-keys step landed'], [kind !== 'freeze', 'with no rotation from the key state, a freeze landed']]);
  // ---- T5: totality — the evidence antecedent held ⇒ the step is accepted
  const anteRot = rot && rotEv && bondOpOk(env, e1, op);
  row('T5_every_bond_option', anteRot, () => [[ok, 'the rotation’s evidence held (and a deposit was signed) but it was refused: ' + rec.reason]]);
  row('T5_keep_is_rotated', ok && rot && op === 'keep', () => { const [, fl, st] = keepShaped(); return [[fl, 'a keep’s flow is not the premium to the payee and nothing else'], [st, 'a keep’s datum is not the rotated datum']]; });
  row('T5_deposit_on_full_is_keep', ok && rot && op === 'deposit' && !!lp && !lp.frozen, () => { const [bIn0, fl, st] = keepShaped(); return [[bIn0, 'a deposit on full bonds brought something'], [fl, 'a deposit on full bonds paid other than a keep'], [st, 'a deposit on full bonds left other than the rotated datum'], [!!lq && lq.bornAt === lp.bornAt, 'a deposit on full bonds reset juvenility']]; });
  row('T5_keep_needs_no_intent', rot && op === 'keep' && rotEv, () => [[ok, 'a keep was refused although the rotation is witnessed: ' + rec.reason]]);
  row('T5_poison_enabled', kind === 'poison' && stepped && !!lp && envQuorum(env, lp.epoch) && !lp.poisoned, () => [[ok, 'the quorum signed on a clean state but the poison was refused: ' + rec.reason]]);
  row('T5_freeze_enabled', kind === 'freeze' && rotEv && lp.pool < p.P && !lp.frozen && !lp.poisoned, () => [[ok, 'the freeze’s evidence held but it was refused: ' + rec.reason]]);
  row('T5_convict_enabled', kind === 'convict' && stepped && !!lp && envAcceptsRival(env, lp.epoch, lp.sn, aid) && entitles(env, d.commitment, lp, d.payee, rec.slot, aid), () => [[ok, 'an accepted rival comparison and an entitling commitment were presented but the conviction was refused: ' + rec.reason]]);
  row('convict_requires_entitlement', ok && kind === 'convict', () => [[!!lp && entitles(env, d.commitment, lp, d.payee, rec.slot, aid), 'a conviction landed without a commitment entitling its payee at this slot']]);
  // ---- a commitment follows the key state. The commitment sampled is one a hunter opened over the key state
  // before this step, read in its first eligible slot, with and without a proof of duplicity at that key state.
  const heldOpen = () => commitmentFor(lp, 3, rec.slot, aid), ripe = () => rec.slot + 1;
  const convictWith = (e, l) => step(p, e, { convict: { payee: 3, commitment: heldOpen() } }, ripe(), checkpointLive(l), aid).ok;
  const keptBy = () => [env, envAdd(env, { duplicityAt: [lp.epoch, lp.sn] }, aid)].flatMap(e => [
    [entitles(e, heldOpen(), lq, 3, ripe(), aid) === entitles(e, heldOpen(), lp, 3, ripe(), aid), 'the step changed whom an open commitment entitles'],
    [convictWith(e, lq) === convictWith(e, lp), 'the step changed whether a conviction on an open commitment is accepted']]);
  row('commitment_survives_topUp', ok && pp && kind === 'topUp', keptBy);
  row('commitment_survives_freeze', ok && pp && kind === 'freeze', keptBy);
  row('commitment_survives_poison', ok && pp && kind === 'poison', keptBy);
  row('rotation_voids_commitment', ok && pp && rot, () => {
    const e = envAdd(envAdd(env, { duplicityAt: [lp.epoch, lp.sn] }, aid), { duplicityAt: [lq.epoch, lq.sn] }, aid);
    return [[!entitles(e, heldOpen(), lq, 3, ripe(), aid), 'a commitment over the key state before the rotation still entitles'],
      [!convictWith(e, lq), 'a conviction on a commitment over the key state before the rotation was accepted']];
  });
  // ---- T6: value, the fixed refund address, and the deposit signature
  row('T6_component_conservation', ok, () => [
    [big(hi.dreg) + big(f.dregIn) === big(ho.dreg) + big(pr.dreg) + big(ph.dreg) + big(pc.dreg), 'conviction bond not conserved'],
    [big(hi.b) + big(f.bIn) === big(ho.b) + big(pr.b) + big(ph.b) + big(pc.b), 'freeze bond not conserved'],
    [big(hi.pool) + big(f.poolIn) === big(ho.pool) + big(pr.pool) + big(ph.pool) + big(pc.pool), 'pool not conserved']]);
  row('T6_dreg_never_a_fee', ok, () => [
    [ph.dreg === 0, 'a hunter was paid from the conviction bond'],
    [pr.dreg === 0 || (pr.dreg === p.D && hi.dreg === p.D && ho.dreg === 0), 'the conviction bond left partially, or not from a checkpoint holding it, to the refund address'],
    [pc.dreg === 0 || (pc.dreg === p.D && hi.dreg === p.D && postK === 'checkpointConvicted' && !!lp && eq(post.checkpointConvicted.h, hashOfLive(lp))), 'the conviction bond went to a convictor without a conviction, or partially']]);
  row('T6_dreg_never_moves_between_checkpoint_live_states', ok && pp, () => [[f.dregIn === 0 && pr.dreg === 0 && ph.dreg === 0 && pc.dreg === 0, 'the conviction bond moved between two live states']]);
  row('T6_dreg_enters_only_at_birth', ok && f.dregIn !== 0, () => [
    [kind === 'register' && preK === 'keyUnknown', 'the conviction bond entered other than at the registration'],
    [f.dregIn === p.D && f.bIn === p.B && !!lq && lq.frozen === false && lq.bornAt === rec.slot, 'a birth did not bring both bonds in full, unfrozen, born now']]);
  row('T6_refund_fixed', ok && pp, () => [[lq.refundTo === lp.refundTo, 'a step between live states moved the refund address']]);
  row('step_from_checkpoint_live_keeps_refund', ok && !!lp, () => [[(!!lq && lq.refundTo === lp.refundTo) || postK === 'checkpointConvicted', 'a step from a live state neither kept the refund address nor left the checkpoint convicted']]);
  row('T6_refund_fixed_along_trace', ok && mine && !!lq && !!firstPresent && firstPresent.es.length > 0, () => [[lq.refundTo === firstPresent.l.refundTo, 'the refund address differs from the first checkpoint of this play']]);
  const registration = mine && stateKind(origin) === 'keyUnknown' && after.history.length > 0 && actionKind(after.history[0][1]) === 'register' ? after.history[0][1].register : null;
  row('T6_refund_is_registration_address', ok && mine && !!lq && stateKind(origin) === 'keyUnknown', () => [[!!registration && registration.refund === lq.refundTo, 'the live checkpoint does not hold the refund address its registration named']]);
  row('T6_conviction_refunds_registration_address', ok && kind === 'convict' && !!lp && !!registration, () => [[eq(f.refund, payment(registration.refund, 0, bHeldOf(p, lp), lp.pool)), 'the conviction did not pay the freeze bond held and the pool to the registration’s refund address']]);
  row('T6_frozen_flips_only_by_rotation_or_freeze', ok && pp && lq.frozen !== lp.frozen, () => [[actor === 'nextKeys' || kind === 'freeze', 'the freeze bond moved under poison or top-up']]);
  row('T6_deposit_requires_new_keys', ok && rot && op === 'deposit', () => [[envDepositAuthorized(env, e1), 'a deposit landed without the new keys’ signature on it']]);
  const noDeposit = boundaryOk && e1 !== null && !envDepositAuthorized(env, e1);
  row('T6_relayer_cannot_park_age_or_close', ok && actor === 'nextKeys' && noDeposit, () => [[rot && op === 'keep', 'with no signed deposit at the new epoch, something other than a keep landed']]);
  // ---- T7: parity with the Lean — the cell in the embedded corpus, and the fold
  const cell = stepped ? leanCell(before.corpus, p, rec.slot, pre, a, env, aid) : undefined;
  row('T7_step_iff_stepFn', cell !== undefined, () => [
    [(cell.result === null) === !ok, 'Lean ' + (cell.result === null ? 'refuses' : 'applies') + ' this step (' + cell.where + '), the core ' + (ok ? 'applied' : 'refused: ' + rec.reason)],
    [!ok || cell.result === null || eq(f, cell.result.flow), 'flow differs from Lean (' + cell.where + ')'],
    [!ok || cell.result === null || eq(post, cell.result.state), 'post-state differs from Lean (' + cell.where + ')']]);
  out.T7_step_iff_stepFn.cell = cell !== undefined ? cell.where : null;
  if (cell === undefined && rec.stepped) out.T7_step_iff_stepFn.notes = ['the Lean was not asked about this exact step: T7 not shown'];
  row('T7_trace_iff_replay', ok && mine && cell !== undefined, () => [
    [(() => { const rp = replay(p, after.envAll, after.originSlot, after.origin, after.history, aid); return rp.ok && eq(rp.state, post); })(), 'replay of the accepted actions does not reproduce the state']]);
  // ---- T8: one incarnation per AID — the registry leaf over its three states
  const leafPre = leafOfAid(before, rec.aid), leafPost = leafOfAid(after, rec.aid);
  row('T8_key_unknown_only_registers', stepped && preK === 'keyUnknown', () => [[ok === (kind === 'register' && p.P <= d.pool0), 'from keyUnknown, something other than a registration of at least one premium happened, or such a registration was refused']]);
  const enabledFrom = st => { const k = stateKind(st); if (k === 'keyUnknown') return step(p, env, { register: { refund: 0, pool0: p.P } }, rec.slot, st, aid).ok; if (k === 'checkpointLive') return step(p, env, { topUp: { x: p.P } }, rec.slot, st, aid).ok; return false; };
  row('local_progress_unless_checkpoint_convicted_or_key_terminal', ok && mine && postK !== 'keyTerminal' && postK !== 'checkpointConvicted' && !(lq && lq.toppedUp), () => [[enabledFrom(post), 'no step is enabled from a state that is neither convicted, nor that of a terminal key, nor topped up']]);
  row('T8_freeze_and_convict_actors_are_proof', boundaryOk && (kind === 'freeze' || kind === 'convict'), () => [[actorOf(a) === 'proof', 'a proof-bearing action is not classed as one']]);
  // ---- T9: juvenility is consumer policy; the consumer's program is its predicate
  row('consumableStateB_iff', stepped, () => [[consumable(p, rec.slot, post).ok === consumableB(p, rec.slot, post), 'the consumer’s Bool mirror disagrees with the conjuncts']]);
  const r0 = rec.stepped ? step(p, env, a, rec.slot, pre, aid) : null;
  let untouched = true, rT = null, differing = [];
  if (rec.stepped) {
    const trap = new Proxy(p, { get(t, k) { if (k === 'W' && !validatingParams) throw new Error('W read'); return t[k]; } });
    try { rT = step(trap, env, a, rec.slot, pre, aid); } catch (e) { untouched = false; }
    const samples = [0, 1, 2, 3, 5, 7, 11, 1000, 31536000, MAX_NAT, p.W + 1, p.W > 0 ? p.W - 1 : 4, (rec.slot * 7919 + 13) % 100000];
    differing = samples.filter(w => !eq(r0, step({ ...p, W: w }, env, a, rec.slot, pre, aid)));
  }
  row('T9_juvenility_is_consumer_only', rec.stepped, () => [[untouched && eq(r0, rT), 'the transition read W'], [!differing.length, 'the step differs under W = ' + differing.slice(0, 3).join(', ')]]);
  // ---- T10: a frozen checkpoint is inert to everyone but the next keys; one whose key is terminal holds no bonds or pool
  const frozenPre = boundaryOk && !!lp && lp.frozen;
  row('T10_inert_without_next_keys', ok && frozenPre && actor !== 'nextKeys', () => [[!consumableEver(p, post), 'someone but the next keys made a frozen checkpoint consumable']]);
  row('T10_only_deposit_restores', ok && frozenPre && consumableEver(p, post), () => [[rot && op === 'deposit' && !!lq && lq.frozen === false && lq.bornAt === lp.bornAt && f.bIn === p.B, 'consumability restored other than by a depositing rotation bringing B, juvenility untouched']]);
  row('T10_current_quorum_never_restores', ok && actor === 'currentQuorum', () => [[!consumableEver(p, post), 'the current quorum produced a consumable state']]);
  row('T10_bonds_are_observable', boundaryOk && !!lp, () => [
    [hi.dreg !== 0, 'a live checkpoint holds no conviction bond: it cannot be told from a convicted identity in value'],
    [!lp.frozen || hi.b !== p.B, 'a frozen checkpoint holds the full freeze bond: freezing is not observable in value']]);
  row('key_terminal_holds_no_bonds_or_pool', boundaryOk && (preK === 'keyTerminal' || (ok && postK === 'keyTerminal')), () => [
    [preK !== 'keyTerminal' || heldZero(hi), 'a key-terminal state holds bonds or pool'],
    [!ok || postK !== 'keyTerminal' || heldZero(ho), 'a step left bonds or pool on a key-terminal state']]);
  // ---- T12: conviction needs a proof and is exact; a terminal key is permanent
  const pending = postK === 'checkpointConvicted' ? post.checkpointConvicted.h : null;
  const acceptedAt = (table, slot, action, live) => {
    const reveal = action?.convict;
    return !!reveal && !!live && eq(hashOfLive(live), pending) &&
      envAcceptsRival(table, live.epoch, live.sn, aid) && entitles(table, reveal.commitment, live, reveal.payee, slot, aid);
  };
  row('checkpoint_convicted_only_by_conviction', ok && !!pending, () => [
    [acceptedAt(env, rec.slot, a, lp), 'a convicted checkpoint has no accepted conviction of its spent key state']]);
  // The trace quantifies over one environment. Replay its accepted prefix with
  // the accumulated evidence and the current parameters, starting at its seed.
  function readPendingTrace() {
    if (!mine || !boundaryOk || !pending) return null;
    let state = origin, lastSlot = before.originSlot, revealed = false;
    for (const [slot, action] of before.history) {
      const result = step(p, before.envAll, action, slot, state, aid);
      if (!result.ok || slot < lastSlot) return null;
      revealed ||= acceptedAt(before.envAll, slot, action, liveOf(state));
      state = result.state;
      lastSlot = slot;
    }
    if (!eq(state, pre) || (ok && rec.slot < lastSlot)) return null;
    if (!ok) return {revealed, endsHere: eq(pre, post)};
    const result = step(p, before.envAll, a, rec.slot, state, aid);
    return {revealed: revealed || acceptedAt(before.envAll, rec.slot, a, lp),
      endsHere: result.ok && eq(result.state, post)};
  }
  const pendingTrace = readPendingTrace();
  row('trace_to_checkpoint_convicted', !!pendingTrace, () => [
    [eq(origin, post) || pendingTrace.revealed, 'the playing history neither starts convicted here nor contains the matching reveal']]);
  row('reachable_checkpoint_convicted', !!pendingTrace && origin === 'keyUnknown', () => [
    [pendingTrace.endsHere && pendingTrace.revealed, 'the play from keyUnknown has no trace to this convicted state with a matching reveal']]);
  row('T12_key_terminal_is_permanent', stepped && preK === 'keyTerminal', () => [[!ok, 'a step left Key terminal']]);
  row('checkpoint_convicted_step_impossible', stepped && preK === 'checkpointConvicted', () => [[!ok, 'a local step left the convicted state']]);
  row('checkpoint_convicted_has_no_local_exit', stepped && preK === 'checkpointConvicted', () => [[!ok, 'the local function accepted an action on a convicted checkpoint']]);
  row('trace_from_checkpoint_convicted', stepped && preK === 'checkpointConvicted', () => [[eq(pre, post), 'a local play changed a convicted checkpoint']]);
  row('checkpoint_convicted_consumer_refused', boundaryOk && postK === 'checkpointConvicted', () => [[!consumable(p, rec.slot, post).ok && !consumableB(p, rec.slot, post), 'a convicted checkpoint became consumable']]);
  row('checkpoint_convicted_custody_observations', boundaryOk && postK === 'checkpointConvicted', () => [[hasOutput(post) && representativeHeld(post) === 1 && leafOf(post) === 'keyActive' && snOf(post) === post.checkpointConvicted.h.sn && eq(held(p, post), { dreg: 0, b: 0, pool: 0 }), 'convicted output, representative, active key, sequence or bond observations differ']]);
  const wasTerminal = mine && (stateKind(origin) === 'keyTerminal' || before.records.some(r => r.ok && r.aid === rec.aid && stateKind(r.state) === 'keyTerminal'));
  row('trace_from_key_terminal', wasTerminal, () => [[stateKind(post) === 'keyTerminal' && eq(post, pre), 'a play that reached Key terminal moved on']]);
  row('T12_convict_exact', kind === 'convict' && stepped && preK === 'checkpointLive', () => [
    [ok === (envAcceptsRival(env, lp.epoch, lp.sn, aid) && entitles(env, d.commitment, lp, d.payee, rec.slot, aid)), 'conviction accepted without a proof against the checkpoint’s key state or without a commitment entitling its payee, or refused with both'],
    [!ok || (postK === 'checkpointConvicted' && eq(post.checkpointConvicted.h, hashOfLive(lp))), "a conviction did not leave the checkpoint convicted with the checkpoint's original key state"],
    [!ok || eq(f, flow({ refund: payment(lp.refundTo, 0, bHeldOf(p, lp), lp.pool), convictor: payment(d.payee, p.D, 0, 0) })), 'the conviction flow is not exactly D to the convictor and the rest to the refund address']]);
  // ---- T14: the pool
  row('T14_pool_decreases_only_by_premium', ok && pp && lq.pool < lp.pool, () => [
    [actor === 'nextKeys' && big(lq.pool) + big(p.P) === big(lp.pool) && ph.pool === p.P, 'the pool decreased other than by the premium under a rotation']]);
  row('T14_pool_increases_only_by_topup', ok && pp && (lp.pool < lq.pool || kind === 'topUp'), () => [
    [!(lp.pool < lq.pool) || (kind === 'topUp' && lp.toppedUp === false && p.P <= d.x && eq(f, flow({ poolIn: d.x })) && big(lq.pool) === big(lp.pool) + big(d.x) && eq({ ...lq, pool: 0, toppedUp: true }, { ...lp, pool: 0, toppedUp: true }) && lq.toppedUp === true), 'the pool increased other than by the first top-up of the key state, of at least the premium, changing nothing but the pool and the mark'],
    [kind !== 'topUp' || big(lq.pool) === big(lp.pool) + big(d.x), 'a top-up did not add exactly its amount (precision lost)']]);
  // ---- the bounded top-up
  row('topUp_adds_at_least_premium', ok && kind === 'topUp', () => [
    [p.P <= d.x, 'a top-up of less than the premium landed'],
    [eq(f, flow({ poolIn: d.x })), 'a top-up flow is not exactly its amount in'],
    [!!lp && lp.toppedUp === false && !!lq && eq(lq, { ...lp, pool: lp.pool + d.x, toppedUp: true }), 'a top-up landed on a key state already topped up, or changed more than the pool and the mark']]);
  row('second_topUp_refused', stepped && kind === 'topUp' && !!lp && lp.toppedUp === true, () => [[!ok, 'a second top-up of one key state landed']]);
  row('rotation_clears_topped_up', ok && pp && rot, () => [[lq.toppedUp === false, 'a rotation left the top-up mark']]);
  row('topped_up_set_only_by_topUp', ok && pp && !lp.toppedUp && lq.toppedUp, () => [[kind === 'topUp', 'the top-up mark was set by something other than a top-up']]);
  row('topped_up_cleared_only_by_rotation', ok && pp && lp.toppedUp && !lq.toppedUp, () => [[rot, 'the top-up mark was cleared by something other than a rotation']]);
  row('topped_up_kept_by_poison_and_freeze', ok && pp && (kind === 'poison' || kind === 'freeze'), () => [[lq.toppedUp === lp.toppedUp, 'a poison or a freeze changed the top-up mark']]);
  row('topped_up_moves_only_on_evidence', ok && !!lp && lp.toppedUp === true, () => [[actor !== 'anyone', 'a step open to anyone landed on a checkpoint already topped up']]);
  const sinceRotation = (() => { const es = after.history; let k = -1; es.forEach(([, x], i) => { if (actionKind(x) === 'rotate') k = i; }); const seg = es.slice(k + 1); const lo0 = k < 0 ? liveOf(origin) : null; return { topUps: seg.filter(([, x]) => actionKind(x) === 'topUp').length, marked: lo0 && lo0.toppedUp ? 1 : 0 }; })();
  row('at_most_one_topUp_between_rotations', ok && mine, () => [[sinceRotation.topUps + sinceRotation.marked <= 1, 'more than one top-up landed between two rotations']]);
  row('registration_pool_at_least_premium', ok && kind === 'register', () => [[p.P <= d.pool0, 'a registration delivered less than one premium']]);
  // ---- T15: the freeze bond
  row('T15_b_leaves_only_by_freeze', ok && pp && !lp.frozen && lq.frozen, () => [
    [kind === 'freeze' && envRotationTo(env, lp.epoch, lp.sn, d["sn'"], kind === 'freeze' ? 'freeze' : 'advance') && lp.pool < p.P && eq(lq, { ...lp, frozen: true }) && eq(f, flow({ hunter: payment(d.payee, 0, p.B, 0) })), 'the freeze bond left other than by an exact freeze']]);
  row('T15_b_returns_only_by_deposit', ok && pp && lp.frozen && !lq.frozen, () => [[rot && op === 'deposit' && f.bIn === p.B, 'the freeze bond returned other than by a deposit bringing B']]);
  row('T15_freeze_makes_inert', ok && kind === 'freeze', () => [[!consumableEver(p, post), 'a freeze left the checkpoint consumable']]);
  // ---- T16: payments are named
  row('T16_payments_are_named', ok && (f.hunter !== null || f.convictor !== null), () => [
    [f.hunter === null || eq(ph, { dreg: 0, b: 0, pool: p.P }) || eq(ph, { dreg: 0, b: p.B, pool: 0 }), 'a hunter was paid something other than the premium or the freeze bond'],
    [f.convictor === null || eq(pc, { dreg: hi.dreg, b: 0, pool: 0 }), 'a convictor was paid something other than the conviction bond held']]);
  return out;
}
// the page's lamps: the fourteen groups of THEOREMS folded over the rows
function lampsOf(rows) {
  const out = {};
  for (const g of THEOREMS) {
    const rs = g.lean.map(n => rows[n]).filter(Boolean);
    const exhibited = rs.some(r => r.exhibited);
    const notes = rs.filter(r => !r.holds).flatMap(r => r.notes.map(n => r.by[0] + ': ' + n));
    out[g.id] = { exhibited, holds: !notes.length, notes, by: rs.filter(r => r.exhibited).map(r => r.by[0]) };
    if (g.id === 'T7') { out.T7.cell = rows.T7_step_iff_stepFn ? rows.T7_step_iff_stepFn.cell : null; if (!exhibited && rows.T7_step_iff_stepFn && rows.T7_step_iff_stepFn.notes.length) out.T7.notes = rows.T7_step_iff_stepFn.notes; }
  }
  return out;
}
/* @@CORE:theorems:END@@ */

/* @@CORE:suite@@ */
// ---- the executable suite: scenarios and the Lean corpus ---------------------
// Shared by the gates (Node) and the page's ?selftest=1 (browser): one
// implementation of "does this scenario play as written" and "does the
// Lean corpus replay through this core".
function matchesPartial(got, want) {
  if (want === null || typeof want !== 'object' || Array.isArray(want)) return canon(got) === canon(want);
  if (got === null || typeof got !== 'object') return false;
  return Object.keys(want).every(k => matchesPartial(got[k], want[k]));
}
// checkScenario(scenario, label, corpus) → {problems, stepsRun, asserted, exhibited, timeline, forks}
// timeline: one entry per trunk step with the session after it and the record (if
// any); forks: [{id, at, title, timeline}], each replayed from the trunk session
// after step `at` — a scenario is a tree, the trunk and its forks
function checkScenario(sc, label, corpus) {
  const problems = [], asserted = [], exhibited = new Set();
  let stepsRun = 0;
  // one step of a branch: evidence, seed, params override, the action or the
  // slot move, every expectation; returns the session after it and the record
  const applyStep = (session, st, where) => {
    const saved = session.params;
    if (st.params) session = withParams(session, st.params);
    if (st.seed !== undefined) {
      const bad = validateState(st.seed);
      if (bad) { problems.push(where + ': seed refused: ' + bad.reason + ' ' + bad.message); return { session, record: null }; }
      session = seed(session, st.seed);
    }
    if (st.evidence) {
      for (const r of st.evidence.remove || []) session = removeEvidence(session, r);
      for (const r of st.evidence.add || []) session = addEvidence(session, r);
    }
    const ex = st.expect || {};
    let record = null;
    if (st.action === undefined) {
      const mv = setSlot(session, st.slot);
      if (!mv.ok) problems.push(where + ': slot ' + st.slot + ' refused: ' + mv.reason);
      else session = mv.session;
    } else {
      const out = attempt(session, st.action, st.slot);
      session = out.session; record = out.record; stepsRun++;
      if (ex.ok !== undefined && record.ok !== ex.ok)
        problems.push(where + ': expected ok=' + ex.ok + ', got ok=' + record.ok + (record.ok ? '' : ' (' + record.reason + ')'));
      if (ex.reason !== undefined) { asserted.push(ex.reason); if (record.reason !== ex.reason) problems.push(where + ': expected reason «' + ex.reason + '», got «' + record.reason + '»'); }
      if (Object.hasOwn(ex, 'modelResult') && canon(record.ok ? {flow:record.flow,state:record.state} : null) !== canon(ex.modelResult)) problems.push(where + ': complete Lean result mismatch');
      if (record.ok && ex.live !== undefined) {
        const l = liveOf(record.state);
        if (!l || !matchesPartial(l, ex.live)) problems.push(where + ': live datum mismatch — expected ⊇ ' + JSON.stringify(ex.live) + ' got ' + JSON.stringify(l));
      }
      if (record.ok && ex.state !== undefined && canon(record.state) !== canon(ex.state)) problems.push(where + ': state mismatch — expected ' + canon(ex.state) + ' got ' + canon(record.state));
      if (record.ok && ex.flow !== undefined && canon(record.flow) !== canon(flow(ex.flow))) problems.push(where + ': flow mismatch — expected ' + canon(flow(ex.flow)) + ' got ' + canon(record.flow));
      const th = record.theorems;   // one row per Lean declaration: exhibits are pinned by name
      const failing = Object.keys(th).filter(id => !th[id].holds);
      if (failing.length) problems.push(where + ': theorem VIOLATED: ' + failing.map(id => id + ' (' + th[id].notes.join('; ') + ')').join(' · '));
      const shown = Object.keys(th).filter(id => th[id].exhibited).sort();
      shown.forEach(id => exhibited.add(id));
      if (ex.exhibits !== undefined) {
        const want = ex.exhibits.slice().sort();
        if (JSON.stringify(shown) !== JSON.stringify(want)) problems.push(where + ': exhibits mismatch — expected [' + want + '] got [' + shown + ']');
      }
      if (!record.ok) { const text = explain(record, session); if (typeof text !== 'string' || text.length < 12) problems.push(where + ': refusal «' + record.reason + '» has no explanation'); }
    }
    if (st.params) session = withParams(session, saved);
    if (ex.verdict !== undefined) {
      const v = consumable(session.params, session.now, session.state);
      if (v.verdict !== ex.verdict) problems.push(where + ': verdict mismatch — expected «' + ex.verdict + '» got «' + v.verdict + '»');
    }
    return { session, record };
  };
  const branch = (session, steps, where) => {
    const timeline = [];
    steps.forEach((st, i) => { const r = applyStep(session, st, where(i)); session = r.session; timeline.push({ step: st, session, record: r.record }); });
    return timeline;
  };
  // the trunk, then every fork from the trunk session it departs from
  const origin = newSession(sc.params, { aid: 0, corpus: corpus || null });
  const timeline = branch(origin, sc.steps || [], i => label + ' step ' + i);
  const forks = [];
  (sc.forks || []).forEach((fk, k) => {
    const at = fk.at;
    if (!Number.isInteger(at) || at < 0 || at >= timeline.length) { problems.push(label + ' fork ' + (fk.id || k) + ': departs after trunk step ' + at + ', which does not exist'); return; }
    if (!fk.id || !Array.isArray(fk.steps) || !fk.steps.length) { problems.push(label + ' fork ' + (fk.id || k) + ': needs an id and steps'); return; }
    forks.push({ id: fk.id, at, title: fk.title || fk.id, timeline: branch(timeline[at].session, fk.steps, i => label + ' fork ' + fk.id + ' step ' + i) });
  });
  return { problems, stepsRun, asserted, exhibited: [...exhibited], timeline, forks };
}
// checkCorpus(corpus) → {applied, refused, cons, theoremChecks, reasons}: every
// step of the Lean corpus (applied and refused) must agree with step(); every
// applied step must satisfy every theorem
function checkCorpus(corpus) {
  const reasons = [];
  if (!Array.isArray(corpus.duplicity) || !corpus.duplicity.length) reasons.push('concrete duplicity cases missing or empty');
  for (const row of corpus.duplicity || []) {
    try {
      const { epoch, sn, context, rival, name } = row.input;
      if (concreteDuplicityAt(epoch, sn, context, rival) !== row.accepted) reasons.push('duplicity ' + name + ': verdict differs from Lean');
    } catch (e) { reasons.push('invalid concrete duplicity case: ' + e.message); }
  }
  let applied = 0, refused = 0, theoremChecks = 0, cons = 0;
  const p = corpus.params;
  const pv = validateParams(p); if (pv) reasons.push('corpus params invalid: ' + pv);
  // the boundary first: every state and every evidence table the corpus carries
  // is validated by name before any cell is replayed; a corrupted one is a
  // refusal of the verifier, whatever the Lean said about that cell
  // — inputs and results alike: every state, evidence table, action, slot,
  // flow and result the corpus carries, before any comparison
  const badState = (where, s) => { const b = validateState(s); if (b) reasons.push(where + ': ' + b.reason + ' ' + b.field + ' (' + b.message + ')'); return !!b; };
  const badEnv = (where, e) => { const b = validateEnv(e); if (b) reasons.push(where + ': ' + b.reason + ' ' + b.field + ' (' + b.message + ')'); return !!b; };
  const badFlow = (where, f) => { const b = validateFlow(f); if (b) reasons.push(where + ': ' + b.reason + ' ' + b.field + ' (' + b.message + ')'); return !!b; };
  const badSlot = (where, n) => { if (isNat(n)) return false; reasons.push(where + ': invalid-nat now (not a non-negative integer)'); return true; };
  const badAction = (where, a) => { const n = normalizeAction(a); if (n.ok) return false; reasons.push(where + ': ' + n.reason + ' ' + n.field); return true; };
  const badResult = (where, r) => { if (r === null) return false; if (!r || typeof r !== 'object' || Array.isArray(r) || Object.keys(r).length !== 2 || !('flow' in r) || !('state' in r)) { reasons.push(where + ': invalid-result (a result is null or exactly {flow, state})'); return true; } const f = badFlow(where + ' flow', r.flow); return badState(where + ' state', r.state) || f; };
  for (const tr of corpus.traces || []) {
    badEnv('trace ' + tr.name + ' env', tr.env);
    (tr.steps || []).forEach((st, i) => { const w = 'trace ' + tr.name + ' step ' + i; badSlot(w, st.now); badState(w + ' input', st.input); badAction(w + ' action', st.action); badResult(w + ' result', st.result); });
  }
  if (corpus.grid) {
    const g = corpus.grid;
    badSlot('grid now', g.now);
    (g.states || []).forEach((s, i) => badState('grid state ' + i, s)); (g.envs || []).forEach((e, i) => badEnv('grid env ' + i, e)); (g.actions || []).forEach((a, i) => badAction('grid action ' + i, a));
    (g.cells || []).forEach(c => badResult('grid cell s=' + c.s + ' a=' + c.a + ' e=' + c.e + ' result', c.result));
    (g.consumable || []).forEach(c => badSlot('consumable probe s=' + c.s, c.now));
  }
  for (const sc of corpus.stories || []) for (const st of sc.steps || []) {
    const where = 'story ' + sc.story + ' step ' + st.index;
    const pv2 = validateParams(st.params); if (pv2) reasons.push(where + ': invalid-params ' + pv2);
    badSlot(where, st.now); badState(where + ' input', st.input); badEnv(where + ' env', st.env); badAction(where + ' action', st.action); badResult(where + ' result', st.result);
  }
  if (reasons.length) return { applied, refused, cons, theoremChecks, storyCells: 0, reasons };
  // The local Lean driver records EnvTable.read for identifier zero.
  const envOf = env => ({...newSession(p, {aid: 0, corpus}), env, envAll: env});
  const compare = (where, env, now, input, action, want) => {
    const got = step(p, env, action, now, input);
    if (want === null) { if (got.ok) reasons.push(where + ': Lean refused, the core applied'); else refused++; return null; }
    if (!got.ok) { reasons.push(where + ': Lean applied, the core refused (' + got.reason + ')'); return null; }
    if (canon(got.flow) !== canon(want.flow)) reasons.push(where + ': flow differs — lean=' + canon(want.flow) + ' core=' + canon(got.flow));
    if (canon(got.state) !== canon(want.state)) reasons.push(where + ': post-state differs — lean=' + canon(want.state) + ' core=' + canon(got.state));
    applied++; return got;
  };
  const theorems = (where, session, action, now) => {
    const out = attempt(session, action, now); theoremChecks++;
    const th = out.record.theorems; const failing = Object.keys(th).filter(id => !th[id].holds);
    if (failing.length) reasons.push(where + ': theorem VIOLATED: ' + failing.map(id => id + ' (' + th[id].notes.join('; ') + ')').join(' · '));
    return out.session;
  };
  for (const tr of corpus.traces || []) {
    let session = envOf(tr.env); let s = tr.initial;
    if (canon(s) !== canon('keyUnknown')) reasons.push('trace ' + tr.name + ': initial state is not keyUnknown');
    (tr.steps || []).forEach((st, i) => {
      const where = 'trace ' + tr.name + ' step ' + i;
      if (canon(st.input) !== canon(s)) reasons.push(where + ': input discontinuous');
      compare(where, session.env, st.now, st.input, st.action, st.result);
      session = theorems(where, session, st.action, st.now);
      s = st.result ? st.result.state : s;
    });
  }
  const g = corpus.grid;
  if (!g || !Array.isArray(g.cells) || !g.cells.length) reasons.push('grid missing or empty');
  else {
    for (const c of g.cells) {
      const input = g.states[c.s], action = g.actions[c.a], env = g.envs[c.e];
      const where = 'grid cell s=' + c.s + ' a=' + c.a + ' e=' + c.e;
      compare(where, env, g.now, input, action, c.result);
      if (c.result) { let session = envOf(env); if (stateKind(input) !== 'keyUnknown') session = seed(session, input); theorems(where, session, action, g.now); }
    }
    for (const c of g.consumable || []) { const v = consumable(p, c.now, g.states[c.s]); cons++; if (v.ok !== c.consumable) reasons.push('consumable probe s=' + c.s + ' now=' + c.now + ': lean=' + c.consumable + ' core=' + v.ok); }
  }
  // story cells: Lean's verdict on every story step it could construct
  let storyCells = 0;
  for (const sc of corpus.stories || []) for (const st of sc.steps || []) {
    storyCells++;
    const where = 'story ' + sc.story + ' step ' + st.index;
    const pv2 = validateParams(st.params); if (pv2) { reasons.push(where + ': cell params invalid: ' + pv2); continue; }
    const got = step(st.params, st.env, st.action, st.now, st.input);
    if (st.result === null) { if (got.ok) reasons.push(where + ': Lean refused, the core applied'); else refused++; }
    else if (!got.ok) reasons.push(where + ': Lean applied, the core refused (' + got.reason + ')');
    else { if (canon(got.flow) !== canon(st.result.flow) || canon(got.state) !== canon(st.result.state)) reasons.push(where + ': flow or post-state differs from Lean'); applied++; }
  }
  return { applied, refused, cons, theoremChecks, storyCells, reasons };
}
/* @@CORE:suite:END@@ */

export {
  hasOutput, representativeHeld,
  admittedWeights, thresholdSatisfied, derivedWitnesses, verifiedSigners, signingValid, receiptsValid, rotationValid, concreteDuplicityAt, observedSpend,
  canon, isNat, commitmentFor, entitles, REASONS, VERDICTS, LEAN_GUARDS, LEAN_SPLITS, VERDICT_CONJUNCTS, constructorOf,
  validateParams, ACTION_KINDS, BOND_OPS, actionKind, normalizeAction, actorOf,
  EV_KINDS, EV_ARITY, emptyEnv, envHas, envAdd, envRemove, envUnion, validateEnv, bondOpOk, stateKind, liveOf, checkpointLive, payment, flow, held, paid, snOf, leafOf, leafKind, rotated, premium, bHeldOf,
  LIVE_NATS, LIVE_BOOLS, validateState, validateFlow, step, consumable, consumableB, consumableEver, replay, poisonAfter, poisonSinceLastRotation,
  newSession, withParams, addEvidence, removeEvidence, seed, seedOther, stateOfAid, leafOfAid, allAids, setSlot, attempt, heldSoFar,
  MAX_NAT, natAdd, parseNat, lossyJsonNumbers, parseJsonExact, evidenceBits, cellKey, leanCell,
  CAST, whoAddr, STATE_WORDS, stateWord, VERDICT_WORDS, BOND_OP_WORDS, bondOpWord, explain, THEOREMS, theoremReport, lampsOf,
  matchesPartial, checkScenario, checkCorpus,
};
