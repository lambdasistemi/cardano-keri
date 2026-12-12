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
    for (const k of Object.keys(v)) if (!ks.includes(k)) return { kind: 'shape', path: path || k };
    for (const k of ks) { if (!(k in v)) return { kind: 'shape', path: path || k }; const e = check(schema.obj[k], v[k], path || k); if (e) return e; }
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
    if (e instanceof Boundary) return { ok: false, reason: e.message };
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
  return {
    now: 0, kel: [{ said: r.said, madeAt: 0, body: { establishment: { state: r.inception } }, receipts: r.receipts.map(w => [w, 0]) }],
    checkpoint: 0, faultBound: r.faultBound, window: r.window, bond: r.bond, claim: null, stakeHeld: 0,
    freezeBond: r.freezeBond, bondHeld: true, payouts: [], suspended: false, settled: null, reposts: [], slashed: [],
    willing: r.willing, witnessesPublic: r.witnessesPublic, publicity: [[0, r.witnessesPublic]], served: 1,
    seen: r.receipts.map(w => [w, 1]), leaked: [], compromised: [], replies: [], tokens: [], accepted: [],
  };
}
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
  let cur = s;
  for (let i = 0; i < actions.length; i++) {
    const r = step(cur, actions[i]);
    if (!r.ok) return { ok: false, reason: r.reason, at: i, state: cur };
    cur = r.state;
  }
  return { ok: true, state: cur };
}
/* @@CORE:model:END@@ */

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
// the label under a tree node: what they did, not only who
function describeAction(a) {
  const [k, d] = ctorOf(a);
  switch (k) {
    case 'tick': return 'time +' + d.by_;
    case 'rotate': return 'rotate to key ' + d.next + ', witnesses ' + list(d.witnesses) + ', threshold ' + d.threshold + ', receipted by ' + list(d.receipts);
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
// the transaction's requirement: only public KERI data, or a signature by the key holders
function presents(a) {
  const [k] = ctorOf(a);
  if (k === 'tick') return 'nothing: the clock moves';
  if (['rotate', 'interact', 'serve', 'setPublic'].includes(k)) return 'the controller\'s own off-chain act';
  if (['leak', 'compromise', 'forge'].includes(k)) return 'what the attacker already holds';
  if (['receipt', 'query'].includes(k)) return 'witness receipts and replies: public KERI data';
  if (['advance', 'suspend', 'refute', 'settle', 'lift'].includes(k)) return 'public KERI data: the log and its receipts';
  if (['mint', 'burn'].includes(k)) return 'witness-signed dated replies';
  if (k === 'spend') return 'a signature by the checkpoint\'s current key, and the attestation read by reference';
  return 'the log shown up to a point, and the attestation read by reference';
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

export { isNat, Boundary, addN, monus, canon, eq, has, eraseDups, nodup, eraseFirst, range, clone, ctorOf, sortKeys,
  LEAN_REFUSALS, BOUNDARY_REFUSALS, PARTIES, STATE_SCHEMA, ACTION_SCHEMA, validateState, validateAction, validateRegistration,
  keyStateOf, sealsOf, receiptors, receiptorsBy, stateAt, latestEstablishment, nextEstablishment, logAsOf, currentKey, keyAt,
  factsOf, seenBy, receive, acceptedBy, rotationAcceptedBy, enrolled, anchors, queryHolds, laterEstablishment, checkpointState,
  outgoingQuorum, jointAt, jointBy, jointlyConfirmed, listedAt, compromisedListed, behind, behindBy, publicAt, keysBehind,
  obtains, canSign, namesState, namesLatest, oldest, attestationOf, slashOf, roster, upToDate, receiptRoster, step, initial,
  registered, register, replay, CAST, partyName, actorOf, ACTOR_NAME, describeAction, presents, explain, REFUSAL_WORDS, consumerName, queryName, sealName };
