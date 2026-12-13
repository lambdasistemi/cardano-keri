/*
 * core.mjs — the pure core of the checkpoint-freshness simulator: a JavaScript
 * transcription of `step`, `replay`, `initial`, `enrolled` and the helpers they
 * call, from lean/CardanoKeri/Freshness/Machine.lean, and the theorems of
 * lean/CardanoKeri/Freshness/Goals.lean as executable properties, one row per
 * declaration keyed by its exact name.
 *
 * No DOM, no storage, no clock. JSON shapes follow Lean's derived `ToJson`
 * exactly, so the corpus the Lean driver emits compares byte for byte after key
 * sorting: a structure is an object, a constructor with fields is
 * `{ctor: {fields}}`, a nullary constructor is its name as a string, `Option`
 * is the value or `null`, a pair is a two-element array.
 *
 * The slices between `@@CORE:<id>@@` markers are inlined verbatim into the
 * page by build.mjs; the page runs this code, not a copy of it.
 */

/* @@CORE:model@@ */
/* ---- exact naturals --------------------------------------------------- */
// A Lean `Nat` is unbounded; JavaScript is exact to 2^53 - 1. Inputs and every
// sum the machine computes are refused by name beyond it, never rounded.
const isNat = x => Number.isSafeInteger(x) && x >= 0;
class Boundary extends Error { constructor(field) { super('invalid-nat/' + field); this.field = field; } }
class Shape extends Error { constructor(name) { super(name); this.name_ = name; } }
const addN = (a, b, field) => { const r = a + b; if (!isNat(r)) throw new Boundary(field); return r; };
const monus = (a, b) => (a >= b ? a - b : 0);

/* ---- structural equality and lists (Lean `List` semantics) ------------ */
function sortKeys(v) {
  if (Array.isArray(v)) return v.map(sortKeys);
  if (v && typeof v === 'object') { const o = {}; for (const k of Object.keys(v).sort()) o[k] = sortKeys(v[k]); return o; }
  return v;
}
const canon = v => JSON.stringify(sortKeys(v));
const eq = (a, b) => canon(a) === canon(b);
const has = (xs, x) => xs.some(y => eq(y, x));
const eraseDups = xs => { const out = []; for (const x of xs) if (!has(out, x)) out.push(x); return out; };
const nodup = xs => eraseDups(xs).length === xs.length;
const eraseFirst = (xs, x) => { const i = xs.findIndex(y => eq(y, x)); return i < 0 ? xs.slice() : [...xs.slice(0, i), ...xs.slice(i + 1)]; };
const range = n => Array.from({ length: n }, (_, i) => i);
const clone = v => JSON.parse(JSON.stringify(v));
const ctorOf = x => (typeof x === 'string' ? [x, {}] : (x && typeof x === 'object' && Object.keys(x).length === 1 ? [Object.keys(x)[0], x[Object.keys(x)[0]]] : [null, null]));

/* ---- every named refusal of Machine.lean, in its declaration order ---- */
const LEAN_REFUSALS = ['unwillingController', 'saidReused', 'notPreRotated', 'unlistedReceipt', 'duplicateReceipt',
  'underReceipted', 'servedBeyondLog', 'keyNotInLog', 'witnessHasNoLog', 'privateWitnesses', 'witnessNotCompromised',
  'notLaterEstablishment', 'notJointlyConfirmed', 'suspendedCheckpoint', 'notFollowingRotation', 'notCommittedKeys',
  'claimOpen', 'keysRetired', 'notSuspended', 'noClaim', 'notClaimedRotation', 'eventNotInLog', 'windowOpen', 'withheld',
  'expiredValidity', 'noReplies', 'replyNotHeld', 'duplicateWitness', 'unlistedWitness', 'disagreeingReplies',
  'notCheckpointState', 'futureDated', 'noToken', 'cannotSign', 'notCheckpointKey', 'noAttestation', 'notMinted',
  'notLatestEvent', 'tooFewWitnesses', 'tooOld', 'beyondLog', 'beforeCheckpoint', 'signedByLaterKeys', 'notAnchored'];
// the simulator's own boundary refusals (no Lean guard): a value outside the exact domain, or a value that is not a
// Lean value of the declared type
const BOUNDARY_REFUSALS = ['invalid-nat', 'invalid-state', 'invalid-action'];
const PARTIES = ['controller', 'hunter', 'attacker'];
// a refusal of the boundary is not a verdict of the machine: no theorem row reads it
const outsideDomain = reason => typeof reason === 'string' && BOUNDARY_REFUSALS.some(b => reason === b || reason.startsWith(b + '/'));

/* ---- shape validation: complete value, every field, nothing extra ------- */
// schema: 'nat' | 'bool' | 'party' | 'comparison' | {list:S} | {opt:S} | {pair:[S,S]} | {obj:{f:S}} | {sum:{ctor:{f:S}|null}}
const KEYSTATE = { obj: { key: 'nat', next: 'nat', witnesses: { list: 'nat' }, threshold: 'nat' } };
const SEAL = { sum: { delegate: { child: 'nat' }, issue: { credential: 'nat' }, revoke: { credential: 'nat' } } };
const FACTS = { obj: { s: 'nat', d: 'nat', ee: 'nat', k: 'nat', n: 'nat', b: { list: 'nat' }, bt: 'nat' } };
const REPLY = { obj: { witness: 'nat', dt: 'nat', facts: FACTS } };
const ATTESTATION = { obj: { s: 'nat', d: 'nat', ee: 'nat', k: 'nat', n: 'nat', attestedAt: 'nat', count: 'nat' } };
const CONSUMER = { obj: { id: 'nat', requirement: { opt: { obj: { minCount: 'nat', maxAge: 'nat' } } }, comparison: 'comparison' } };
const QUERY = { sum: { delegated: { child: 'nat' }, valid: { credential: 'nat' } } };
const USE = { sum: { keys: { party: 'party', signer: 'nat' }, anchor: { party: 'party', view: 'nat', query: QUERY } } };
const EVENT = { obj: { said: 'nat', madeAt: 'nat', body: { sum: { establishment: { state: KEYSTATE }, interaction: { seals: { list: SEAL } } } },
  receipts: { list: { pair: ['nat', 'nat'] } } } };
const STATE_SCHEMA = { obj: {
  now: 'nat', kel: { list: EVENT }, checkpoint: 'nat', faultBound: 'nat', window: 'nat', bond: 'nat',
  claim: { opt: { obj: { suspender: 'party', rotation: 'nat', openedAt: 'nat', bond: 'nat' } } }, stakeHeld: 'nat',
  freezeBond: 'nat', bondHeld: 'bool', payouts: { list: { pair: ['party', 'nat'] } }, suspended: 'bool',
  settled: { opt: 'nat' }, reposts: { list: { pair: ['party', 'nat'] } },
  slashed: { list: { obj: { suspender: 'party', refuter: 'party', amount: 'nat' } } }, willing: 'bool',
  witnessesPublic: 'bool', publicity: { list: { pair: ['nat', 'bool'] } }, served: 'nat',
  seen: { list: { pair: ['nat', 'nat'] } }, leaked: { list: 'nat' }, compromised: { list: 'nat' },
  replies: { list: { obj: { holder: 'party', reply: REPLY } } },
  tokens: { list: { obj: { attestation: ATTESTATION, holder: 'party' } } },
  accepted: { list: { obj: { consumer: CONSUMER, use: USE, time: 'nat', upper: 'nat', checkpoint: 'nat',
    attestation: { opt: ATTESTATION } } } } } };
const ACTION_SCHEMA = { sum: {
  tick: { by_: 'nat' }, rotate: { said: 'nat', next: 'nat', witnesses: { list: 'nat' }, threshold: 'nat', receipts: { list: 'nat' } },
  interact: { said: 'nat', seals: { list: SEAL }, receipts: { list: 'nat' } }, receipt: { i: 'nat', ws: { list: 'nat' } },
  serve: { upTo: 'nat' }, setPublic: { pub: 'bool' }, leak: { key: 'nat' }, compromise: { w: 'nat' },
  query: { party: 'party', w: 'nat' }, forge: { w: 'nat', dt: 'nat', facts: FACTS },
  advance: { party: 'party', to: 'nat' }, suspend: { party: 'party', rotation: 'nat' },
  refute: { party: 'party', rotation: 'nat' }, settle: { party: 'party' }, lift: { party: 'party' },
  mint: { party: 'party', upper: 'nat', replies: { list: REPLY } }, burn: { party: 'party', a: ATTESTATION },
  spend: { c: CONSUMER, party: 'party', signer: 'nat', upper: 'nat', a: { opt: ATTESTATION } },
  consume: { c: CONSUMER, party: 'party', view: 'nat', query: QUERY, upper: 'nat', a: { opt: ATTESTATION } } } };

// returns null, or {kind: 'nat'|'shape', path}
function check(schema, v, path) {
  if (schema === 'nat') return isNat(v) ? null : (typeof v === 'number' && Number.isFinite(v) ? { kind: 'nat', path } : { kind: 'shape', path });
  if (schema === 'bool') return typeof v === 'boolean' ? null : { kind: 'shape', path };
  if (schema === 'party') return PARTIES.includes(v) ? null : { kind: 'shape', path };
  if (schema === 'comparison') return v === 'establishment' || v === 'latestEvent' ? null : { kind: 'shape', path };
  if (schema.list) {
    if (!Array.isArray(v)) return { kind: 'shape', path };
    for (let i = 0; i < v.length; i++) { const e = check(schema.list, v[i], path); if (e) return e; }
    return null;
  }
  if (schema.opt) return v === null ? null : check(schema.opt, v, path);
  if (schema.pair) {
    if (!Array.isArray(v) || v.length !== 2) return { kind: 'shape', path };
    return check(schema.pair[0], v[0], path) || check(schema.pair[1], v[1], path);
  }
  if (schema.obj) {
    if (!v || typeof v !== 'object' || Array.isArray(v)) return { kind: 'shape', path };
    const ks = Object.keys(schema.obj);
    for (const k of Object.keys(v)) if (!ks.includes(k)) return { kind: 'shape', path: k };
    for (const k of ks) { if (!(k in v)) return { kind: 'shape', path: k }; const e = check(schema.obj[k], v[k], k); if (e) return e; }
    return null;
  }
  if (schema.sum) {
    const [c, d] = ctorOf(v);
    if (c === null || !(c in schema.sum)) return { kind: 'shape', path };
    const fs = schema.sum[c];
    if (typeof v === 'string' || fs === null) return fs === null && typeof v === 'string' ? null : { kind: 'shape', path };
    return check({ obj: fs }, d, path);
  }
  throw new Error('bad schema');
}
const validateState = s => {
  const e = check(STATE_SCHEMA, s, '');
  return e ? (e.kind === 'nat' ? 'invalid-nat/' + e.path : 'invalid-state/' + e.path) : null;
};
const validateAction = a => {
  const e = check(ACTION_SCHEMA, a, '');
  return e ? (e.kind === 'nat' ? 'invalid-nat/' + e.path : (e.path ? 'invalid-action/' + e.path : 'invalid-action')) : null;
};

/* ---- reading the log (Machine.lean, "Reading the log") ------------------ */
const keyStateOf = e => (e.body.establishment ? e.body.establishment.state : null);
const sealsOf = e => (e.body.interaction ? e.body.interaction.seals : []);
const receiptors = e => e.receipts.map(r => r[0]);
const receiptorsBy = (e, t) => e.receipts.filter(r => r[1] <= t).map(r => r[0]);
const stateAt = (log, i) => (i >= 0 && i < log.length ? keyStateOf(log[i]) : null);
function latestEstablishment(log) {
  let acc = null;
  log.forEach((e, i) => { const ks = keyStateOf(e); if (ks) acc = [i, ks]; });
  return acc;
}
function nextEstablishment(log, cp) {
  for (let i = 0; i < log.length; i++) if (cp < i && stateAt(log, i)) return i;
  return null;
}
const logAsOf = (log, tau) => { const out = []; for (const e of log) { if (e.madeAt <= tau) out.push(e); else break; } return out; };
const currentKey = log => { const l = latestEstablishment(log); return l ? l[1].key : null; };
const keyAt = (log, tau) => currentKey(logAsOf(log, tau));
function factsOf(log) {
  if (!log.length) return null;
  const last = log[log.length - 1], l = latestEstablishment(log);
  if (!l) return null;
  return { s: log.length - 1, d: last.said, ee: l[0], k: l[1].key, n: l[1].next, b: l[1].witnesses, bt: l[1].threshold };
}
const seenBy = (seen, w) => { const p = seen.find(q => q[0] === w); return p ? p[1] : 0; };
const receive = (seen, ws, n) => [...ws.map(w => [w, Math.max(n, seenBy(seen, w))]), ...seen.filter(p => !ws.includes(p[0]))];
const withReceipts = (log, receiptsList, t) => receiptsList.map(w => [w, t]);

// acceptedBy / rotationAcceptedBy return null (ok) or a refusal name
function acceptedBy(ks, receipts) {
  if (!receipts.every(w => ks.witnesses.includes(w))) return 'unlistedReceipt';
  if (!nodup(receipts)) return 'duplicateReceipt';
  if (!(ks.threshold <= receipts.length)) return 'underReceipted';
  return null;
}
function rotationAcceptedBy(prev, nw, receipts) {
  if (!receipts.every(w => prev.witnesses.includes(w) || nw.witnesses.includes(w))) return 'unlistedReceipt';
  if (!nodup(receipts)) return 'duplicateReceipt';
  if (!(nw.threshold <= receipts.filter(w => nw.witnesses.includes(w)).length)) return 'underReceipted';
  return null;
}
function enrolled(inception, receipts, window, bond, freezeBond) {
  return inception.witnesses.length > 0 && 0 < inception.threshold && inception.threshold <= inception.witnesses.length &&
    acceptedBy(inception, receipts) === null && 0 < window && 0 < bond && 0 < freezeBond;
}
const anchors = log => log.flatMap(sealsOf);
function queryHolds(q, log) {
  const [c, d] = ctorOf(q), as = anchors(log);
  if (c === 'delegated') return has(as, { delegate: { child: d.child } });
  return has(as, { issue: { credential: d.credential } }) && !has(as, { revoke: { credential: d.credential } });
}
const laterEstablishment = (log, cp, view) => {
  for (let i = 0; i <= Math.min(view, log.length - 1); i++) if (cp < i && stateAt(log, i)) return true;
  return false;
};
const checkpointState = s => stateAt(s.kel, s.checkpoint);
const outgoingQuorum = (faultBound, n) => Math.floor(addN(n, faultBound, 'faultBound') / 2) + 1;
function jointWith(log, faultBound, j, recs) {
  const e = j >= 0 && j < log.length ? log[j] : null;
  const l = e ? latestEstablishment(log.slice(0, j)) : null;
  if (!e || !l) return false;
  const prev = l[1], ws = eraseDups(prev.witnesses);
  return !!keyStateOf(e) && outgoingQuorum(faultBound, ws.length) <= ws.filter(w => recs(e).includes(w)).length;
}
const jointAt = (log, fb, j) => jointWith(log, fb, j, receiptors);
const jointBy = (log, fb, j, t) => jointWith(log, fb, j, e => receiptorsBy(e, t));
const jointlyConfirmed = (log, fb, cp, to) => {
  for (let j = 0; j <= Math.min(to, log.length - 1); j++) if (cp < j && stateAt(log, j) && !jointAt(log, fb, j)) return false;
  return true;
};
const listedAt = (s, cp) => { const k = stateAt(s.kel, cp); return k ? eraseDups(k.witnesses) : []; };
const compromisedListed = (s, cp) => listedAt(s, cp).filter(w => s.compromised.includes(w)).length;
const behind = (s, cp, i) => { const e = i < s.kel.length ? s.kel[i] : null; return e ? listedAt(s, cp).filter(w => !receiptors(e).includes(w)).length : 0; };
const behindBy = (s, cp, i, t) => {
  const e = i < s.kel.length ? s.kel[i] : null;
  if (!e) return 0;
  return t < e.madeAt ? 0 : listedAt(s, cp).filter(w => !receiptorsBy(e, t).includes(w)).length;
};
const publicAt = (s, t) => { const xs = s.publicity.filter(p => p[0] <= t); return xs.length ? xs[xs.length - 1][1] : false; };
const keysBehind = (s, cp) => { const i = nextEstablishment(s.kel, cp); return i === null ? 0 : behind(s, cp, i); };
const obtains = (s, p, upTo) => (p === 'controller' ? s.willing : s.witnessesPublic || upTo <= s.served);
const canSign = (s, p, k) => (p === 'controller' ? s.willing && currentKey(s.kel) === k : p === 'hunter' ? false : s.leaked.includes(k));
const namesState = (a, cp, ks) => a.ee === cp && a.k === ks.key && a.n === ks.next;
const namesLatest = (a, log, view) => a.s === view && view < log.length && log[view].said === a.d;
const oldest = (r, rs) => rs.reduce((m, x) => Math.min(m, x.dt), r.dt);
const attestationOf = (r, rest) => ({ s: r.facts.s, d: r.facts.d, ee: r.facts.ee, k: r.facts.k, n: r.facts.n, attestedAt: oldest(r, rest), count: rest.length + 1 });
const slashOf = (refuter, claim) => (claim ? [{ suspender: claim.suspender, refuter, amount: claim.bond }] : []);
const roster = log => { const l = latestEstablishment(log); return l ? l[1].witnesses : []; };
const upToDate = s => eraseDups(roster(s.kel)).filter(w => seenBy(s.seen, w) === s.kel.length);
const receiptRoster = (log, i) => {
  const e = i >= 0 && i < log.length ? log[i] : null, nw = e ? keyStateOf(e) : null;
  const l = latestEstablishment(log.slice(0, i));
  if (nw && l) return [...l[1].witnesses, ...nw.witnesses];
  if (nw) return nw.witnesses;
  if (l) return i < log.length ? l[1].witnesses : [];
  return [];
};

/* ---- the machine ---------------------------------------------------- */
class Refused extends Error { constructor(reason) { super(reason); this.reason = reason; } }
const refuse = r => { throw new Refused(r); };
const nextOf = s => ({ ...s, now: addN(s.now, 1, 'now') });
const acts = (s, p) => { if (p === 'controller' && !s.willing) refuse('unwillingController'); };

function fresh(s, c, upper, a, latest) {
  const r = c.requirement;
  if (r === null) return;
  if (a === null) refuse('noAttestation');
  if (!s.tokens.some(t => eq(t.attestation, a))) refuse('notMinted');
  const ks = checkpointState(s);
  if (!ks) refuse('notCheckpointState');
  if (!namesState(a, s.checkpoint, ks)) refuse('notCheckpointState');
  if (!latest(a)) refuse('notLatestEvent');
  if (!(r.minCount <= a.count)) refuse('tooFewWitnesses');
  if (!(upper <= addN(a.attestedAt, r.maxAge, 'attestedAt'))) refuse('tooOld');
}
function append(s, said, body, accepted, receipts) {
  if (s.kel.some(e => e.said === said)) refuse('saidReused');
  if (accepted) refuse(accepted);
  const t = addN(s.now, 1, 'now');
  return { ...s, now: t, kel: [...s.kel, { said, madeAt: t, body, receipts: receipts.map(w => [w, t]) }],
    seen: receive(s.seen, receipts, addN(s.kel.length, 1, 'kel')) };
}

// `step` returns {ok: true, state} or {ok: false, reason}; a value outside the exact domain is refused by name first
function step(s, action) {
  const bad = validateState(s) || validateAction(action);
  if (bad) return { ok: false, reason: bad };
  try { return { ok: true, state: stepInner(s, action) }; } catch (e) {
    if (e instanceof Refused) return { ok: false, reason: e.reason };
    if (e instanceof Boundary || e instanceof Shape) return { ok: false, reason: e.message };
    throw e;
  }
}
function stepInner(s0, action) {
  const [kind, d] = ctorOf(action);
  switch (kind) {
    case 'tick': return { ...s0, now: addN(s0.now, d.by_, 'now') };
    case 'rotate': {
      const l = latestEstablishment(s0.kel);
      if (!l) refuse('notPreRotated');
      const ks = l[1], nw = { key: ks.next, next: d.next, witnesses: d.witnesses, threshold: d.threshold };
      return append(s0, d.said, { establishment: { state: nw } }, rotationAcceptedBy(ks, nw, d.receipts), d.receipts);
    }
    case 'interact': {
      const l = latestEstablishment(s0.kel);
      if (!l) refuse('notPreRotated');
      return append(s0, d.said, { interaction: { seals: d.seals } }, acceptedBy(l[1], d.receipts), d.receipts);
    }
    case 'receipt': {
      const s = nextOf(s0);
      const e = d.i < s.kel.length ? s.kel[d.i] : null;
      if (!e) refuse('eventNotInLog');
      const rr = receiptRoster(s.kel, d.i);
      if (!d.ws.every(w => rr.includes(w))) refuse('unlistedReceipt');
      if (!(nodup(d.ws) && d.ws.every(w => !receiptors(e).includes(w)))) refuse('duplicateReceipt');
      const kel = s.kel.slice();
      kel[d.i] = { ...e, receipts: [...e.receipts, ...d.ws.map(w => [w, s.now])] };
      return { ...s, kel, seen: receive(s.seen, d.ws, addN(d.i, 1, 'i')) };
    }
    case 'serve': {
      if (!(d.upTo <= s0.kel.length)) refuse('servedBeyondLog');
      return { ...s0, served: d.upTo };
    }
    case 'setPublic': { const s = nextOf(s0); return { ...s, witnessesPublic: d.pub, publicity: [...s.publicity, [s.now, d.pub]] }; }
    case 'leak': {
      if (!s0.kel.some(e => { const k = keyStateOf(e); return k && k.key === d.key; })) refuse('keyNotInLog');
      return { ...s0, leaked: [...s0.leaked, d.key] };
    }
    case 'compromise': return { ...s0, compromised: [...s0.compromised, d.w] };
    case 'query': {
      const s = nextOf(s0);
      acts(s, d.party);
      if (!(d.party === 'controller' || s.witnessesPublic)) refuse('privateWitnesses');
      const f = factsOf(s.kel.slice(0, seenBy(s.seen, d.w)));
      if (!f) refuse('witnessHasNoLog');
      return { ...s, replies: [...s.replies, { holder: d.party, reply: { witness: d.w, dt: s.now, facts: f } }] };
    }
    case 'forge': {
      if (!s0.compromised.includes(d.w)) refuse('witnessNotCompromised');
      return { ...s0, replies: [...s0.replies, { holder: 'attacker', reply: { witness: d.w, dt: d.dt, facts: d.facts } }] };
    }
    case 'advance': {
      const s = nextOf(s0);
      acts(s, d.party);
      if (s.suspended) refuse('suspendedCheckpoint');
      if (!(s.checkpoint < d.to && stateAt(s.kel, d.to))) refuse('notLaterEstablishment');
      if (!jointlyConfirmed(s.kel, s.faultBound, s.checkpoint, d.to)) refuse('notJointlyConfirmed');
      if (!obtains(s, d.party, addN(d.to, 1, 'to'))) refuse('withheld');
      return { ...s, checkpoint: d.to, claim: null, stakeHeld: 0, slashed: [...s.slashed, ...slashOf(d.party, s.claim)] };
    }
    case 'suspend': {
      const s = nextOf(s0), i = d.rotation;
      acts(s, d.party);
      if (s.suspended) refuse('suspendedCheckpoint');
      if (s.claim) refuse('claimOpen');
      if (!(nextEstablishment(s.kel, s.checkpoint) === i)) refuse('notFollowingRotation');
      const ks = checkpointState(s);
      if (!ks) refuse('notFollowingRotation');
      const k = stateAt(s.kel, i);
      if (!(k && k.key === ks.next)) refuse('notCommittedKeys');
      if (!obtains(s, d.party, addN(i, 1, 'rotation'))) refuse('withheld');
      return { ...s, claim: { suspender: d.party, rotation: i, openedAt: s.now, bond: s.bond }, stakeHeld: s.bond };
    }
    case 'refute': {
      const s = nextOf(s0), i = d.rotation;
      acts(s, d.party);
      const c = s.claim;
      if (!c) refuse('noClaim');
      if (!(i === c.rotation)) refuse('notClaimedRotation');
      if (!jointAt(s.kel, s.faultBound, c.rotation)) refuse('notJointlyConfirmed');
      if (!obtains(s, d.party, addN(c.rotation, 1, 'rotation'))) refuse('withheld');
      return { ...s, checkpoint: c.rotation, claim: null, stakeHeld: 0, slashed: [...s.slashed, ...slashOf(d.party, s.claim)] };
    }
    case 'settle': {
      const s = nextOf(s0);
      acts(s, d.party);
      const c = s.claim;
      if (!c) refuse('noClaim');
      if (!(addN(c.openedAt, s.window, 'openedAt') <= s.now)) refuse('windowOpen');
      return { ...s, claim: null, stakeHeld: 0, suspended: true, settled: c.rotation, bondHeld: false,
        payouts: [...s.payouts, [c.suspender, addN(s.freezeBond, c.bond, 'freezeBond')]] };
    }
    case 'lift': {
      const s = nextOf(s0);
      acts(s, d.party);
      if (!s.suspended) refuse('notSuspended');
      if (s.settled === null) refuse('notSuspended');
      const i = s.settled;
      if (!jointAt(s.kel, s.faultBound, i)) refuse('notJointlyConfirmed');
      if (!obtains(s, d.party, addN(i, 1, 'settled'))) refuse('withheld');
      return { ...s, checkpoint: i, suspended: false, settled: null, bondHeld: true, reposts: [...s.reposts, [d.party, s.freezeBond]] };
    }
    case 'mint': {
      const s = nextOf(s0), rs = d.replies;
      acts(s, d.party);
      if (!(s.now <= d.upper)) refuse('expiredValidity');
      if (!rs.length) refuse('noReplies');
      const r = rs[0], rest = rs.slice(1);
      if (!rs.every(x => has(s.replies, { holder: d.party, reply: x }))) refuse('replyNotHeld');
      if (!nodup(rs.map(x => x.witness))) refuse('duplicateWitness');
      const ks = checkpointState(s);
      if (!ks) refuse('notCheckpointState');
      if (!rs.every(x => ks.witnesses.includes(x.witness))) refuse('unlistedWitness');
      if (!rs.every(x => eq(x.facts, r.facts))) refuse('disagreeingReplies');
      const f = r.facts;
      if (!(f.ee === s.checkpoint && f.k === ks.key && f.n === ks.next && eq(f.b, ks.witnesses) && f.bt === ks.threshold)) refuse('notCheckpointState');
      if (!rs.every(x => x.dt <= d.upper)) refuse('futureDated');
      return { ...s, tokens: [...s.tokens, { attestation: attestationOf(r, rest), holder: d.party }] };
    }
    case 'burn': {
      const s = nextOf(s0);
      acts(s, d.party);
      const t = { attestation: d.a, holder: d.party };
      if (!has(s.tokens, t)) refuse('noToken');
      return { ...s, tokens: eraseFirst(s.tokens, t) };
    }
    case 'spend': {
      const s = nextOf(s0);
      if (s.suspended) refuse('suspendedCheckpoint');
      if (s.claim) refuse('keysRetired');
      if (!(s.now <= d.upper)) refuse('expiredValidity');
      if (!canSign(s, d.party, d.signer)) refuse('cannotSign');
      const ks = checkpointState(s);
      if (!ks) refuse('notCheckpointKey');
      if (!(ks.key === d.signer)) refuse('notCheckpointKey');
      fresh(s, d.c, d.upper, d.a, () => true);
      return { ...s, accepted: [...s.accepted, { consumer: d.c, use: { keys: { party: d.party, signer: d.signer } }, time: s.now,
        upper: d.upper, checkpoint: s.checkpoint, attestation: d.a }] };
    }
    case 'consume': {
      const s = nextOf(s0);
      acts(s, d.party);
      if (s.suspended) refuse('suspendedCheckpoint');
      if (!(s.now <= d.upper)) refuse('expiredValidity');
      if (!(d.view < s.kel.length)) refuse('beyondLog');
      if (!(s.checkpoint <= d.view)) refuse('beforeCheckpoint');
      if (laterEstablishment(s.kel, s.checkpoint, d.view)) refuse('signedByLaterKeys');
      if (!obtains(s, d.party, addN(d.view, 1, 'view'))) refuse('withheld');
      if (!queryHolds(d.query, s.kel.slice(0, d.view + 1))) refuse('notAnchored');
      fresh(s, d.c, d.upper, d.a, att => (d.c.comparison === 'establishment' ? true : namesLatest(att, s.kel, d.view)));
      return { ...s, accepted: [...s.accepted, { consumer: d.c, use: { anchor: { party: d.party, view: d.view, query: d.query } },
        time: s.now, upper: d.upper, checkpoint: s.checkpoint, attestation: d.a }] };
    }
    default: throw new Shape('invalid-action');
  }
}

function initial(r) {
  const bad = validateRegistration(r);
  if (bad) throw new Shape(bad);
  return {
    now: 0, kel: [{ said: r.said, madeAt: 0, body: { establishment: { state: r.inception } }, receipts: r.receipts.map(w => [w, 0]) }],
    checkpoint: 0, faultBound: r.faultBound, window: r.window, bond: r.bond, claim: null, stakeHeld: 0,
    freezeBond: r.freezeBond, bondHeld: true, payouts: [], suspended: false, settled: null, reposts: [], slashed: [],
    willing: r.willing, witnessesPublic: r.witnessesPublic, publicity: [[0, r.witnessesPublic]], served: 1,
    seen: r.receipts.map(w => [w, 1]), leaked: [], compromised: [], replies: [], tokens: [], accepted: [],
  };
}
// the two states the Lean's driver seeds because no accepted step builds them (LEAN-CLARITY.md, section 3), each named exactly
const establishmentsOf = s => s.kel.map(keyStateOf).filter(Boolean);
const SEEDED_BASES = {
  '(seeded, unreachable) a log with no establishment event': s => establishmentsOf(s).length === 0,
  '(seeded, unreachable) a rotation signed by other keys than the committed next': s => { const es = establishmentsOf(s); return es.length >= 2 && es.at(-1).key !== es.at(-2).next; } };
const REGISTRATION_SCHEMA = { obj: { said: 'nat', inception: KEYSTATE, receipts: { list: 'nat' }, faultBound: 'nat', window: 'nat',
  bond: 'nat', freezeBond: 'nat', willing: 'bool', witnessesPublic: 'bool' } };
const validateRegistration = r => { const e = check(REGISTRATION_SCHEMA, r, ''); return e ? (e.kind === 'nat' ? 'invalid-nat/' + e.path : 'invalid-state/' + e.path) : null; };
const registered = r => validateRegistration(r) === null && enrolled(r.inception, r.receipts, r.window, r.bond, r.freezeBond);
// a registration the machine admits (`Reach.initial`), or a refusal naming why not
function register(r) {
  const bad = validateRegistration(r);
  if (bad) return { ok: false, reason: bad };
  if (!enrolled(r.inception, r.receipts, r.window, r.bond, r.freezeBond)) return { ok: false, reason: 'not-enrolled' };
  return { ok: true, state: initial(r) };
}
// `replay`: the actions from a state, stopping at the first refusal
function replay(s, actions) {
  const bad = validateState(s);
  if (bad) return { ok: false, reason: bad, at: -1, state: s };
  if (!Array.isArray(actions)) return { ok: false, reason: 'invalid-action', at: -1, state: s };
  let cur = s;
  for (let i = 0; i < actions.length; i++) {
    const r = step(cur, actions[i]);
    if (!r.ok) return { ok: false, reason: r.reason, at: i, state: cur };
    cur = r.state;
  }
  return { ok: true, state: cur };
}
/* @@CORE:model:END@@ */

/* @@CORE:session@@ */
// A session is a registration and the moves tried from it, accepted or refused; the states and the steps derive from them.
// Sessions are immutable: every operation returns a new one, so a page can keep a tree of them and rewind.
function newSession(reg) {
  const r = register(reg);
  if (!r.ok) throw new Error('registration refused: ' + r.reason);
  return { reg, states: [r.state], steps: [] };
}
const sessionState = s => s.states[s.states.length - 1];
// a move outside the exact domain is not a move of the machine: the session keeps no record of it and `outside` names why
function attempt(sess, action) {
  const b = sessionState(sess), r = step(b, action), after = r.ok ? r.state : b;
  if (!r.ok && outsideDomain(r.reason)) return { session: sess, record: null, outside: r.reason };
  const st = { b, a: action, r, s: after };
  const next = { reg: sess.reg, states: [...sess.states, after], steps: [...sess.steps, st] };
  return { session: next, record: { action, ok: r.ok, reason: r.ok ? null : r.reason, before: b, after, index: sess.steps.length } };
}
// the theorem rows at one step of a session
const rowsAt = (sess, i, deep) => theoremReport({ ...sess.steps[i], run: { states: sess.states, steps: sess.steps }, i, deep: !!deep });
/* @@CORE:session:END@@ */

/* @@CORE:words@@ */
/* ---- vocabulary: the cast, the moves, the refusals in plain words ------- */
// The cast are stakeholders, not permissions: each is "anyone" with something held and something wanted.
const CAST = {
  controller: { name: 'Alice', role: 'the controller', holds: 'the identifier\'s current signing key and its own witnesses',
    wants: 'to keep control of her identifier and, for her own use, to attest the checkpoint is right' },
  hunter: { name: 'Hal', role: 'a hunter', holds: 'a connection to the witnesses, while they answer outsiders',
    wants: 'to advance a stale checkpoint, or to claim or refute a suspension, and be paid for it' },
  attacker: { name: 'Mallory', role: 'the attacker', holds: 'keys the controller rotated away from, and perhaps witness keys',
    wants: 'a consumer to accept what the retired keys signed' },
};
const partyName = p => CAST[p].name;
// who makes this move: the clock, the controller's own log, the witnesses, the attacker, or the party named in the action
function actorOf(a) {
  const [k, d] = ctorOf(a);
  if (k === 'tick') return 'clock';
  if (['rotate', 'interact', 'serve', 'setPublic'].includes(k)) return 'controller';
  if (k === 'receipt') return 'witnesses';
  if (['leak', 'compromise', 'forge'].includes(k)) return 'attacker';
  return d.party;
}
const ACTOR_NAME = { clock: 'time', witnesses: 'the witnesses', controller: 'Alice', hunter: 'Hal', attacker: 'Mallory' };
const list = xs => (xs.length ? xs.join(', ') : 'none');
const consumerName = c => (c.requirement === null ? 'a consumer that requires no freshness'
  : 'a consumer requiring ' + c.requirement.minCount + ' witnesses at most ' + c.requirement.maxAge + ' old' + (c.comparison === 'latestEvent' ? ', comparing the latest event' : ''));
const sealName = s => { const [k, d] = ctorOf(s); return k === 'delegate' ? 'approves delegate ' + d.child : k === 'issue' ? 'issues credential ' + d.credential : 'revokes credential ' + d.credential; };
const queryName = q => { const [k, d] = ctorOf(q); return k === 'delegated' ? 'delegate ' + d.child + ' is approved' : 'credential ' + d.credential + ' is valid'; };
// the label under a tree node: what they did, not only who. `s` is the state the move is made from: a rotation installs the key the
// previous event committed (the state's latest establishment `next`) and commits the action's `next` for the one after.
function describeAction(a, s) {
  const [k, d] = ctorOf(a);
  switch (k) {
    case 'tick': return 'time +' + d.by_;
    case 'rotate': {
      const l = s ? latestEstablishment(s.kel) : null;
      return (l ? 'rotate: key ' + l[1].next + ' takes over' : 'rotate: the committed next key takes over') + ', committing key ' + d.next
        + ' as the next; witnesses ' + list(d.witnesses) + ', threshold ' + d.threshold + ', receipted by ' + list(d.receipts);
    }
    case 'interact': return 'anchor ' + (d.seals.length ? d.seals.map(sealName).join(' and ') : 'nothing') + ', receipted by ' + list(d.receipts);
    case 'receipt': return 'witnesses ' + list(d.ws) + ' receipt event ' + d.i + ' late';
    case 'serve': return 'serve the first ' + d.upTo + ' events to outsiders';
    case 'setPublic': return d.pub ? 'witnesses become public' : 'witnesses become private';
    case 'leak': return 'key ' + d.key + ' leaks';
    case 'compromise': return 'witness ' + d.w + '\'s key is taken';
    case 'query': return 'ask witness ' + d.w + ' for its key state';
    case 'forge': return 'forge witness ' + d.w + '\'s reply dated ' + d.dt + ': log up to event ' + d.facts.s + ', keys ' + d.facts.k + '/' + d.facts.n;
    case 'advance': return 'advance the checkpoint to event ' + d.to;
    case 'suspend': return 'claim a suspension on rotation ' + d.rotation;
    case 'refute': return 'refute the claim on rotation ' + d.rotation;
    case 'settle': return 'settle the unrefuted claim';
    case 'lift': return 'lift the suspension';
    case 'mint': return 'mint an attestation from ' + d.replies.length + ' repl' + (d.replies.length === 1 ? 'y' : 'ies') + ' (valid until ' + d.upper + ')';
    case 'burn': return 'burn the attestation dated ' + d.a.attestedAt;
    case 'spend': return 'spend with key ' + d.signer + ' for ' + consumerName(d.c) + (d.a ? ', presenting an attestation dated ' + d.a.attestedAt : '');
    case 'consume': return 'show the log up to event ' + d.view + ': ' + queryName(d.query) + ', to ' + consumerName(d.c) + (d.a ? ', presenting an attestation dated ' + d.a.attestedAt : '');
    default: return 'unknown move';
  }
}
// What a move needs, as the guards of its branch of `step` in Machine.lean say it. ACTION_GUARDS lists, per action, the guards of its
// branch that bear on a label (the scenario gate reads the same list from Machine.lean, branch by branch, and requires the two to be
// equal); the tag and the words of a move are made from that list and from nothing else, one reading per guard.
const LABEL_MARKERS = ['obtains', 'canSign', 'fresh s', 'tokens.contains', 'replies.contains', 'privateWitnesses', 'keyNotInLog', 'witnessNotCompromised', 'acts s', 'servedBeyondLog', 'eventNotInLog'];
const ACTION_GUARDS = { tick: [], rotate: [], interact: [], receipt: ['eventNotInLog'], serve: ['servedBeyondLog'], setPublic: [], leak: ['keyNotInLog'], compromise: [], query: ['privateWitnesses', 'acts s'],
  forge: ['witnessNotCompromised'], advance: ['obtains', 'acts s'], suspend: ['obtains', 'acts s'], refute: ['obtains', 'acts s'], settle: ['acts s'], lift: ['obtains', 'acts s'], mint: ['replies.contains', 'acts s'],
  burn: ['tokens.contains', 'acts s'], spend: ['canSign', 'fresh s'], consume: ['obtains', 'fresh s', 'acts s'] };
const GUARD_READING = {
  obtains: 'the log up to the event, which this party can obtain (the willing controller; anyone while the witnesses are public; otherwise only what was served)',
  canSign: 'a signature by a key the party can sign with',
  'tokens.contains': 'an attestation token the party holds',
  'replies.contains': 'witness replies the party holds',
  privateWitnesses: 'a witness endpoint that answers outsiders (the witnesses must be public)',
  keyNotInLog: 'a key that appears in the log',
  witnessNotCompromised: 'a witness key the attacker has already taken',
  servedBeyondLog: 'a number of events no larger than the log',
  eventNotInLog: 'an event of the log',
  'acts s': 'a controller must be willing',
  'fresh s': 'an attestation minted for the checkpoint' };
const OWN_WORDS = { tick: 'nothing: the clock moves', rotate: 'the controller\'s own act: its next establishment event', interact: 'the controller\'s own act: an interaction event', setPublic: 'the controller\'s own act',
  compromise: 'the attacker\'s own act: it takes a witness key; nothing else is required', leak: 'the attacker\'s own act, on', forge: 'the attacker\'s own act, with', receipt: 'a witness\'s late receipt for', serve: 'the controller\'s own act, for', settle: 'nothing beyond the claim\'s window having passed' };
const CONTROLLER_QUERY = 'its own witnesses answer the willing controller, public or not';
function needsTag(a) {
  const [k, d] = ctorOf(a), g = ACTION_GUARDS[k] || [];
  if (g.includes('canSign')) return 'keys';
  if (g.includes('obtains')) return 'log';
  if (g.includes('privateWitnesses')) return d.party === 'controller' ? 'own' : 'public';
  if (g.includes('tokens.contains') || g.includes('replies.contains')) return 'held';
  return k === 'settle' ? 'open' : 'own';
}
function presents(a) {
  const [k, d] = ctorOf(a), g = ACTION_GUARDS[k] || [];
  const need = g.filter(x => x !== 'acts s' && !(x === 'fresh s' && !(d.c && d.c.requirement !== null && d.c.requirement !== undefined)) && !(x === 'privateWitnesses' && d.party === 'controller')).map(x => GUARD_READING[x]);
  let text;
  if (k === 'query' && d.party === 'controller') text = CONTROLLER_QUERY;
  else if (k in OWN_WORDS) text = need.length ? OWN_WORDS[k] + ' ' + need.join('; ') : OWN_WORDS[k];
  else text = need.join('; ') || 'nothing more';
  if ((k === 'spend' || k === 'consume') && !(d.c && d.c.requirement !== null && d.c.requirement !== undefined)) text += '; the consumer requires no freshness, so no attestation is needed';
  if (g.includes('acts s')) text += '; a controller must be willing';
  return text;
}
const REFUSAL_WORDS = {
  unwillingController: 'the controller does not act for Cardano: it never signs, queries or submits here',
  saidReused: 'an event with that digest is already in the log',
  notPreRotated: 'the log has no establishment event to rotate from',
  unlistedReceipt: 'a receipt comes from a witness the roster that accepts the event does not list',
  duplicateReceipt: 'the same witness receipts twice',
  underReceipted: 'fewer receipts than the new roster\'s threshold',
  servedBeyondLog: 'the agent cannot serve events the log does not have',
  keyNotInLog: 'that key never signed for the identifier',
  witnessHasNoLog: 'that witness has receipted nothing, so it has no key state to report',
  privateWitnesses: 'the witnesses are private: they answer only the controller',
  witnessNotCompromised: 'the attacker does not hold that witness\'s key',
  notLaterEstablishment: 'the target is not an establishment event later than the checkpoint',
  notJointlyConfirmed: 'the rotation lacks the outgoing roster\'s quorum of receipts',
  suspendedCheckpoint: 'the checkpoint is suspended: every consumer refuses it until the quorum receipts lift it',
  notFollowingRotation: 'that is not the first establishment event after the checkpoint',
  notCommittedKeys: 'the rotation is not signed by the keys the checkpoint committed as next',
  claimOpen: 'a suspension claim is already open',
  keysRetired: 'a suspension claim is open: the checkpoint\'s keys are refused from the moment it was shown',
  notSuspended: 'the checkpoint is not suspended',
  noClaim: 'no suspension claim is open',
  notClaimedRotation: 'that is not the rotation the claim names',
  eventNotInLog: 'the log has no such event',
  windowOpen: 'the claim\'s window has not elapsed',
  withheld: 'the party cannot obtain that part of the log: the witnesses are private and the agent has not served it',
  expiredValidity: 'the transaction\'s upper validity bound is already past',
  noReplies: 'a mint needs at least one reply',
  replyNotHeld: 'the minter does not hold one of the replies it lists',
  duplicateWitness: 'two replies come from the same witness',
  unlistedWitness: 'a reply comes from a witness the checkpoint\'s key state does not list',
  disagreeingReplies: 'the replies report different facts',
  notCheckpointState: 'the facts do not match the checkpoint\'s state: its establishment event, keys, roster and threshold',
  futureDated: 'a reply is dated after the transaction\'s upper bound',
  noToken: 'the party holds no such attestation',
  cannotSign: 'that party cannot sign with that key',
  notCheckpointKey: 'that is not the checkpoint\'s current key',
  noAttestation: 'the consumer requires freshness and no attestation was presented',
  notMinted: 'the presented attestation is not a token on chain',
  notLatestEvent: 'the attestation names an older latest event than the log shown',
  tooFewWitnesses: 'the attestation counts fewer witnesses than the consumer requires',
  tooOld: 'the attestation is older than the consumer\'s maximum age at the transaction\'s upper bound',
  beyondLog: 'the log has no such event',
  beforeCheckpoint: 'the view lies before the checkpoint',
  signedByLaterKeys: 'an establishment event after the checkpoint lies in the view: the checkpoint cannot read content signed by later keys',
  notAnchored: 'the log up to that event does not anchor that content',
  'invalid-nat': 'a number outside the exact domain of this simulator (0 to 2^53 - 1)',
  'invalid-state': 'the state is not a value of the machine\'s type',
  'invalid-action': 'the move is not one of the machine\'s actions',
};
const explain = r => { const base = String(r).split('/')[0]; return REFUSAL_WORDS[base] || String(r); };
/* @@CORE:words:END@@ */

/* @@CORE:theorems@@ */
/* ---- the consumers the stories name (Scenarios.lean) -------------------- */
const lenient = { id: 1, requirement: null, comparison: 'latestEvent' };
const strict = { id: 2, requirement: { minCount: 2, maxAge: 3 }, comparison: 'establishment' };
const patient = { id: 3, requirement: { minCount: 2, maxAge: 10 }, comparison: 'establishment' };
const anchorLatest = { id: 4, requirement: { minCount: 2, maxAge: 5 }, comparison: 'latestEvent' };
const anchorEstablishment = { id: 5, requirement: { minCount: 2, maxAge: 5 }, comparison: 'establishment' };
const fourWitnesses = { id: 6, requirement: { minCount: 4, maxAge: 10 }, comparison: 'establishment' };
const fiveWitnesses = { id: 7, requirement: { minCount: 5, maxAge: 10 }, comparison: 'establishment' };
// beyond Scenarios.lean: a consumer whose window outlasts the stories' clocks
const generous = { id: 8, requirement: { minCount: 2, maxAge: 100 }, comparison: 'establishment' };
const CONSUMERS = [lenient, strict, patient, anchorLatest, anchorEstablishment, fourWitnesses, fiveWitnesses, generous];
const CONSUMER_WORDS = { 1: 'requires no freshness', 2: '2 witnesses, at most 3 old', 3: '2 witnesses, at most 10 old',
  4: '2 witnesses, at most 5 old, compares the latest event', 5: '2 witnesses, at most 5 old, compares the establishment event only',
  6: '4 witnesses, at most 10 old', 7: '5 witnesses, at most 10 old', 8: '2 witnesses, at most 100 old' };

/* ---- helpers shared by the rows ---------------------------------------- */
const Acts = (s, p) => p !== 'controller' || s.willing;
// Every hypothetical move a row makes goes through hstep. Where the move is the very one the step recorded, from the very state
// it was made from, the recorded result is the answer and nothing is executed again: a row judges what the record says (a record
// whose post-state is wrong must turn its row red), and only a move nobody recorded is run on the machine.
const RECORDS = new WeakMap();
let CURRENT = null;
function hstep(s, a) {
  const ctx = CURRENT;
  if (ctx && ctx.run) {
    let ca = RECORDS.get(ctx.run.steps);
    if (!ca || ca.length !== ctx.run.steps.length) { ca = ctx.run.steps.map(x => canon(x.a)); RECORDS.set(ctx.run.steps, ca); }
    const key = canon(a);
    for (let j = Math.min(ctx.i, ctx.run.steps.length - 1); j >= 0; j--) if (ca[j] === key && eq(ctx.run.steps[j].b, s)) return ctx.run.steps[j].r;
  }
  return step(s, a);
}
const refusedAt = (s, a) => !hstep(s, a).ok;
const acceptsAt = (s, a) => hstep(s, a).ok;
const NA = { x: false, h: true };
const keysIn = s => eraseDups([...s.kel.flatMap(e => { const k = keyStateOf(e); return k ? [k.key, k.next] : []; }), 99]);
const witnessesIn = s => eraseDups([...s.kel.flatMap(e => [...((keyStateOf(e) || { witnesses: [] }).witnesses), ...receiptors(e)]), 99]);
const attsIn = s => s.tokens.map(t => t.attestation);
// the attestations a battery presents: none, every token's, and one naming a later establishment event
const attBattery = s => [null, ...attsIn(s), { s: 0, d: 0, ee: s.checkpoint + 1, k: 0, n: 0, attestedAt: s.now, count: 9 },
  ...attsIn(s).map(a => ({ ...a, ee: a.ee + 1 }))];
function spendBattery(s, consumers) {
  const out = [];
  for (const c of consumers) for (const p of PARTIES) for (const k of keysIn(s).slice(0, 4)) for (const u of [s.now + 1, s.now + 40]) for (const a of attBattery(s))
    out.push({ spend: { c, party: p, signer: k, upper: u, a } });
  return out;
}
function consumeBattery(s, consumers) {
  const out = [];
  const qs = [{ valid: { credential: 7 } }, { delegated: { child: 9 } }];
  for (const c of consumers) for (const p of PARTIES) for (let v = 0; v < Math.min(s.kel.length + 1, 6); v++) for (const q of qs) for (const u of [s.now + 1, s.now + 40]) for (const a of attBattery(s))
    out.push({ consume: { c, party: p, view: v, query: q, upper: u, a } });
  return out;
}
const reassign = (s, p) => ({ ...s, tokens: s.tokens.map(t => ({ ...t, holder: p })) });
const slashOfState = (p, s) => slashOf(p, s.claim);

/* ---- the theorem rows: one per declaration of Goals.lean ---------------- */
// A row is evaluated at one step of a run: ctx = { b: state before, a: action, r: result {ok, state|reason}, s: state after
// (the state before when the step is refused), run: {states, steps}, i: step index, deep: batteries and witnesses }.
// It returns { x: the antecedent held non-vacuously, h: the consequent holds, n: a note }.
const TH = [];
const T = (name, kind, rulings, row, witness) => TH.push({ name, kind, rulings, row, witness: witness || null });
const kindOfA = a => ctorOf(a)[0];
const withKind = (kind, f) => c => (kindOfA(c.a) === kind ? f(c, ctorOf(c.a)[1]) : NA);

// ---- 1. the evidence
function honestReply(s, rep) {
  const w = rep.witness;
  for (let n = 1; n <= s.kel.length; n++) {
    const f = factsOf(s.kel.slice(0, n));
    if (!f || !eq(f, rep.facts)) continue;
    if (!s.kel[n - 1].receipts.some(([x, t]) => x === w && t < rep.dt)) continue;
    if (s.kel.some((ev, i) => ev.receipts.some(([x, t]) => x === w && t < rep.dt) && !(i < n))) continue;
    if (rep.dt <= s.now) return true;
  }
  return false;
}
T('held_reply_honest_or_forged', 'invariant', 'R3, R10', c => {
  if (!c.s.replies.length) return NA;
  const bad = c.s.replies.filter(h => !(honestReply(c.s, h.reply) || c.s.compromised.includes(h.reply.witness)));
  return { x: c.s.replies.length > c.b.replies.length, h: !bad.length, n: bad.length ? 'a reply neither honest nor from a compromised witness' : '' };
});
function mintedBacked(s, t) {
  const a = t.attestation, ks = stateAt(s.kel, a.ee);
  if (!ks || ks.key !== a.k || ks.next !== a.n) return false;
  const cands = s.replies.filter(h => h.holder === t.holder && ks.witnesses.includes(h.reply.witness) && h.reply.facts.s === a.s && h.reply.facts.d === a.d &&
    h.reply.facts.ee === a.ee && h.reply.facts.k === a.k && h.reply.facts.n === a.n && eq(h.reply.facts.b, ks.witnesses) && h.reply.facts.bt === ks.threshold &&
    a.attestedAt <= h.reply.dt).map(h => h.reply);
  const ws = eraseDups(cands.map(r => r.witness));
  return 0 < a.count && a.count <= ws.length && cands.some(r => r.dt === a.attestedAt);
}
T('minted_attestation_witnessed', 'invariant', 'R3, R9', c => {
  if (!c.s.tokens.length) return NA;
  const bad = c.s.tokens.filter(t => !mintedBacked(c.s, t));
  return { x: c.s.tokens.length > c.b.tokens.length, h: !bad.length };
});
T('mint_dates_bounded', 'step', 'R3', withKind('mint', (c, d) => {
  if (!c.r.ok) return NA;
  const s = c.b, s2 = c.s, t = s2.tokens[s2.tokens.length - 1];
  const h = s.now + 1 <= d.upper && eq(s2, { ...s, now: s.now + 1, tokens: [...s.tokens, t] }) && t.holder === d.party &&
    t.attestation.count === d.replies.length && d.replies.every(r => r.dt <= d.upper && t.attestation.attestedAt <= r.dt) &&
    d.replies.some(r => r.dt === t.attestation.attestedAt);
  return { x: true, h };
}));

// ---- 2. consuming as keys
const lo = (acc, r) => monus(acc.upper, r.maxAge);
// the times tau in [lo, hi] at which the log can differ: lo and every event instant in (lo, hi]
const instants = (s, lo_, hi) => eraseDups([lo_, ...s.kel.map(e => e.madeAt).filter(m => m > lo_ && m <= hi)]).filter(t => t <= hi);
T('fresh_spend_signer_was_current', 'invariant', 'R1, R2, R5.1, R10, R11, XIV', c => {
  let x = false, h = true;
  const fresh_ = c.s.accepted.slice(c.b.accepted.length);
  for (const acc of c.s.accepted) {
    const [uk, ud] = ctorOf(acc.use), r = acc.consumer.requirement;
    if (uk !== 'keys' || !r) continue;
    const listed = listedAt(c.s, acc.checkpoint);
    if (!(monus(listed.length, outgoingQuorum(c.s.faultBound, listed.length)) + compromisedListed(c.s, acc.checkpoint) < r.minCount)) continue;
    if (fresh_.includes(acc)) x = true;
    const l = lo(acc, r);
    const cur = instants(c.s, l, acc.time).some(t => keyAt(c.s.kel, t) === ud.signer);
    const i = nextEstablishment(c.s.kel, acc.checkpoint);
    const sus = i !== null && c.s.kel[i].madeAt <= l && !jointBy(c.s.kel, c.s.faultBound, i, l);
    if (!(cur || sus)) h = false;
  }
  return { x, h };
});
T('joint_rotation_lag_bounded', 'invariant', 'R10, R11, XIV', c => {
  let x = false, h = true;
  const times = eraseDups([0, c.s.now + 3, ...c.s.kel.flatMap(e => [e.madeAt, ...e.receipts.map(r => r[1])])]);
  c.s.kel.forEach((e, cp) => {
    if (!keyStateOf(e)) return;
    const i = nextEstablishment(c.s.kel, cp);
    if (i === null) return;
    for (const t of times) {
      if (!jointBy(c.s.kel, c.s.faultBound, i, t)) continue;
      x = true;
      const listed = listedAt(c.s, cp);
      if (!(behindBy(c.s, cp, i, t) <= monus(listed.length, outgoingQuorum(c.s.faultBound, listed.length)))) h = false;
    }
  });
  return { x, h };
});
const sameConsumer = (a, b) => eq(a, b);
function laggingWitness(s) {
  for (const acc of s.accepted) {
    const [uk, ud] = ctorOf(acc.use);
    if (uk !== 'keys' || ud.party !== 'attacker' || !sameConsumer(acc.consumer, fourWitnesses) || !acc.attestation) continue;
    const k = ud.signer, a = acc.attestation, i = nextEstablishment(s.kel, acc.checkpoint);
    if (keyAt(s.kel, acc.time) === k || compromisedListed(s, acc.checkpoint) !== 0 || i === null) continue;
    const ks = stateAt(s.kel, i), ks0 = stateAt(s.kel, acc.checkpoint);
    if (!(s.kel[i].madeAt < a.attestedAt && behind(s, acc.checkpoint, i) === 4 && ks && ks0 && eq(ks.witnesses, ks0.witnesses) &&
      ks0.witnesses.length === 12 && ks0.threshold === 8 && ks.threshold === 8)) continue;
    const r = hstep(s, { spend: { c: fiveWitnesses, party: 'attacker', signer: k, upper: acc.upper, a } });
    if (!r.ok && r.reason === 'tooFewWitnesses') return true;
  }
  return false;
}
T('lagging_witnesses_satisfy_a_low_minimum', 'existential', 'R10', c => (c.deep ? { x: laggingWitness(c.s), h: true } : NA), ['four-lagging-witnesses']);
function replacedRoster(s) {
  for (const acc of s.accepted) {
    const [uk, ud] = ctorOf(acc.use), r = acc.consumer.requirement;
    if (uk !== 'keys' || ud.party !== 'attacker' || !r) continue;
    const listed = listedAt(s, acc.checkpoint), i = nextEstablishment(s.kel, acc.checkpoint);
    if (r.minCount !== listed.length || keyAt(s.kel, acc.time) === ud.signer || compromisedListed(s, acc.checkpoint) !== 0 || i === null) continue;
    const ks = stateAt(s.kel, i);
    if (ks && listed.every(w => !ks.witnesses.includes(w)) && behind(s, acc.checkpoint, i) === listed.length && !jointAt(s.kel, s.faultBound, i)) return true;
  }
  return false;
}
T('replaced_roster_satisfies_any_minimum', 'existential', 'R10, R11', c => (c.deep ? { x: replacedRoster(c.s), h: true } : NA), ['rotation-replaces-the-roster']);
function leakedWithoutFreshness(s) {
  if (s.willing) return false;
  for (const acc of s.accepted) {
    const [uk, ud] = ctorOf(acc.use);
    if (acc.consumer.requirement !== null || uk !== 'keys' || ud.party !== 'attacker' || keyAt(s.kel, acc.time) === ud.signer) continue;
    if (attBattery(s).every(a => refusedAt(s, { spend: { c: strict, party: 'attacker', signer: ud.signer, upper: acc.upper, a } }))) return true;
  }
  return false;
}
T('leaked_key_spends_without_freshness', 'existential', 'R1, R2', c => (c.deep ? { x: leakedWithoutFreshness(c.s), h: true } : NA), ['leaked-old-key-stale-checkpoint']);
T('unwilling_controller_never_spends', 'invariant', 'R6', c => {
  if (c.s.willing) return NA;
  const keys = c.s.accepted.filter(acc => kindOfUse(acc.use) === 'keys');
  const bad = keys.filter(acc => { const d = ctorOf(acc.use)[1]; return !(d.party === 'attacker' && c.s.leaked.includes(d.signer)); });
  return { x: keys.length > c.b.accepted.filter(acc => kindOfUse(acc.use) === 'keys').length, h: !bad.length };
});
const kindOfUse = u => ctorOf(u)[0];

// ---- 3. one attestation, many consumers
function twoAges(s) {
  for (const t of s.tokens) for (const c1 of CONSUMERS) for (const c2 of CONSUMERS) {
    if (!c1.requirement || !c2.requirement || c1.requirement.minCount !== c2.requirement.minCount || c1.requirement.maxAge === c2.requirement.maxAge) continue;
    for (const p of PARTIES) for (const k of keysIn(s).slice(0, 3)) for (const u of eraseDups([s.now + 1, t.attestation.attestedAt + c1.requirement.maxAge, t.attestation.attestedAt + c2.requirement.maxAge])) {
      if (acceptsAt(s, { spend: { c: c1, party: p, signer: k, upper: u, a: t.attestation } })) {
        const r = hstep(s, { spend: { c: c2, party: p, signer: k, upper: u, a: t.attestation } });
        if (!r.ok && r.reason === 'tooOld') return true;
      }
    }
  }
  return false;
}
T('one_attestation_two_maximum_ages', 'existential', 'R3', c => {
  if (!c.deep) return NA;
  return { x: c.run.states.slice(0, c.i + 2).some(twoAges), h: true };
}, ['one-attestation-two-maximum-ages']);
const keepsAll = (b, s2) => eq(s2.tokens, b.tokens) && eq(s2.kel, b.kel) && s2.checkpoint === b.checkpoint && s2.now === b.now + 1;
T('spend_keeps_tokens', 'step', 'R3', withKind('spend', c => (c.r.ok ? { x: true, h: keepsAll(c.b, c.s) } : NA)));
T('consume_keeps_tokens', 'step', 'R3', withKind('consume', c => (c.r.ok ? { x: true, h: keepsAll(c.b, c.s) } : NA)));
const holderVariants = s => [reassign(s, 'controller'), reassign(s, 'hunter'), reassign(s, 'attacker')];
T('spend_ignores_holder', 'universal', 'R3', withKind('spend', c => {
  if (!c.b.tokens.length) return NA;
  return { x: true, h: holderVariants(c.b).every(v => hstep(v, c.a).ok === c.r.ok) };
}));
T('consume_ignores_holder', 'universal', 'R3', withKind('consume', c => {
  if (!c.b.tokens.length) return NA;
  return { x: true, h: holderVariants(c.b).every(v => hstep(v, c.a).ok === c.r.ok) };
}));
T('advance_moves_checkpoint', 'step', 'R3, #718', withKind('advance', (c, d) => {
  if (!c.r.ok) return NA;
  const b = c.b;
  return { x: true, h: b.checkpoint < d.to && eq(c.s, { ...b, now: b.now + 1, checkpoint: d.to, claim: null, stakeHeld: 0, slashed: [...b.slashed, ...slashOf(d.party, b.claim)] }) };
}));
const mismatched = (kind, name) => T(name, 'universal', 'R3', c => {
  const [k, d] = ctorOf(c.a);
  const probe = kind === 'spend'
    ? spendBattery(c.b, [strict, patient]).filter(x => x.spend.a && x.spend.a.ee !== c.b.checkpoint)
    : consumeBattery(c.b, [strict, anchorLatest]).filter(x => x.consume.a && x.consume.a.ee !== c.b.checkpoint);
  const x = k === kind && d.c.requirement !== null && d.a !== null && d.a.ee !== c.b.checkpoint;
  const h = (!x || !c.r.ok) && (c.deep ? probe.every(a => refusedAt(c.b, a)) : true);
  return x || (c.deep && probe.length) ? { x, h } : NA;
});
mismatched('spend', 'mismatched_attestation_refused_by_spend');
mismatched('consume', 'mismatched_attestation_refused_by_consume');
function stopsMatching(run, i) {
  const sts = run.states;
  for (let j = 0; j <= i + 1; j++) for (let m = j; m <= i + 1; m++) {
    const s = sts[j], s2 = sts[m];
    if (!(s.checkpoint < s2.checkpoint)) continue;
    for (const t of s.tokens) {
      if (!has(s2.tokens, t)) continue;
      for (const c of CONSUMERS) {
        if (!c.requirement) continue;
        let accepted = false;
        for (const p of PARTIES) for (const k of keysIn(s).slice(0, 3)) for (const u of [s.now + 1, s.now + 40, t.attestation.attestedAt + c.requirement.maxAge]) {
          if (acceptsAt(s, { spend: { c, party: p, signer: k, upper: u, a: t.attestation } })) accepted = true;
        }
        if (!accepted) continue;
        const all = PARTIES.every(p => keysIn(s2).slice(0, 4).every(k => [s2.now + 1, s2.now + 40].every(u => refusedAt(s2, { spend: { c, party: p, signer: k, upper: u, a: t.attestation } }))));
        if (all) return true;
      }
    }
  }
  return false;
}
T('attestation_stops_matching_after_advance', 'existential', 'R3, R9', c => (c.deep ? { x: stopsMatching(c.run, c.i), h: true } : NA), ['advance-retires-the-attestation']);

// ---- 4. consuming as anchors
const newAnchors = (c, kind) => c.s.accepted.slice(c.b.accepted.length).filter(a => kindOfUse(a.use) === kind);
T('accepted_anchor_holds_on_a_prefix', 'invariant', 'R6', c => {
  const all = c.s.accepted.filter(a => kindOfUse(a.use) === 'anchor');
  if (!all.length) return NA;
  const bad = all.filter(acc => { const d = ctorOf(acc.use)[1]; return !(d.view < c.s.kel.length && acc.checkpoint <= d.view && queryHolds(d.query, c.s.kel.slice(0, d.view + 1))); });
  return { x: newAnchors(c, 'anchor').length > 0, h: !bad.length };
});
const freshAnchorBound = (s, acc, r) => {
  const d = ctorOf(acc.use)[1];
  return behindBy(s, acc.checkpoint, d.view + 1, monus(acc.upper, r.maxAge)) + compromisedListed(s, acc.checkpoint) < r.minCount;
};
T('fresh_anchor_reads_the_log_within_age', 'invariant', 'R5.2, R7, R10', c => {
  let x = false, h = true;
  for (const acc of c.s.accepted) {
    const r = acc.consumer.requirement;
    if (kindOfUse(acc.use) !== 'anchor' || !r || acc.consumer.comparison !== 'latestEvent' || !freshAnchorBound(c.s, acc, r)) continue;
    if (newAnchors(c, 'anchor').includes(acc)) x = true;
    const d = ctorOf(acc.use)[1], l = lo(acc, r);
    if (!instants(c.s, l, acc.time).some(t => eq(c.s.kel.slice(0, d.view + 1), logAsOf(c.s.kel, t)))) h = false;
  }
  return { x, h };
});
T('fresh_anchor_never_misses_an_old_revocation', 'invariant', 'R7', c => {
  let x = false, h = true;
  for (const acc of c.s.accepted) {
    const r = acc.consumer.requirement, [uk, d] = ctorOf(acc.use);
    if (uk !== 'anchor' || !r || acc.consumer.comparison !== 'latestEvent' || ctorOf(d.query)[0] !== 'valid' || !freshAnchorBound(c.s, acc, r)) continue;
    if (newAnchors(c, 'anchor').includes(acc)) x = true;
    const cr = ctorOf(d.query)[1].credential;
    for (const e of c.s.kel) if (has(sealsOf(e), { revoke: { credential: cr } }) && !(acc.upper < e.madeAt + r.maxAge)) h = false;
  }
  return { x, h };
});
function establishmentMisses(s) {
  for (const acc of s.accepted) {
    const r = acc.consumer.requirement, [uk, d] = ctorOf(acc.use);
    if (!r || acc.consumer.comparison !== 'establishment' || uk !== 'anchor' || ctorOf(d.query)[0] !== 'valid') continue;
    const cr = ctorOf(d.query)[1].credential;
    if (freshAnchorBound(s, acc, r) && s.kel.some(e => has(sealsOf(e), { revoke: { credential: cr } }) && e.madeAt + r.maxAge < acc.upper)) return true;
  }
  return false;
}
T('establishment_comparison_misses_a_revocation', 'existential', 'R7', c => (c.deep ? { x: establishmentMisses(c.s), h: true } : NA), ['establishment-only-misses-the-revocation']);
T('stale_checkpoint_starves_a_later_delegation', 'universal', 'R6', c => {
  const s = c.s;
  const children = eraseDups(s.kel.flatMap(e => sealsOf(e).filter(z => ctorOf(z)[0] === 'delegate').map(z => ctorOf(z)[1].child)));
  const starved = children.filter(ch => s.kel.every((e, i) => !has(sealsOf(e), { delegate: { child: ch } }) ||
    range(i + 1).some(j => s.checkpoint < j && stateAt(s.kel, j))));
  if (!starved.length) return NA;
  let h = true;
  for (const ch of starved) {
    const probes = [];
    for (const cs of CONSUMERS) for (const p of PARTIES) for (let v = 0; v < s.kel.length + 1; v++) for (const a of attBattery(s))
      probes.push({ consume: { c: cs, party: p, view: v, query: { delegated: { child: ch } }, upper: s.now + 40, a } });
    if (!probes.every(a => refusedAt(s, a))) h = false;
    if (kindOfA(c.a) === 'consume') { const d = ctorOf(c.a)[1], q = ctorOf(d.query); if (q[0] === 'delegated' && q[1].child === ch && c.r.ok) h = false; }
  }
  return { x: c.deep || kindOfA(c.a) === 'consume', h };
});

// ---- 5. willing and unwilling, public and private
T('public_witnesses_let_a_hunter_advance', 'universal', 'R7, #718, XIV', c => {
  const s = c.b;
  if (!(s.witnessesPublic && !s.suspended)) return NA;
  let x = false, h = true;
  s.kel.forEach((e, to) => {
    if (!(s.checkpoint < to && keyStateOf(e) && jointlyConfirmed(s.kel, s.faultBound, s.checkpoint, to))) return;
    x = true;
    const r = hstep(s, { advance: { party: 'hunter', to } });
    if (kindOfA(c.a) === 'advance' && eq(c.a, { advance: { party: 'hunter', to } }) && !(c.r.ok && eq(c.s, r.state))) h = false;
    if (!(r.ok && eq(r.state, { ...s, now: s.now + 1, checkpoint: to, claim: null, stakeHeld: 0, slashed: [...s.slashed, ...slashOf('hunter', s.claim)] }))) h = false;
  });
  return { x, h };
});
T('public_witnesses_answer_a_hunter', 'universal', 'R7, R10', c => {
  const s = c.b;
  if (!s.witnessesPublic) return NA;
  let x = false, h = true;
  for (const w of witnessesIn(s)) {
    if (!(0 < seenBy(s.seen, w))) continue;
    x = true;
    const f = factsOf(s.kel.slice(0, seenBy(s.seen, w)));
    const r = hstep(s, { query: { party: 'hunter', w } });
    if (kindOfA(c.a) === 'query' && eq(c.a, { query: { party: 'hunter', w } }) && !(c.r.ok && eq(c.s, r.state))) h = false;
    if (!(f && r.ok && eq(r.state, { ...s, now: s.now + 1, replies: [...s.replies, { holder: 'hunter', reply: { witness: w, dt: s.now + 1, facts: f } }] }))) h = false;
  }
  return { x, h };
});
T('private_witnesses_answer_no_third_party', 'universal', 'R7', c => {
  const s = c.b;
  if (s.witnessesPublic) return NA;
  return { x: true, h: !(kindOfA(c.a) === 'query' && ctorOf(c.a)[1].party !== 'controller' && c.r.ok) && ['hunter', 'attacker'].every(p => witnessesIn(s).every(w => refusedAt(s, { query: { party: p, w } }))) };
});
T('unwilling_controller_queries_nothing', 'universal', 'R7', c => {
  const s = c.b;
  if (s.willing) return NA;
  return { x: true, h: !(kindOfA(c.a) === 'query' && ctorOf(c.a)[1].party === 'controller' && c.r.ok) && witnessesIn(s).every(w => refusedAt(s, { query: { party: 'controller', w } })) };
});
T('fresh_acceptance_needs_a_token', 'step', 'R3, R7', c => {
  const [k, d] = ctorOf(c.a);
  if (!(k === 'spend' || k === 'consume') || !c.r.ok || d.c.requirement === null) return NA;
  return { x: true, h: d.a !== null && c.b.tokens.some(t => eq(t.attestation, d.a)) };
});
function dragWitness(s) {
  if (s.willing || s.witnessesPublic) return null;
  for (const acc of s.accepted) {
    const [uk, d] = ctorOf(acc.use);
    if (acc.consumer.requirement !== null || uk !== 'anchor' || ctorOf(d.query)[0] !== 'valid') continue;
    const cr = ctorOf(d.query)[1].credential;
    for (const e of s.kel) {
      if (!has(sealsOf(e), { revoke: { credential: cr } })) continue;
      let allPrivate = true;
      for (const t of eraseDups([e.madeAt, acc.time, ...s.publicity.map(p => p[0]).filter(t => t >= e.madeAt && t <= acc.time)])) if (publicAt(s, t)) allPrivate = false;
      if (allPrivate) return acc.time - e.madeAt;
    }
  }
  return null;
}
T('private_witnesses_drag_without_bound', 'existential', 'R7', c => {
  if (!c.deep) return NA;
  const d = dragWitness(c.s);
  return { x: d !== null, h: true, n: d === null ? '' : 'drag ' + d };
}, ['private-witnesses-unbounded-drag']);
function attestsPrivately(s) {
  if (!s.willing) return null;
  const l = latestEstablishment(s.kel);
  const ws = upToDate(s);
  if (!(l && l[0] === s.checkpoint && ws.length)) return null;
  let cur = s;
  for (const w of ws) { const r = step(cur, { query: { party: 'controller', w } }); if (!r.ok) return { ok: false, why: 'the controller\'s query was refused: ' + r.reason }; cur = r.state; }
  const held = cur.replies.slice(cur.replies.length - ws.length).map(h => h.reply);
  const sm = cur, u = sm.now + 1;
  const r = step(sm, { mint: { party: 'controller', upper: u, replies: held } });
  if (!r.ok) return { ok: false, why: 'the mint was refused: ' + r.reason };
  const att = attestationOf(held[0], held.slice(1));
  const ok = sm.witnessesPublic === s.witnessesPublic && eq(sm.publicity, s.publicity) && sm.checkpoint === s.checkpoint &&
    eq(held.map(x => x.witness), ws) && held.every(x => has(sm.replies, { holder: 'controller', reply: x }) && eq(x.facts, held[0].facts)) &&
    held[0].facts.ee === s.checkpoint && held[0].dt === s.now + 1 && eq(r.state.tokens, [...sm.tokens, { attestation: att, holder: 'controller' }]) &&
    att.count === ws.length && att.attestedAt === s.now + 1;
  return { ok, why: ok ? '' : 'the minted attestation is not the one computed from the list received' };
}
T('willing_controller_attests_privately', 'progress', 'R4', c => {
  const w = attestsPrivately(c.b);
  return w === null ? NA : { x: true, h: w.ok, n: w.why };
});
T('current_roster_has_enough_up_to_date', 'invariant', 'R4, R10', c => {
  const l = latestEstablishment(c.s.kel);
  if (!l) return NA;
  return { x: true, h: l[1].threshold <= upToDate(c.s).length };
});

// ---- 5b. the suspension
const refusedAll = (s, probes) => probes.every(a => refusedAt(s, a));
// a probe battery: all of it when deep, otherwise evenly spaced probes that include the first and the last
const sample = (xs, deep, n = 48) => (deep || xs.length <= n ? xs : xs.filter((_, i) => i === xs.length - 1 || i % Math.ceil(xs.length / n) === 0));
// the step's own recorded verdict is part of every universal claim about its kind of move: a move of that kind in the
// antecedent state must have been refused (or accepted) as the claim says
const observedRefused = (c, kind) => kindOfA(c.a) !== kind || !c.r.ok;
const observedAccepted = (c, kind, pred) => kindOfA(c.a) !== kind || !pred(ctorOf(c.a)[1]) || c.r.ok;
const spendProbes = s => spendBattery(s, [lenient, strict, fourWitnesses]);
const consumeProbes = s => consumeBattery(s, [lenient, anchorLatest]);
T('no_spend_while_suspended', 'universal', 'R11, R16', c => (c.b.suspended ? { x: true, h: observedRefused(c, 'spend') && refusedAll(c.b, sample(spendProbes(c.b), c.deep)) } : NA));
T('no_anchor_while_suspended', 'universal', 'R11, R16', c => (c.b.suspended ? { x: true, h: observedRefused(c, 'consume') && refusedAll(c.b, sample(consumeProbes(c.b), c.deep)) } : NA));
T('no_advance_while_suspended', 'universal', 'R15', c => (c.b.suspended ? { x: true, h: observedRefused(c, 'advance') && PARTIES.every(p => range(c.b.kel.length + 1).every(to => refusedAt(c.b, { advance: { party: p, to } }))) } : NA));
T('suspension_lifted_only_by_quorum_receipts', 'step', 'R15, XIV', c => {
  if (!(c.b.suspended && c.r.ok && !c.s.suspended)) return NA;
  const [k, d] = ctorOf(c.a), i = c.b.settled;
  return { x: true, h: k === 'lift' && i !== null && jointAt(c.b.kel, c.b.faultBound, i) && c.s.checkpoint === i };
});
T('late_receipts_lift_a_suspension', 'existential', 'R15, XIV', c => {
  if (!c.deep) return NA;
  const sts = c.run.states;
  let x = false;
  for (let j = 0; j <= c.i + 1; j++) for (let m = j; m <= c.i + 1; m++) {
    const s = sts[j], s2 = sts[m];
    if (s.suspended && s.settled !== null && !jointAt(s.kel, s.faultBound, s.settled) && !s2.suspended && s2.checkpoint === s.settled) x = true;
  }
  return { x, h: true };
}, ['late-receipts-lift-the-suspension']);
T('stake_held_while_claimed', 'invariant', 'R18', c => ({ x: !!c.s.claim, h: c.s.stakeHeld === (c.s.claim ? c.s.claim.bond : 0) }));
T('settlement_pays_the_freeze_bond', 'step', 'R16, R17, R18', withKind('settle', c => {
  if (!c.r.ok) return NA;
  const b = c.b, cl = b.claim;
  return { x: true, h: !!cl && cl.openedAt + b.window <= b.now + 1 && eq(c.s, { ...b, now: b.now + 1, claim: null, stakeHeld: 0, suspended: true, settled: cl.rotation, bondHeld: false,
    payouts: [...b.payouts, [cl.suspender, b.freezeBond + cl.bond]] }) };
}));
T('settlement_enabled', 'universal', 'R12', c => {
  const b = c.b, cl = b.claim;
  if (!cl || !(cl.openedAt + b.window <= b.now + 1)) return NA;
  return { x: true, h: observedAccepted(c, 'settle', d => Acts(b, d.party)) && PARTIES.filter(p => Acts(b, p)).every(p => acceptsAt(b, { settle: { party: p } })) };
});
T('lifting_follows_the_rotation', 'universal', 'R15, R17', c => {
  const b = c.b, i = b.settled;
  if (!b.suspended || i === null || !jointAt(b.kel, b.faultBound, i)) return NA;
  const ps = PARTIES.filter(p => Acts(b, p) && obtains(b, p, i + 1));
  if (!ps.length) return NA;
  return { x: true, h: observedAccepted(c, 'lift', d => ps.includes(d.party)) && ps.every(p => { const r = hstep(b, { lift: { party: p } });
    return r.ok && eq(r.state, { ...b, now: b.now + 1, checkpoint: i, suspended: false, settled: null, bondHeld: true, reposts: [...b.reposts, [p, b.freezeBond]] }); }) };
});
T('no_spend_while_claimed', 'universal', 'R13', c => (c.b.claim ? { x: true, h: observedRefused(c, 'spend') && refusedAll(c.b, sample(spendProbes(c.b), c.deep)) } : NA));
T('claim_ends_past_the_rotation_or_suspended', 'invariant', 'R13', c => {
  const sts = c.run.states, s2 = c.s;
  let x = false, h = true;
  for (let j = 0; j <= c.i; j++) {
    const cl = sts[j].claim;
    if (!cl) continue;
    x = true;
    if (!(eq(s2.claim, cl) || (s2.suspended && s2.settled === cl.rotation) || cl.rotation <= s2.checkpoint)) h = false;
  }
  return { x, h };
});
T('claim_needs_the_committed_rotation', 'step', 'R11, R12, R18', withKind('suspend', (c, d) => {
  if (!c.r.ok) return NA;
  const b = c.b, i = d.rotation, ks = checkpointState(b), k2 = stateAt(b.kel, i);
  return { x: true, h: nextEstablishment(b.kel, b.checkpoint) === i && !!ks && !!k2 && k2.key === ks.next && obtains(b, d.party, i + 1) &&
    eq(c.s, { ...b, now: b.now + 1, claim: { suspender: d.party, rotation: i, openedAt: b.now + 1, bond: b.bond }, stakeHeld: b.bond }) };
}));
T('open_claim_names_the_committed_rotation', 'invariant', 'R19', c => {
  const cl = c.s.claim;
  if (!cl) return NA;
  const ks = checkpointState(c.s), k2 = stateAt(c.s.kel, cl.rotation);
  return { x: !c.b.claim, h: nextEstablishment(c.s.kel, c.s.checkpoint) === cl.rotation && !!ks && !!k2 && k2.key === ks.next };
});
T('refuted_claim_never_settles', 'invariant', 'R19', c => {
  let x = false, h = true;
  for (let j = 0; j <= c.i; j++) {
    const st = c.run.steps[j];
    if (kindOfA(st.a) !== 'refute' || !st.r.ok) continue;
    x = true;
    if (c.s.settled === ctorOf(st.a)[1].rotation) h = false;
  }
  return { x, h };
});
T('advanced_claim_never_settles', 'invariant', 'R19, A-003', c => {
  let x = false, h = true;
  for (let j = 0; j <= c.i; j++) {
    const st = c.run.steps[j];
    if (kindOfA(st.a) !== 'advance' || !st.r.ok || !st.b.claim) continue;
    x = true;
    if (c.s.settled === st.b.claim.rotation) h = false;
  }
  return { x, h };
});
T('suspension_only_by_settlement', 'step', 'R12', c => {
  if (!(c.r.ok && !c.b.suspended && c.s.suspended)) return NA;
  const cl = c.b.claim;
  return { x: true, h: kindOfA(c.a) === 'settle' && !!cl && cl.openedAt + c.b.window <= c.b.now + 1 && c.s.settled === cl.rotation };
});
function suspendableViaSteps(s) {
  const i = nextEstablishment(s.kel, s.checkpoint);
  if (s.suspended || s.claim || i === null || jointAt(s.kel, s.faultBound, i)) return null;
  const ps = PARTIES.filter(p => Acts(s, p) && obtains(s, p, i + 1));
  if (!ps.length) return null;
  const p = ps[0];
  const acts_ = [{ suspend: { party: p, rotation: i } }, { tick: { by_: s.window } }, { settle: { party: p } }];
  const r = replay(s, acts_);
  return { ok: r.ok && r.state.suspended && r.state.settled === i, why: r.ok ? '' : 'refused ' + r.reason };
}
T('unfollowable_rotation_is_suspendable', 'progress', 'R12', c => { const w = suspendableViaSteps(c.b); return w ? { x: true, h: w.ok, n: w.why } : NA; });
function settlesViaSteps(s) {
  const cl = s.claim;
  if (!cl || jointAt(s.kel, s.faultBound, cl.rotation)) return null;
  const p = PARTIES.find(q => Acts(s, q));
  const r = replay(s, [{ tick: { by_: s.window } }, { settle: { party: p } }]);
  return { ok: r.ok && r.state.suspended && r.state.settled === cl.rotation, why: r.ok ? '' : 'refused ' + r.reason };
}
T('committed_unfollowable_claim_settles', 'progress', 'R12', c => { const w = settlesViaSteps(c.b); return w ? { x: true, h: w.ok, n: w.why } : NA; });
T('unfollowable_claim_stands', 'step', 'R12', c => {
  const cl = c.b.claim;
  if (!cl || jointAt(c.b.kel, c.b.faultBound, cl.rotation) || !c.r.ok) return NA;
  return { x: true, h: eq(c.s.claim, cl) || (c.s.claim === null && c.s.suspended && c.s.settled === cl.rotation) };
});
T('refuter_saves_a_followable_checkpoint', 'universal', 'R12, R15', c => {
  const b = c.b, cl = b.claim;
  if (!cl || !jointAt(b.kel, b.faultBound, cl.rotation)) return NA;
  const ps = PARTIES.filter(p => Acts(b, p) && obtains(b, p, cl.rotation + 1));
  if (!ps.length) return NA;
  return { x: true, h: !b.suspended && ps.every(p => { const r = hstep(b, { refute: { party: p, rotation: cl.rotation } });
    return r.ok && eq(r.state, { ...b, now: b.now + 1, checkpoint: cl.rotation, claim: null, stakeHeld: 0, slashed: [...b.slashed, { suspender: cl.suspender, refuter: p, amount: cl.bond }] }); }) };
});
T('refutation_names_the_claim', 'step', 'R12, R15', withKind('refute', (c, d) => (c.r.ok ? { x: true, h: !!c.b.claim && c.b.claim.rotation === d.rotation } : NA)));
const closing = (c, needDistinct) => {
  const cl = c.b.claim;
  if (!cl || !c.r.ok || c.s.claim !== null || c.s.suspended) return null;
  const [k, d] = ctorOf(c.a);
  const closer = (k === 'refute' && d.rotation === cl.rotation) || k === 'advance';
  if (needDistinct && !(closer && d.party !== cl.suspender)) return null;
  return { cl, k, d, closer };
};
T('refuted_claimant_loses_its_stake', 'step', 'R12, R14', c => {
  const w = closing(c, true);
  if (!w) return NA;
  return { x: true, h: eq(c.s.slashed, [...c.b.slashed, { suspender: w.cl.suspender, refuter: w.d.party, amount: w.cl.bond }]) && eq(c.s.payouts, c.b.payouts) && c.s.stakeHeld === 0 };
});
T('refuted_suspender_loses_the_bond', 'step', 'R12', c => {
  const w = closing(c, false);
  if (!w) return NA;
  return { x: true, h: w.closer && eq(c.s.slashed, [...c.b.slashed, { suspender: w.cl.suspender, refuter: w.d.party, amount: w.cl.bond }]) };
});
T('willing_controller_refutes', 'universal', 'R14, R4', c => {
  const b = c.b, cl = b.claim;
  if (!b.willing || !cl || !jointAt(b.kel, b.faultBound, cl.rotation)) return NA;
  const r = hstep(b, { refute: { party: 'controller', rotation: cl.rotation } });
  return { x: true, h: r.ok && !r.state.suspended && eq(r.state.slashed, [...b.slashed, { suspender: cl.suspender, refuter: 'controller', amount: cl.bond }]) };
});
function endpointDown(s) {
  const cl = s.claim;
  if (s.witnessesPublic || !cl || cl.suspender !== 'attacker' || !jointAt(s.kel, s.faultBound, cl.rotation)) return false;
  const h = hstep(s, { refute: { party: 'hunter', rotation: cl.rotation } }), k = hstep(s, { refute: { party: 'controller', rotation: cl.rotation } });
  return !h.ok && h.reason === 'withheld' && k.ok && eq(k.state.slashed, [...s.slashed, { suspender: 'attacker', refuter: 'controller', amount: cl.bond }]);
}
T('controller_refutes_when_the_endpoint_is_down', 'existential', 'R14', c => (c.deep ? { x: endpointDown(c.b), h: true } : NA),
  ['endpoint-down-no-hunter-refutes', 'endpoint-down-controller-refutes']);
function unfollowableEnds(run, i) {
  const sts = run.states;
  for (let j = 0; j <= i + 1; j++) for (let m = j; m <= i + 1; m++) {
    const s = sts[j], s2 = sts[m], nx = nextEstablishment(s.kel, s.checkpoint);
    if (nx === null || !s2.suspended || s2.settled !== nx) continue;
    const r = hstep(s, { advance: { party: 'hunter', to: nx } });
    if (r.ok || r.reason !== 'notJointlyConfirmed') continue;
    for (const acc of s.accepted) {
      const [uk, ud] = ctorOf(acc.use);
      if (uk === 'keys' && ud.party === 'attacker' && keyAt(s.kel, acc.time) !== ud.signer &&
        attBattery(s2).every(a => refusedAt(s2, { spend: { c: acc.consumer, party: 'attacker', signer: ud.signer, upper: acc.upper, a } }))) return true;
    }
  }
  return false;
}
T('unfollowable_rotation_ends_in_suspension', 'existential', 'R11, R12, XIV', c => (c.deep ? { x: unfollowableEnds(c.run, c.i), h: true } : NA),
  ['rotation-replaces-the-roster-suspended']);
function healthyRefuted(s) {
  const cl = s.claim;
  if (!cl || cl.suspender !== 'attacker' || !jointAt(s.kel, s.faultBound, cl.rotation)) return false;
  const r = hstep(s, { refute: { party: 'hunter', rotation: cl.rotation } });
  return r.ok && !r.state.suspended && eq(r.state.slashed, [...s.slashed, { suspender: 'attacker', refuter: 'hunter', amount: cl.bond }]);
}
T('healthy_claim_refuted_and_slashed', 'existential', 'R12', c => (c.deep ? { x: healthyRefuted(c.b), h: true } : NA), ['healthy-checkpoint-claim-refuted']);
T('followable_checkpoint_suspended_without_a_refuter', 'existential', 'R12', c => {
  if (!c.deep) return NA;
  const sts = c.run.states;
  let x = false;
  for (let j = 0; j <= c.i + 1; j++) for (let m = j; m <= c.i + 1; m++) {
    const cl = sts[j].claim;
    if (cl && jointAt(sts[j].kel, sts[j].faultBound, cl.rotation) && sts[m].suspended && sts[m].settled === cl.rotation) x = true;
  }
  return { x, h: true };
}, ['healthy-checkpoint-suspended-without-a-refuter']);

// ---- 6. inversions: the exact guards and effect of every action
// the statements of Goals.lean spell these helpers out; the rows restate them here, apart from the machine's own, so that a
// changed helper of the machine is seen by the row (a row built from the helper it checks would agree with any change of it)
const specNamesState = (a, cp, ks) => a.ee === cp && a.k === ks.key && a.n === ks.next;
const specNamesLatest = (a, log, view) => a.s === view && view < log.length && log[view].said === a.d;
const specCanSign = (s, p, k) => (p === 'controller' ? s.willing && currentKey(s.kel) === k : p === 'attacker' && s.leaked.includes(k));
const specReceiptRoster = (log, i) => {
  const e = i < log.length ? log[i] : null, nw = e ? keyStateOf(e) : null, l = latestEstablishment(log.slice(0, i));
  if (nw && l) return [...l[1].witnesses, ...nw.witnesses];
  if (nw) return nw.witnesses;
  return l && i < log.length ? l[1].witnesses : [];
};
// freshOf: the consumer's freshness check on its own, as a refusal name or null
function freshOf(s, c, upper, a, latest) { try { fresh(s, c, upper, a, latest); return null; } catch (e) { if (e instanceof Refused) return e.reason; throw e; } }
const latestOf = (s, c, view) => att => (c.comparison === 'establishment' ? true : specNamesLatest(att, s.kel, view));
// the iff of a success theorem: rhs(b, d) is the right-hand side; effect(b, d) the exact post-state
const IFF = (name, kind, rhs, effect) => T(name, 'inversion', '', withKind(kind, (c, d) => {
  const R = rhs(c.b, d);
  return { x: true, h: R === c.r.ok && (!c.r.ok || eq(c.s, effect(c.b, d))) };
}));
// the refusal theorem: each clause is [antecedent(b, d), name]; a firing clause must be the step's refusal
const REF = (name, kind, clauses) => T(name, 'inversion', '', withKind(kind, (c, d) => {
  const fired = clauses.filter(([ant]) => ant(c.b, d));
  if (!fired.length) return { x: false, h: true };
  return { x: true, h: !c.r.ok && fired.every(([, nm]) => (typeof nm === 'function' ? nm(c.b, d) : nm) === c.r.reason) };
}));
const latestOrNull = s => latestEstablishment(s.kel);
const saidUsed = (s, said) => s.kel.some(e => e.said === said);

T('fresh_ok_iff', 'inversion', '', c => {
  const [k, d] = ctorOf(c.a);
  if (k !== 'spend' && k !== 'consume') return NA;
  const s = c.b, lat = k === 'spend' ? (() => true) : latestOf(s, d.c, d.view);
  const got = freshOf(s, d.c, d.upper, d.a, lat) === null;
  const r = d.c.requirement, ks = checkpointState(s);
  const rhs = r === null || (d.a !== null && s.tokens.some(t => eq(t.attestation, d.a)) && !!ks && specNamesState(d.a, s.checkpoint, ks) && lat(d.a) &&
    r.minCount <= d.a.count && d.upper <= d.a.attestedAt + r.maxAge);
  return { x: true, h: got === rhs };
});
T('fresh_refusals', 'inversion', '', c => {
  const [k, d] = ctorOf(c.a);
  if ((k !== 'spend' && k !== 'consume') || d.c.requirement === null) return NA;
  const s = c.b, lat = k === 'spend' ? (() => true) : latestOf(s, d.c, d.view), r = d.c.requirement, a = d.a, ks = checkpointState(s);
  let want = null;
  if (a === null) want = 'noAttestation';
  else if (!s.tokens.some(t => eq(t.attestation, a))) want = 'notMinted';
  else if (!ks) want = 'notCheckpointState';
  else if (!specNamesState(a, s.checkpoint, ks)) want = 'notCheckpointState';
  else if (!lat(a)) want = 'notLatestEvent';
  else if (a.count < r.minCount) want = 'tooFewWitnesses';
  else if (a.attestedAt + r.maxAge < d.upper) want = 'tooOld';
  return { x: true, h: freshOf(s, d.c, d.upper, a, lat) === want };
});
const acceptedRef = (ks, rs) => (rs.every(w => ks.witnesses.includes(w)) ? (nodup(rs) ? (ks.threshold <= rs.length ? null : 'underReceipted') : 'duplicateReceipt') : 'unlistedReceipt');
T('acceptedBy_ok_iff', 'inversion', '', c => {
  const [k, d] = ctorOf(c.a), l = latestOrNull(c.b);
  if (k !== 'interact' || !l) return NA;
  return { x: true, h: (acceptedBy(l[1], d.receipts) === null) === (d.receipts.every(w => l[1].witnesses.includes(w)) && nodup(d.receipts) && l[1].threshold <= d.receipts.length) };
});
T('acceptedBy_refusals', 'inversion', '', c => {
  const [k, d] = ctorOf(c.a), l = latestOrNull(c.b);
  if (k !== 'interact' || !l) return NA;
  return { x: true, h: acceptedBy(l[1], d.receipts) === acceptedRef(l[1], d.receipts) };
});
const rotKs = (b, d) => { const l = latestOrNull(b); return l ? { key: l[1].next, next: d.next, witnesses: d.witnesses, threshold: d.threshold } : null; };
T('rotationAcceptedBy_ok_iff', 'inversion', '', c => {
  const [k, d] = ctorOf(c.a), l = latestOrNull(c.b);
  if (k !== 'rotate' || !l) return NA;
  const nw = rotKs(c.b, d);
  const rhs = d.receipts.every(w => l[1].witnesses.includes(w) || nw.witnesses.includes(w)) && nodup(d.receipts) && nw.threshold <= d.receipts.filter(w => nw.witnesses.includes(w)).length;
  return { x: true, h: (rotationAcceptedBy(l[1], nw, d.receipts) === null) === rhs };
});
T('rotationAcceptedBy_refusals', 'inversion', '', c => {
  const [k, d] = ctorOf(c.a), l = latestOrNull(c.b);
  if (k !== 'rotate' || !l) return NA;
  const nw = rotKs(c.b, d), rs = d.receipts;
  const want = !rs.every(w => l[1].witnesses.includes(w) || nw.witnesses.includes(w)) ? 'unlistedReceipt' : !nodup(rs) ? 'duplicateReceipt'
    : rs.filter(w => nw.witnesses.includes(w)).length < nw.threshold ? 'underReceipted' : null;
  return { x: true, h: rotationAcceptedBy(l[1], nw, rs) === want };
});
IFF('tick_ok_iff', 'tick', () => true, (b, d) => ({ ...b, now: b.now + d.by_ }));
T('tick_never_refused', 'inversion', '', withKind('tick', c => ({ x: true, h: c.r.ok })));
const rotateRhs = (b, d) => { const l = latestOrNull(b); return !!l && !saidUsed(b, d.said) && rotationAcceptedBy(l[1], rotKs(b, d), d.receipts) === null; };
IFF('rotate_ok_iff', 'rotate', rotateRhs, (b, d) => ({ ...b, now: b.now + 1,
  kel: [...b.kel, { said: d.said, madeAt: b.now + 1, body: { establishment: { state: rotKs(b, d) } }, receipts: d.receipts.map(w => [w, b.now + 1]) }],
  seen: receive(b.seen, d.receipts, b.kel.length + 1) }));
REF('rotate_refusals', 'rotate', [
  [b => !latestOrNull(b), 'notPreRotated'],
  [(b, d) => !!latestOrNull(b) && saidUsed(b, d.said), 'saidReused'],
  [(b, d) => !!latestOrNull(b) && !saidUsed(b, d.said) && rotationAcceptedBy(latestOrNull(b)[1], rotKs(b, d), d.receipts) !== null,
    (b, d) => rotationAcceptedBy(latestOrNull(b)[1], rotKs(b, d), d.receipts)]]);
const interactRhs = (b, d) => { const l = latestOrNull(b); return !!l && !saidUsed(b, d.said) && acceptedBy(l[1], d.receipts) === null; };
IFF('interact_ok_iff', 'interact', interactRhs, (b, d) => ({ ...b, now: b.now + 1,
  kel: [...b.kel, { said: d.said, madeAt: b.now + 1, body: { interaction: { seals: d.seals } }, receipts: d.receipts.map(w => [w, b.now + 1]) }],
  seen: receive(b.seen, d.receipts, b.kel.length + 1) }));
REF('interact_refusals', 'interact', [
  [b => !latestOrNull(b), 'notPreRotated'],
  [(b, d) => !!latestOrNull(b) && saidUsed(b, d.said), 'saidReused'],
  [(b, d) => !!latestOrNull(b) && !saidUsed(b, d.said) && acceptedBy(latestOrNull(b)[1], d.receipts) !== null, (b, d) => acceptedBy(latestOrNull(b)[1], d.receipts)]]);
const receiptRhs = (b, d) => d.i < b.kel.length && d.ws.every(w => specReceiptRoster(b.kel, d.i).includes(w)) && nodup(d.ws) && d.ws.every(w => !receiptors(b.kel[d.i]).includes(w));
IFF('receipt_ok_iff', 'receipt', receiptRhs, (b, d) => { const s = { ...b, now: b.now + 1 }, kel = b.kel.slice();
  kel[d.i] = { ...b.kel[d.i], receipts: [...b.kel[d.i].receipts, ...d.ws.map(w => [w, s.now])] };
  return { ...s, kel, seen: receive(b.seen, d.ws, d.i + 1) }; });
REF('receipt_refusals', 'receipt', [
  [(b, d) => !(d.i < b.kel.length), 'eventNotInLog'],
  [(b, d) => d.i < b.kel.length && !d.ws.every(w => specReceiptRoster(b.kel, d.i).includes(w)), 'unlistedReceipt'],
  [(b, d) => d.i < b.kel.length && d.ws.every(w => specReceiptRoster(b.kel, d.i).includes(w)) && (!nodup(d.ws) || d.ws.some(w => receiptors(b.kel[d.i]).includes(w))), 'duplicateReceipt']]);
IFF('serve_ok_iff', 'serve', (b, d) => d.upTo <= b.kel.length, (b, d) => ({ ...b, served: d.upTo }));
REF('serve_refusals', 'serve', [[(b, d) => b.kel.length < d.upTo, 'servedBeyondLog']]);
IFF('setPublic_ok_iff', 'setPublic', () => true, (b, d) => ({ ...b, now: b.now + 1, witnessesPublic: d.pub, publicity: [...b.publicity, [b.now + 1, d.pub]] }));
T('setPublic_never_refused', 'inversion', '', withKind('setPublic', c => ({ x: true, h: c.r.ok })));
IFF('leak_ok_iff', 'leak', (b, d) => b.kel.some(e => { const k = keyStateOf(e); return !!k && k.key === d.key; }), (b, d) => ({ ...b, leaked: [...b.leaked, d.key] }));
REF('leak_refusals', 'leak', [[(b, d) => b.kel.every(e => { const k = keyStateOf(e); return !k || k.key !== d.key; }), 'keyNotInLog']]);
IFF('compromise_ok_iff', 'compromise', () => true, (b, d) => ({ ...b, compromised: [...b.compromised, d.w] }));
T('compromise_never_refused', 'inversion', '', withKind('compromise', c => ({ x: true, h: c.r.ok })));
const queryRhs = (b, d) => Acts(b, d.party) && (d.party === 'controller' || b.witnessesPublic) && factsOf(b.kel.slice(0, seenBy(b.seen, d.w))) !== null;
IFF('query_ok_iff', 'query', queryRhs, (b, d) => ({ ...b, now: b.now + 1, replies: [...b.replies, { holder: d.party, reply: { witness: d.w, dt: b.now + 1, facts: factsOf(b.kel.slice(0, seenBy(b.seen, d.w))) } }] }));
REF('query_refusals', 'query', [
  [(b, d) => !Acts(b, d.party), 'unwillingController'],
  [(b, d) => Acts(b, d.party) && d.party !== 'controller' && !b.witnessesPublic, 'privateWitnesses'],
  [(b, d) => Acts(b, d.party) && (d.party === 'controller' || b.witnessesPublic) && factsOf(b.kel.slice(0, seenBy(b.seen, d.w))) === null, 'witnessHasNoLog']]);
IFF('forge_ok_iff', 'forge', (b, d) => b.compromised.includes(d.w), (b, d) => ({ ...b, replies: [...b.replies, { holder: 'attacker', reply: { witness: d.w, dt: d.dt, facts: d.facts } }] }));
REF('forge_refusals', 'forge', [[(b, d) => !b.compromised.includes(d.w), 'witnessNotCompromised']]);
const advanceRhs = (b, d) => Acts(b, d.party) && !b.suspended && b.checkpoint < d.to && !!stateAt(b.kel, d.to) && jointlyConfirmed(b.kel, b.faultBound, b.checkpoint, d.to) && obtains(b, d.party, d.to + 1);
IFF('advance_ok_iff', 'advance', advanceRhs, (b, d) => ({ ...b, now: b.now + 1, checkpoint: d.to, claim: null, stakeHeld: 0, slashed: [...b.slashed, ...slashOf(d.party, b.claim)] }));
const advLater = (b, d) => b.checkpoint < d.to && !!stateAt(b.kel, d.to);
REF('advance_refusals', 'advance', [
  [(b, d) => !Acts(b, d.party), 'unwillingController'],
  [(b, d) => Acts(b, d.party) && b.suspended, 'suspendedCheckpoint'],
  [(b, d) => Acts(b, d.party) && !b.suspended && !advLater(b, d), 'notLaterEstablishment'],
  [(b, d) => Acts(b, d.party) && !b.suspended && advLater(b, d) && !jointlyConfirmed(b.kel, b.faultBound, b.checkpoint, d.to), 'notJointlyConfirmed'],
  [(b, d) => Acts(b, d.party) && !b.suspended && advLater(b, d) && jointlyConfirmed(b.kel, b.faultBound, b.checkpoint, d.to) && !obtains(b, d.party, d.to + 1), 'withheld']]);
const suspendRhs = (b, d) => { const ks = checkpointState(b), k2 = stateAt(b.kel, d.rotation);
  return Acts(b, d.party) && !b.suspended && b.claim === null && nextEstablishment(b.kel, b.checkpoint) === d.rotation && !!ks && !!k2 && k2.key === ks.next && obtains(b, d.party, d.rotation + 1); };
IFF('suspend_ok_iff', 'suspend', suspendRhs, (b, d) => ({ ...b, now: b.now + 1, claim: { suspender: d.party, rotation: d.rotation, openedAt: b.now + 1, bond: b.bond }, stakeHeld: b.bond }));
const sp0 = (b, d) => Acts(b, d.party) && !b.suspended && b.claim === null;
const nextIs = (b, d) => nextEstablishment(b.kel, b.checkpoint) === d.rotation;
REF('suspend_refusals', 'suspend', [
  [(b, d) => !Acts(b, d.party), 'unwillingController'],
  [(b, d) => Acts(b, d.party) && b.suspended, 'suspendedCheckpoint'],
  [(b, d) => Acts(b, d.party) && !b.suspended && b.claim !== null, 'claimOpen'],
  [(b, d) => sp0(b, d) && !nextIs(b, d), 'notFollowingRotation'],
  [(b, d) => sp0(b, d) && nextIs(b, d) && !checkpointState(b), 'notFollowingRotation'],
  [(b, d) => sp0(b, d) && nextIs(b, d) && !!checkpointState(b) && !(stateAt(b.kel, d.rotation) && stateAt(b.kel, d.rotation).key === checkpointState(b).next), 'notCommittedKeys'],
  [(b, d) => sp0(b, d) && nextIs(b, d) && !!checkpointState(b) && !!stateAt(b.kel, d.rotation) && stateAt(b.kel, d.rotation).key === checkpointState(b).next && !obtains(b, d.party, d.rotation + 1), 'withheld']]);
const refuteRhs = (b, d) => Acts(b, d.party) && b.claim !== null && b.claim.rotation === d.rotation && jointAt(b.kel, b.faultBound, d.rotation) && obtains(b, d.party, d.rotation + 1);
IFF('refute_ok_iff', 'refute', refuteRhs, (b, d) => ({ ...b, now: b.now + 1, checkpoint: d.rotation, claim: null, stakeHeld: 0, slashed: [...b.slashed, { suspender: b.claim.suspender, refuter: d.party, amount: b.claim.bond }] }));
REF('refute_refusals', 'refute', [
  [(b, d) => !Acts(b, d.party), 'unwillingController'],
  [(b, d) => Acts(b, d.party) && b.claim === null, 'noClaim'],
  [(b, d) => Acts(b, d.party) && b.claim !== null && b.claim.rotation !== d.rotation, 'notClaimedRotation'],
  [(b, d) => Acts(b, d.party) && b.claim !== null && b.claim.rotation === d.rotation && !jointAt(b.kel, b.faultBound, d.rotation), 'notJointlyConfirmed'],
  [(b, d) => Acts(b, d.party) && b.claim !== null && b.claim.rotation === d.rotation && jointAt(b.kel, b.faultBound, d.rotation) && !obtains(b, d.party, d.rotation + 1), 'withheld']]);
IFF('settle_ok_iff', 'settle', (b, d) => Acts(b, d.party) && b.claim !== null && b.claim.openedAt + b.window <= b.now + 1,
  (b, d) => ({ ...b, now: b.now + 1, claim: null, stakeHeld: 0, suspended: true, settled: b.claim.rotation, bondHeld: false, payouts: [...b.payouts, [b.claim.suspender, b.freezeBond + b.claim.bond]] }));
REF('settle_refusals', 'settle', [
  [(b, d) => !Acts(b, d.party), 'unwillingController'],
  [(b, d) => Acts(b, d.party) && b.claim === null, 'noClaim'],
  [(b, d) => Acts(b, d.party) && b.claim !== null && b.now + 1 < b.claim.openedAt + b.window, 'windowOpen']]);
const liftRhs = (b, d) => Acts(b, d.party) && b.suspended && b.settled !== null && jointAt(b.kel, b.faultBound, b.settled) && obtains(b, d.party, b.settled + 1);
IFF('lift_ok_iff', 'lift', liftRhs, (b, d) => ({ ...b, now: b.now + 1, checkpoint: b.settled, suspended: false, settled: null, bondHeld: true, reposts: [...b.reposts, [d.party, b.freezeBond]] }));
REF('lift_refusals', 'lift', [
  [(b, d) => !Acts(b, d.party), 'unwillingController'],
  [(b, d) => Acts(b, d.party) && !b.suspended, 'notSuspended'],
  [(b, d) => Acts(b, d.party) && b.suspended && b.settled === null, 'notSuspended'],
  [(b, d) => Acts(b, d.party) && b.suspended && b.settled !== null && !jointAt(b.kel, b.faultBound, b.settled), 'notJointlyConfirmed'],
  [(b, d) => Acts(b, d.party) && b.suspended && b.settled !== null && jointAt(b.kel, b.faultBound, b.settled) && !obtains(b, d.party, b.settled + 1), 'withheld']]);
const mintFacts = (b, d, ks) => { const f = d.replies[0].facts; return f.ee === b.checkpoint && f.k === ks.key && f.n === ks.next && eq(f.b, ks.witnesses) && f.bt === ks.threshold; };
const mintRhs = (b, d) => { const ks = checkpointState(b), rs = d.replies;
  return Acts(b, d.party) && b.now + 1 <= d.upper && rs.length > 0 && rs.every(x => has(b.replies, { holder: d.party, reply: x })) && nodup(rs.map(x => x.witness)) && !!ks &&
    rs.every(x => ks.witnesses.includes(x.witness)) && rs.every(x => eq(x.facts, rs[0].facts)) && mintFacts(b, d, ks) && rs.every(x => x.dt <= d.upper); };
IFF('mint_ok_iff', 'mint', mintRhs, (b, d) => ({ ...b, now: b.now + 1, tokens: [...b.tokens, { attestation: { s: d.replies[0].facts.s, d: d.replies[0].facts.d, ee: d.replies[0].facts.ee, k: d.replies[0].facts.k,
  n: d.replies[0].facts.n, attestedAt: oldest(d.replies[0], d.replies.slice(1)), count: d.replies.length }, holder: d.party }] }));
const m0 = (b, d) => Acts(b, d.party) && b.now + 1 <= d.upper;
const m1 = (b, d) => m0(b, d) && d.replies.length > 0 && d.replies.every(x => has(b.replies, { holder: d.party, reply: x }));
const m2 = (b, d) => m1(b, d) && nodup(d.replies.map(x => x.witness)) && !!checkpointState(b);
const m3 = (b, d) => m2(b, d) && d.replies.every(x => checkpointState(b).witnesses.includes(x.witness));
const m4 = (b, d) => m3(b, d) && d.replies.every(x => eq(x.facts, d.replies[0].facts));
REF('mint_refusals', 'mint', [
  [(b, d) => !Acts(b, d.party), 'unwillingController'],
  [(b, d) => Acts(b, d.party) && d.upper < b.now + 1, 'expiredValidity'],
  [(b, d) => m0(b, d) && d.replies.length === 0, 'noReplies'],
  [(b, d) => m0(b, d) && d.replies.length > 0 && d.replies.some(x => !has(b.replies, { holder: d.party, reply: x })), 'replyNotHeld'],
  [(b, d) => m1(b, d) && !nodup(d.replies.map(x => x.witness)), 'duplicateWitness'],
  [(b, d) => m1(b, d) && nodup(d.replies.map(x => x.witness)) && !checkpointState(b), 'notCheckpointState'],
  [(b, d) => m2(b, d) && d.replies.some(x => !checkpointState(b).witnesses.includes(x.witness)), 'unlistedWitness'],
  [(b, d) => m3(b, d) && d.replies.some(x => !eq(x.facts, d.replies[0].facts)), 'disagreeingReplies'],
  [(b, d) => m4(b, d) && !mintFacts(b, d, checkpointState(b)), 'notCheckpointState'],
  [(b, d) => m4(b, d) && mintFacts(b, d, checkpointState(b)) && d.replies.some(x => d.upper < x.dt), 'futureDated']]);
IFF('burn_ok_iff', 'burn', (b, d) => Acts(b, d.party) && has(b.tokens, { attestation: d.a, holder: d.party }),
  (b, d) => ({ ...b, now: b.now + 1, tokens: eraseFirst(b.tokens, { attestation: d.a, holder: d.party }) }));
REF('burn_refusals', 'burn', [[(b, d) => !Acts(b, d.party), 'unwillingController'], [(b, d) => Acts(b, d.party) && !has(b.tokens, { attestation: d.a, holder: d.party }), 'noToken']]);
const spendRhs = (b, d) => { const ks = checkpointState(b);
  return !b.suspended && b.claim === null && b.now + 1 <= d.upper && specCanSign(b, d.party, d.signer) && !!ks && ks.key === d.signer && freshOf(b, d.c, d.upper, d.a, () => true) === null; };
IFF('spend_ok_iff', 'spend', spendRhs, (b, d) => ({ ...b, now: b.now + 1, accepted: [...b.accepted, { consumer: d.c, use: { keys: { party: d.party, signer: d.signer } }, time: b.now + 1, upper: d.upper, checkpoint: b.checkpoint, attestation: d.a }] }));
const s0_ = b => !b.suspended && b.claim === null;
REF('spend_refusals', 'spend', [
  [b => b.suspended, 'suspendedCheckpoint'],
  [b => !b.suspended && b.claim !== null, 'keysRetired'],
  [(b, d) => s0_(b) && d.upper < b.now + 1, 'expiredValidity'],
  [(b, d) => s0_(b) && b.now + 1 <= d.upper && !specCanSign(b, d.party, d.signer), 'cannotSign'],
  [(b, d) => s0_(b) && b.now + 1 <= d.upper && specCanSign(b, d.party, d.signer) && !(checkpointState(b) && checkpointState(b).key === d.signer), 'notCheckpointKey'],
  [(b, d) => s0_(b) && b.now + 1 <= d.upper && specCanSign(b, d.party, d.signer) && !!checkpointState(b) && checkpointState(b).key === d.signer && freshOf(b, d.c, d.upper, d.a, () => true) !== null,
    (b, d) => freshOf(b, d.c, d.upper, d.a, () => true)]]);
const consumeRhs = (b, d) => Acts(b, d.party) && !b.suspended && b.now + 1 <= d.upper && d.view < b.kel.length && b.checkpoint <= d.view && !laterEstablishment(b.kel, b.checkpoint, d.view) &&
  obtains(b, d.party, d.view + 1) && queryHolds(d.query, b.kel.slice(0, d.view + 1)) && freshOf(b, d.c, d.upper, d.a, latestOf(b, d.c, d.view)) === null;
IFF('consume_ok_iff', 'consume', consumeRhs, (b, d) => ({ ...b, now: b.now + 1, accepted: [...b.accepted, { consumer: d.c, use: { anchor: { party: d.party, view: d.view, query: d.query } }, time: b.now + 1, upper: d.upper, checkpoint: b.checkpoint, attestation: d.a }] }));
const c0 = (b, d) => Acts(b, d.party) && !b.suspended && b.now + 1 <= d.upper;
const c1 = (b, d) => c0(b, d) && d.view < b.kel.length;
const c2 = (b, d) => c1(b, d) && b.checkpoint <= d.view;
const c3 = (b, d) => c2(b, d) && !laterEstablishment(b.kel, b.checkpoint, d.view);
const c4 = (b, d) => c3(b, d) && obtains(b, d.party, d.view + 1);
const c5 = (b, d) => c4(b, d) && queryHolds(d.query, b.kel.slice(0, d.view + 1));
REF('consume_refusals', 'consume', [
  [(b, d) => !Acts(b, d.party), 'unwillingController'],
  [(b, d) => Acts(b, d.party) && b.suspended, 'suspendedCheckpoint'],
  [(b, d) => Acts(b, d.party) && !b.suspended && d.upper < b.now + 1, 'expiredValidity'],
  [(b, d) => c0(b, d) && b.kel.length <= d.view, 'beyondLog'],
  [(b, d) => c1(b, d) && d.view < b.checkpoint, 'beforeCheckpoint'],
  [(b, d) => c2(b, d) && laterEstablishment(b.kel, b.checkpoint, d.view), 'signedByLaterKeys'],
  [(b, d) => c3(b, d) && !obtains(b, d.party, d.view + 1), 'withheld'],
  [(b, d) => c4(b, d) && !queryHolds(d.query, b.kel.slice(0, d.view + 1)), 'notAnchored'],
  [(b, d) => c5(b, d) && freshOf(b, d.c, d.upper, d.a, latestOf(b, d.c, d.view)) !== null, (b, d) => freshOf(b, d.c, d.upper, d.a, latestOf(b, d.c, d.view))]]);

// ---- the lamps: the page's display groups, every declaration listed exactly once
const LAMPS = [
  { id: 'evidence', title: 'What a reply and an attestation carry', names: ['held_reply_honest_or_forged', 'minted_attestation_witnessed', 'mint_dates_bounded'] },
  { id: 'keys', title: 'A retired key against a stale checkpoint', names: ['fresh_spend_signer_was_current', 'joint_rotation_lag_bounded', 'lagging_witnesses_satisfy_a_low_minimum',
    'replaced_roster_satisfies_any_minimum', 'leaked_key_spends_without_freshness', 'unwilling_controller_never_spends'] },
  { id: 'consumers', title: 'One attestation, many consumers', names: ['one_attestation_two_maximum_ages', 'spend_keeps_tokens', 'consume_keeps_tokens', 'spend_ignores_holder',
    'consume_ignores_holder', 'advance_moves_checkpoint', 'mismatched_attestation_refused_by_spend', 'mismatched_attestation_refused_by_consume', 'attestation_stops_matching_after_advance'] },
  { id: 'anchors', title: 'Content anchored in the log', names: ['accepted_anchor_holds_on_a_prefix', 'fresh_anchor_reads_the_log_within_age', 'fresh_anchor_never_misses_an_old_revocation',
    'establishment_comparison_misses_a_revocation', 'stale_checkpoint_starves_a_later_delegation'] },
  { id: 'publicity', title: 'Willing and unwilling, public and private', names: ['public_witnesses_let_a_hunter_advance', 'public_witnesses_answer_a_hunter',
    'private_witnesses_answer_no_third_party', 'unwilling_controller_queries_nothing', 'fresh_acceptance_needs_a_token', 'private_witnesses_drag_without_bound',
    'willing_controller_attests_privately', 'current_roster_has_enough_up_to_date'] },
  { id: 'suspension', title: 'The suspension: its refusals, bond and ending', names: ['no_spend_while_suspended', 'no_anchor_while_suspended', 'no_advance_while_suspended',
    'suspension_lifted_only_by_quorum_receipts', 'late_receipts_lift_a_suspension', 'stake_held_while_claimed', 'settlement_pays_the_freeze_bond', 'settlement_enabled',
    'lifting_follows_the_rotation', 'no_spend_while_claimed', 'claim_ends_past_the_rotation_or_suspended', 'claim_needs_the_committed_rotation',
    'open_claim_names_the_committed_rotation', 'suspension_only_by_settlement'] },
  { id: 'refutation', title: 'The suspension: refutation, stake and progress', names: ['refuted_claim_never_settles', 'advanced_claim_never_settles', 'unfollowable_rotation_is_suspendable',
    'committed_unfollowable_claim_settles', 'unfollowable_claim_stands', 'refuter_saves_a_followable_checkpoint', 'refutation_names_the_claim', 'refuted_claimant_loses_its_stake',
    'refuted_suspender_loses_the_bond', 'willing_controller_refutes', 'controller_refutes_when_the_endpoint_is_down', 'unfollowable_rotation_ends_in_suspension',
    'healthy_claim_refuted_and_slashed', 'followable_checkpoint_suspended_without_a_refuter'] },
  { id: 'inversions', title: 'Every guard and effect of every action', names: ['fresh_ok_iff', 'fresh_refusals', 'acceptedBy_ok_iff', 'acceptedBy_refusals', 'rotationAcceptedBy_ok_iff',
    'rotationAcceptedBy_refusals', 'tick_ok_iff', 'tick_never_refused', 'rotate_ok_iff', 'rotate_refusals', 'interact_ok_iff', 'interact_refusals', 'receipt_ok_iff', 'receipt_refusals',
    'serve_ok_iff', 'serve_refusals', 'setPublic_ok_iff', 'setPublic_never_refused', 'leak_ok_iff', 'leak_refusals', 'compromise_ok_iff', 'compromise_never_refused', 'query_ok_iff',
    'query_refusals', 'forge_ok_iff', 'forge_refusals', 'advance_ok_iff', 'advance_refusals', 'suspend_ok_iff', 'suspend_refusals', 'refute_ok_iff', 'refute_refusals', 'settle_ok_iff',
    'settle_refusals', 'lift_ok_iff', 'lift_refusals', 'mint_ok_iff', 'mint_refusals', 'burn_ok_iff', 'burn_refusals', 'spend_ok_iff', 'spend_refusals', 'consume_ok_iff', 'consume_refusals'] },
];

// one report per step: every row, keyed by its declaration's exact name, { exhibited, holds, notes, by: [name] }
// The rows do their own arithmetic and make hypothetical moves (one instant on, one witness asked) that the machine computes in the
// exact domain 0 to 2^53 - 1. A row is evaluated only where every number of its step is far enough below that limit that no sum a
// row forms can leave it; otherwise it reports "not evaluated", which is no verdict and never "broken".
const ROW_LIMIT = 2 ** 50;
const bigNat = v => (typeof v === 'number' ? v > ROW_LIMIT : v && typeof v === 'object' ? Object.values(v).some(bigNat) : false);
function theoremReport(ctx) {
  const out = {};
  const outside = !!(ctx.r && !ctx.r.ok && outsideDomain(ctx.r.reason)) || !!(ctx.b && validateState(ctx.b));
  const tooBig = !outside && (bigNat(ctx.b) || bigNat(ctx.a) || bigNat(ctx.s));
  for (const t of TH) {
    if (outside || tooBig) { out[t.name] = { exhibited: false, holds: true, notEvaluated: true, notes: outside ? 'outside the exact domain: not a verdict of the machine' : 'not evaluated: a number of this step is beyond ' + ROW_LIMIT + ', where the rows cannot add and ask in the exact domain', by: [t.name] }; continue; }
    let r;
    CURRENT = ctx;
    try { r = t.row(ctx) || NA; } catch (e) { r = { x: false, h: false, n: 'threw: ' + (e && e.message) }; } finally { CURRENT = null; }
    out[t.name] = { exhibited: !!r.x, holds: !!r.h, notes: r.n || '', by: [t.name] };
  }
  return out;
}
// the contexts of a run from a registration: states[0] is initial, steps[i] = {b, a, r, s}
function runOf(reg, actions) {
  const r0 = register(reg);
  if (!r0.ok) return null;
  const states = [r0.state], steps = [];
  for (const a of actions) {
    const b = states[states.length - 1], r = step(b, a);
    const s = r.ok ? r.state : b;
    steps.push({ b, a, r, s });
    states.push(s);
  }
  return { states, steps };
}
const ctxAt = (run, i, deep) => ({ ...run.steps[i], run, i, deep: !!deep });
/* @@CORE:theorems:END@@ */

/* @@CORE:suite@@ */
// ---- the Lean corpus replayed through this core: every cell, applied and refused ----
const corpusDiff = (s, diff) => ({ ...s, ...diff });
// a corpus cell is {action, result}: the action a value of the Lean type, the result exactly one of {err: a refusal the Lean names}
// or {ok: the changed top-level fields of the state}, every number inside the exact domain
function validateCell(s, cell, extra) {
  if (!cell || typeof cell !== 'object' || Array.isArray(cell)) return 'the cell is not an object';
  const ks = Object.keys(cell).sort().join(), want = ['action', 'result', ...(extra || [])].sort().join();
  if (ks !== want) return 'the cell has fields ' + ks + ', not ' + want;
  const bad = validateAction(cell.action);
  if (bad) return 'the action is outside the Lean domain: ' + bad;
  const res = cell.result;
  if (!res || typeof res !== 'object' || Array.isArray(res)) return 'the result is not an object';
  const rk = Object.keys(res);
  if (rk.length !== 1 || (rk[0] !== 'err' && rk[0] !== 'ok')) return 'the result has fields ' + rk.join() + ', not exactly err or ok';
  if (rk[0] === 'err') return typeof res.err === 'string' && LEAN_REFUSALS.includes(res.err) ? null : 'the refusal ' + JSON.stringify(res.err) + ' is not one the Lean names';
  if (!res.ok || typeof res.ok !== 'object' || Array.isArray(res.ok)) return 'the success is not an object of changed fields';
  const top = Object.keys(STATE_SCHEMA.obj);
  for (const k of Object.keys(res.ok)) if (!top.includes(k)) return 'the success changes ' + k + ', which is not a field of the state';
  const post = validateState({ ...s, ...res.ok });
  return post ? 'the success leaves a state outside the Lean domain: ' + post : null;
}
function replayCell(s, cell, where, extra) {
  const shape = validateCell(s, cell, extra);
  if (shape) return { problem: where + ': ' + shape, next: s };
  const r = step(s, cell.action), res = cell.result;
  if (res.err !== undefined) {
    if (r.ok) return { problem: where + ': the Lean refused ' + res.err + '; the core accepted', next: s };
    if (r.reason !== res.err) return { problem: where + ': the Lean refused ' + res.err + '; the core refused ' + r.reason, next: s };
    return { next: s, refused: res.err };
  }
  if (!r.ok) return { problem: where + ': the Lean accepted; the core refused ' + r.reason, next: s };
  const want = corpusDiff(s, res.ok);
  if (!eq(want, r.state)) {
    const keys = [...new Set([...Object.keys(want), ...Object.keys(r.state)])].filter(k => !eq(want[k], r.state[k]));
    return { problem: where + ': post-state differs in ' + keys.join(', '), next: s };
  }
  return { next: r.state, applied: true };
}
// The shape of the whole corpus, field by field, by type and range: a string where a flag stands, an array where an offset
// stands, an index past its list, a field that is missing or extra is a problem. Cells are checked one by one by validateCell.
function corpusShape(corpus) {
  const out = [];
  const isObj = o => !!o && typeof o === 'object' && !Array.isArray(o);
  const fields = (o, want, label) => {
    if (!isObj(o)) { out.push(label + ': not an object'); return false; }
    const have = Object.keys(o).sort().join(), need = [...want].sort().join();
    if (have !== need) { out.push(label + ': fields ' + have + ', not ' + need); return false; }
    return true;
  };
  const str = (v, label) => { if (typeof v !== 'string' || !v) out.push(label + ': not a name'); };
  const bool = (v, label) => { if (typeof v !== 'boolean') out.push(label + ': not true or false'); };
  const nat = (v, label, max) => { if (!isNat(v) || (max !== undefined && v > max)) out.push(label + ': not a natural number' + (max !== undefined ? ' within 0 to ' + max : '')); };
  const list = (v, label) => { if (!Array.isArray(v)) { out.push(label + ': not a list'); return false; } return true; };
  const reg = (r, label, registered) => {
    const bad = validateRegistration(r);
    if (registered === true && bad) out.push(label + ': registered, yet the registration is outside the Lean domain (' + bad + ')');
    if (registered === false && bad) out.push(label + ': flagged unregistered for a reason that is no non-enrolment: ' + bad);
    if (registered === false && !bad && enrolled(r.inception, r.receipts, r.window, r.bond, r.freezeBond)) out.push(label + ': flagged unregistered, yet the machine admits it');
    if (registered === true && !bad && !enrolled(r.inception, r.receipts, r.window, r.bond, r.freezeBond)) out.push(label + ': flagged registered, yet the machine refuses it');
  };
  if (!fields(corpus, ['grid', 'leanStories', 'schema', 'stories', 'traces', 'version'], 'corpus')) return out;
  if (corpus.schema !== 'cardano-keri.freshness-trace') out.push('schema: ' + corpus.schema);
  if (corpus.version !== 1) out.push('version: ' + corpus.version);
  const story = (st, label, kind) => {
    const want = kind === 'lean' ? ['forks', 'initial', 'name', 'registered', 'registration', 'trunk'] : ['forks', 'initial', 'registered', 'registration', 'story', 'trunk'];
    if (!fields(st, want, label)) return;
    str(kind === 'lean' ? st.name : st.story, label + ' name'); bool(st.registered, label + ' registered');
    const okTrunk = list(st.trunk, label + ' trunk'), okForks = list(st.forks, label + ' forks');
    { const bad = validateState(st.initial); if (bad) out.push(label + ': the initial state is outside the Lean domain (' + bad + '), registered or not'); }
    if (typeof st.registered === 'boolean') {
      reg(st.registration, label, st.registered);
      if (!st.registered && ((okTrunk && st.trunk.length) || (okForks && st.forks.length))) out.push(label + ': unregistered, yet it carries cells that cannot be replayed');
    }
    if (okForks) st.forks.forEach((f, i) => {
      if (kind === 'lean') { if (fields(f, ['cell', 'expect'], label + ' fork ' + i)) { str(f.expect, label + ' fork ' + i + ' expect'); if (!isObj(f.cell)) out.push(label + ' fork ' + i + ': the cell is not an object'); } }
      else if (fields(f, ['after', 'cells', 'id'], label + ' fork ' + i)) { str(f.id, label + ' fork ' + i + ' id'); nat(f.after, label + ' fork ' + i + ' offset', okTrunk ? st.trunk.length : undefined); list(f.cells, label + ' fork ' + i + ' cells'); }
    });
  };
  if (list(corpus.leanStories, 'leanStories')) corpus.leanStories.forEach((s, i) => story(s, 'lean story ' + i, 'lean'));
  if (list(corpus.stories, 'stories')) corpus.stories.forEach((s, i) => story(s, 'story ' + i, 'mine'));
  if (list(corpus.traces, 'traces')) corpus.traces.forEach((t, i) => {
    if (!fields(t, ['cells', 'initial', 'registration', 'seed', 'story'], 'trace ' + i)) return;
    { const bad = validateState(t.initial); if (bad) out.push('trace ' + i + ': the initial state is outside the Lean domain (' + bad + ')'); }
    nat(t.seed, 'trace ' + i + ' seed'); str(t.story, 'trace ' + i + ' story'); list(t.cells, 'trace ' + i + ' cells'); reg(t.registration, 'trace ' + i, true);
  });
  if (fields(corpus.grid, ['bases', 'cells'], 'grid')) {
    const okB = list(corpus.grid.bases, 'grid bases'), okC = list(corpus.grid.cells, 'grid cells');
    // a base is named for a story of the Lean first (the driver builds the grid from the Lean's stories); only a name the Lean lacks falls to ours
    const lengths = new Map(); for (const s of Array.isArray(corpus.stories) ? corpus.stories : []) if (isObj(s) && Array.isArray(s.trunk)) lengths.set(s.story, s.trunk.length);
    for (const s of Array.isArray(corpus.leanStories) ? corpus.leanStories : []) if (isObj(s) && Array.isArray(s.trunk)) lengths.set(s.name, s.trunk.length);
    if (okB) corpus.grid.bases.forEach((b, i) => { if (fields(b, ['after', 'state', 'story'], 'grid base ' + i)) { { const bad = validateState(b.state); if (bad) out.push('grid base ' + i + ': ' + bad + ' (every base state is checked, used or not)'); } str(b.story, 'grid base ' + i + ' story'); nat(b.after, 'grid base ' + i + ' offset', lengths.has(b.story) ? lengths.get(b.story) : undefined); if (!lengths.has(b.story) && !(b.story in SEEDED_BASES)) out.push('grid base ' + i + ': names a story the corpus does not have (' + b.story + ')'); } });
    if (okB && okC) corpus.grid.cells.forEach((c, i) => { if (isObj(c)) nat(c.base, 'grid cell ' + i + ' base index', corpus.grid.bases.length - 1); });
  }
  return out;
}
// the number of cells the corpus holds, counted from its structure and not by replaying it
function corpusCells(corpus) {
  let n = 0;
  for (const s of corpus.leanStories) n += s.trunk.length + s.forks.length;
  for (const s of corpus.stories) n += s.trunk.length + s.forks.reduce((m, f) => m + f.cells.length, 0);
  for (const t of corpus.traces) n += t.cells.length;
  return n + corpus.grid.cells.length;
}
function checkCorpus(corpus, opts) {
  const problems = [], seenRefusals = new Set(), stepsOf = [];
  let cells = 0, applied = 0, refused = 0;
  const count = r => { cells++; if (r.applied) applied++; if (r.refused) { refused++; seenRefusals.add(r.refused); } };
  const shape = corpusShape(corpus);
  if (shape.length) return { problems: shape, cells, applied, refused, seenRefusals, stepsOf };
  for (const k of ['leanStories', 'stories', 'traces']) if (!Array.isArray(corpus[k]) || !corpus[k].length) problems.push('corpus has no ' + k);
  if (!corpus.grid || !corpus.grid.cells || !corpus.grid.cells.length) problems.push('corpus has no grid');
  if (problems.length) return { problems, cells, applied, refused, seenRefusals, stepsOf };
  const story = (st, label) => {
    if (!Array.isArray(st.trunk) || !Array.isArray(st.forks || [])) { problems.push(label + ': the trunk or the forks are not lists'); return null; }
    const reg = register(st.registration);
    if (reg.ok !== st.registered) problems.push(label + ': registration ' + (reg.ok ? 'admitted' : 'refused') + ' by the core, ' + (st.registered ? 'admitted' : 'refused') + ' by the Lean');
    // a story the machine does not admit is replayed too, as far as it goes: the state `initial` gives is its one state, and a grid base that
    // names it must be that state
    if (!reg.ok) { if (validateRegistration(st.registration) === null && !eq(initial(st.registration), st.initial)) { problems.push(label + ': initial state differs from the machine\'s, though the registration is not admitted'); return null; } return validateRegistration(st.registration) === null ? [st.initial] : null; }
    if (!eq(reg.state, st.initial)) problems.push(label + ': initial state differs');
    let cur = reg.state; const states = [cur];
    st.trunk.forEach((c, i) => { const r = replayCell(cur, c, label + ' trunk ' + i); if (r.problem) problems.push(r.problem); else count(r); stepsOf.push({ before: cur, cell: c }); cur = r.next; states.push(cur); });
    return states;
  };
  const leanStates = new Map(), myStates = new Map();
  for (const st of corpus.leanStories) {
    const states = story(st, 'lean story ' + st.name);
    if (!states) continue;
    leanStates.set(st.name, states);
    const end = states[states.length - 1];
    st.forks.forEach((f, i) => {
      const r = replayCell(end, f.cell, 'lean story ' + st.name + ' fork ' + i);
      if (r.problem) problems.push(r.problem); else count(r);
      if (((f.cell && f.cell.result) || {}).err !== f.expect) problems.push('lean story ' + st.name + ' fork ' + i + ': the Lean\'s own expectation ' + f.expect + ' does not match its refusal ' + JSON.stringify(f.cell && f.cell.result));
      stepsOf.push({ before: end, cell: f.cell });
    });
  }
  for (const st of corpus.stories) {
    const states = story(st, 'story ' + st.story);
    if (!states) continue;
    myStates.set(st.story, states);
    for (const f of st.forks) {
      let cur = states[f.after];
      f.cells.forEach((c, i) => { const r = replayCell(cur, c, 'story ' + st.story + ' fork ' + f.id + ' step ' + i); if (r.problem) problems.push(r.problem); else count(r); stepsOf.push({ before: cur, cell: c }); cur = r.next; });
    }
  }
  corpus.traces.forEach((t, ti) => {
    if (!Array.isArray(t.cells)) { problems.push('trace ' + ti + ': the cells are not a list'); return; }
    const reg = register(t.registration);
    if (!reg.ok || !eq(reg.state, t.initial)) { problems.push('trace ' + ti + ': initial state differs'); return; }
    let cur = reg.state;
    t.cells.forEach((c, i) => { const r = replayCell(cur, c, 'trace ' + ti + ' (' + t.story + ', seed ' + t.seed + ') step ' + i); if (r.problem) problems.push(r.problem); else count(r); stepsOf.push({ before: cur, cell: c }); cur = r.next; });
  });
  if (!Array.isArray(corpus.grid.bases)) problems.push('grid: bases is not a list');
  else corpus.grid.bases.forEach((b, i) => { const bad = b && validateState(b.state); if (!b || bad) problems.push('grid base ' + i + ': ' + (bad || 'not an object') + ' (every base state is checked, used or not)'); });
  // every grid base is the state its story reaches after `after` steps of the story's own trunk (the Lean's first), or one of the seeded
  // unreachable states, which stand at offset 0
  if (Array.isArray(corpus.grid.bases)) corpus.grid.bases.forEach((b, i) => {
    if (!b || typeof b !== 'object') return;
    const states = leanStates.get(b.story) || myStates.get(b.story);
    if (!states) {
      // an absent story is an error, except the two seeded unreachable states, each named exactly and each the kind of state its name says
      const seed = SEEDED_BASES[b.story];
      if (!seed) problems.push('grid base ' + i + ': names a story the corpus does not replay (' + b.story + ') and is no seeded state');
      else {
        if (b.after !== 0) problems.push('grid base ' + i + ': a seeded state stands at offset 0, not ' + b.after);
        if (!seed(b.state)) problems.push('grid base ' + i + ': is not ' + b.story);
      }
      return;
    }
    if (!Number.isInteger(b.after) || b.after < 0 || b.after >= states.length) problems.push('grid base ' + i + ': the offset ' + b.after + ' is not a point of the trunk of ' + b.story + ' (it has ' + (states.length - 1) + ' steps)');
    else if (!eq(states[b.after], b.state)) problems.push('grid base ' + i + ': the state is not the one story ' + b.story + ' reaches after ' + b.after + ' steps');
  });
  corpus.grid.cells.forEach((c, i) => {
    if (!c || !Array.isArray(corpus.grid.bases) || !corpus.grid.bases[c.base]) { problems.push('grid cell ' + i + ': no base state'); return; }
    const b = corpus.grid.bases[c.base];
    const r = replayCell(b.state, c, 'grid cell ' + i + ' (base ' + c.base + ': ' + b.story + ' after ' + b.after + ')', ['base']);
    if (r.problem) problems.push(r.problem); else count(r);
    stepsOf.push({ before: b.state, cell: c });
  });
  const held = corpusCells(corpus);
  if (cells !== held && !problems.length) problems.push('the corpus holds ' + held + ' cells and ' + cells + ' were compared: a comparison was dropped');
  for (const r of LEAN_REFUSALS) if (!seenRefusals.has(r)) problems.push('no corpus cell is refused ' + r + ': the refusal\'s parity is not shown');
  return { problems, cells, applied, refused, seenRefusals, stepsOf };
}
/* @@CORE:suite:END@@ */

export { isNat, Boundary, addN, monus, canon, eq, has, eraseDups, nodup, eraseFirst, range, clone, ctorOf, sortKeys,
  LEAN_REFUSALS, BOUNDARY_REFUSALS, PARTIES, STATE_SCHEMA, ACTION_SCHEMA, validateState, validateAction, validateRegistration,
  keyStateOf, sealsOf, receiptors, receiptorsBy, stateAt, latestEstablishment, nextEstablishment, logAsOf, currentKey, keyAt,
  factsOf, seenBy, receive, acceptedBy, rotationAcceptedBy, enrolled, anchors, queryHolds, laterEstablishment, checkpointState,
  outgoingQuorum, jointAt, jointBy, jointlyConfirmed, listedAt, compromisedListed, behind, behindBy, publicAt, keysBehind,
  obtains, canSign, namesState, namesLatest, oldest, attestationOf, slashOf, roster, upToDate, receiptRoster, step, initial,
  registered, register, replay, checkCorpus, replayCell, newSession, sessionState, attempt, rowsAt, outsideDomain, CAST, partyName, actorOf, ACTOR_NAME, describeAction, presents, needsTag, ACTION_GUARDS, GUARD_READING, LABEL_MARKERS, CONTROLLER_QUERY, explain, REFUSAL_WORDS, consumerName, queryName, sealName,
  lenient, strict, patient, anchorLatest, anchorEstablishment, fourWitnesses, fiveWitnesses, generous, CONSUMERS, CONSUMER_WORDS, TH, LAMPS, theoremReport, runOf, ctxAt,
  spendBattery, consumeBattery, keysIn, attBattery, Acts };
