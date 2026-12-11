export const SCHEMA = 'cardano-keri.oobi-board.corpus';
export const VERSION = 1;

export const REFUSALS = {
  witnessRecordsOff: 'witness records are off',
  wrongTokenPrefix: 'token name does not start with the target prefix',
  malformedDate: 'malformed date',
  depositNotPaid: 'deposit not paid',
  notAtBoard: 'output not at the board address',
  unknownWriter: 'writer has no checkpoint',
  writerNotLive: 'writer is not live',
  belowThreshold: "signers do not satisfy the checkpoint's threshold",
  noNamedKey: 'no Cardano key named in the datum',
  namedKeyDidNotSign: 'the named key did not sign',
  recordNotOfItsWitness: 'record is not of its own witness',
  witnessDidNotSign: 'the witness did not sign the record',
  emptyMint: 'nothing to mint',
  noSuchEntry: 'no such entry',
  kindChanged: 'kind changed',
  tokenChanged: 'token changed',
  targetChanged: 'target changed',
  writerChanged: 'writer changed',
  depositChanged: 'deposit changed',
  notNewer: 'not a later instant',
  witnessRecordBurnOpen: 'burn of a witness record is open',
  tokenKept: 'the board token is not burned',
  donationNotHalf: 'treasury donation is not half the deposit',
  writerNotPaidHalf: 'writer is not paid half the deposit',
  emptyRoster: 'a checkpoint has no keys',
  duplicateKey: 'a checkpoint lists a key twice',
  thresholdNotWellFormed: 'the threshold is not well formed for the keys',
};
export const REFUSAL_NAMES = Object.values(REFUSALS);

export const canonical = value => JSON.stringify(sortKeys(value));
function sortKeys(value) {
  if (Array.isArray(value)) return value.map(sortKeys);
  if (value && typeof value === 'object') return Object.fromEntries(Object.keys(value).sort().map(k => [k, sortKeys(value[k])]));
  return value;
}
export const equal = (a, b) => canonical(a) === canonical(b);

const isLeap = y => y % 4 === 0 && (y % 100 !== 0 || y % 400 === 0);
const daysInMonthIn = (leap, m) => (m === 2 ? (leap ? 29 : 28) : (m === 4 || m === 6 || m === 9 || m === 11) ? 30 : 31);
export const daysInMonth = (y, m) => daysInMonthIn(isLeap(y), m);
const daysBeforeYear = y => 365 * y + Math.floor((y + 3) / 4) - Math.floor((y + 99) / 100) + Math.floor((y + 399) / 400);
const MONTH_START = [0, 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
const monthStartIn = (leap, m) => (m <= 1 ? 0 : (MONTH_START[Math.min(m, 12)] + (leap && m >= 3 ? 1 : 0)));
const daysFromEpoch = (y, m, d) => daysBeforeYear(y) + monthStartIn(isLeap(y), m) + Math.max(d - 1, 0);

const digits = chars => {
  let value = 0;
  for (const c of chars) {
    if (c < '0' || c > '9') return null;
    value = value * 10 + (c.charCodeAt(0) - 48);
  }
  return value;
};

export function parseDt(text) {
  if (typeof text !== 'string') return null;
  const c = Array.from(text);
  if (c.length !== 32) return null;
  if (c[4] !== '-' || c[7] !== '-' || c[10] !== 'T' || c[13] !== ':' || c[16] !== ':' || c[19] !== '.' || c[29] !== ':') return null;
  const field = (a, b) => digits(c.slice(a, b));
  const year = field(0, 4), month = field(5, 7), day = field(8, 10), hour = field(11, 13), minute = field(14, 16);
  const second = field(17, 19), micro = field(20, 26), offsetHour = field(27, 29), offsetMinute = field(30, 32);
  if ([year, month, day, hour, minute, second, micro, offsetHour, offsetMinute].some(v => v === null)) return null;
  const sign = c[26];
  if (sign !== '+' && sign !== '-') return null;
  const negative = sign === '-';
  if (!(1 <= month && month <= 12 && 1 <= day && day <= daysInMonth(year, month) && hour <= 23 && minute <= 59 && second <= 59 && offsetHour <= 23 && offsetMinute <= 59)) return null;
  return { year, month, day, hour, minute, second, micro, negative, offsetHour, offsetMinute };
}

export function instantOfParsed(d) {
  const days = BigInt(daysFromEpoch(d.year, d.month, d.day));
  const local = days * 86400000000n + BigInt(((d.hour * 60 + d.minute) * 60 + d.second) * 1000000 + d.micro);
  const offset = (d.negative ? -1n : 1n) * BigInt(d.offsetHour * 60 + d.offsetMinute) * 60000000n;
  return local - offset;
}
export function instantOf(text) {
  const d = parseDt(text);
  return d === null ? null : instantOfParsed(d);
}
export const instantText = text => { const i = instantOf(text); return i === null ? null : i.toString(); };

const pad = (n, w) => String(n).padStart(w, '0');
function civilFromDays(z) {
  let n = z, y = Math.floor(n / 365.2425);
  while (daysBeforeYear(y) > n) y -= 1;
  while (daysBeforeYear(y + 1) <= n) y += 1;
  n -= daysBeforeYear(y);
  let m = 1;
  while (m < 12 && n >= daysInMonth(y, m)) { n -= daysInMonth(y, m); m += 1; }
  return { year: y, month: m, day: n + 1 };
}
export function renderAtOffset(instant, offsetMinutes) {
  const local = instant + BigInt(offsetMinutes) * 60000000n;
  const days = local / 86400000000n, rest = local % 86400000000n;
  if (local < 0n) return null;
  const { year, month, day } = civilFromDays(Number(days));
  if (year > 9999) return null;
  const micros = Number(rest % 1000000n), secs = Number(rest / 1000000n);
  const sign = offsetMinutes < 0 ? '-' : '+', abs = Math.abs(offsetMinutes);
  return `${pad(year, 4)}-${pad(month, 2)}-${pad(day, 2)}T${pad(Math.floor(secs / 3600), 2)}:${pad(Math.floor(secs / 60) % 60, 2)}:${pad(secs % 60, 2)}.${pad(micros, 6)}${sign}${pad(Math.floor(abs / 60), 2)}:${pad(abs % 60, 2)}`;
}

/* The threshold, as the repository's Duplicity model evaluates it (lean/CardanoKeri/Duplicity.lean). */
const ZERO = [0n, 1n];
const frac = f => [BigInt(f[0]), BigInt(f[1])];
const addF = (a, b) => [a[0] * b[1] + b[0] * a[1], a[1] * b[1]];
const atLeastOne = f => f[1] > 0n && f[0] >= f[1];
export const weightWidth = w => (w.key !== undefined ? 1 : w.members.length);
const weightWellFormed = w => (w.key !== undefined ? frac(w.key)[1] > 0n : frac(w.group)[1] > 0n && w.members.length > 0 && w.members.every(m => frac(m)[1] > 0n));
const sumAtLeastOne = fs => atLeastOne(fs.reduce((t, f) => addF(t, frac(f)), ZERO));
const weightEarnable = w => (w.key !== undefined ? true : sumAtLeastOne(w.members));
const weightOuter = w => (w.key !== undefined ? w.key : w.group);
const weightedSum = (ws, signed) => ws.reduce((total, w, i) => (i < signed.length && signed[i] ? addF(total, frac(w)) : total), ZERO);
function clauseSum(clause, signed) {
  if (clause.length === 0) return ZERO;
  const [w, ...rest] = clause;
  if (w.key !== undefined) return addF(signed.length > 0 && signed[0] ? frac(w.key) : ZERO, clauseSum(rest, signed.slice(1)));
  const earned = atLeastOne(weightedSum(w.members, signed.slice(0, w.members.length)));
  return addF(earned ? frac(w.group) : ZERO, clauseSum(rest, signed.slice(w.members.length)));
}
export const clauseWidth = clause => clause.reduce((n, w) => n + weightWidth(w), 0);
const clauseAdmitted = c => c.length > 0 && c.every(weightWellFormed) && c.every(weightEarnable) && sumAtLeastOne(c.map(weightOuter));
const clausesAdmitted = cs => cs.length > 0 && cs.every(clauseAdmitted);
function clausesAuthorized(cs, signed) {
  if (cs.length === 0) return signed.length === 0;
  const [c, ...rest] = cs;
  const width = clauseWidth(c);
  return atLeastOne(clauseSum(c, signed.slice(0, width))) && clausesAuthorized(rest, signed.slice(width));
}
export function thresholdSatisfied(t, keys, signers) {
  const signed = keys.map(k => signers.includes(k));
  if (t.kind === 'count') return 0 < t.required && t.required <= keys.length && t.required <= signed.filter(x => x).length;
  return t.clauses.length > 0 && t.clauses.reduce((n, c) => n + clauseWidth(c), 0) === keys.length && clausesAdmitted(t.clauses) && clausesAuthorized(t.clauses, signed);
}
export const thresholdAdmitted = t => (t.kind === 'count' ? true : clausesAdmitted(t.clauses));
export const thresholdWidth = t => (t.kind === 'count' ? t.required : t.clauses.reduce((n, c) => n + clauseWidth(c), 0));
const weightsAtMostOne = t => t.kind === 'count' || t.clauses.every(c => c.every(w => (w.key !== undefined ? w.key[0] <= w.key[1] : w.group[0] <= w.group[1] && w.members.every(m => m[0] <= m[1]))));
export const thresholdWellFormed = (t, n) => (t.kind === 'count' ? 1 <= t.required && t.required <= n : thresholdAdmitted(t) && weightsAtMostOne(t) && thresholdWidth(t) === n);

export const rosterRefusal = (keys, t) => {
  if (keys.length === 0) return REFUSALS.emptyRoster;
  if (new Set(keys).size !== keys.length) return REFUSALS.duplicateKey;
  if (!thresholdWellFormed(t, keys.length)) return REFUSALS.thresholdNotWellFormed;
  return null;
};

const prefixOf = (params, aid) => Array.from(aid).slice(0, params.prefixLength).join('');
export const hasPrefix = (name, pre) => name.startsWith(pre);
export const newerThan = (cur, next) => {
  const c = instantOf(cur), n = instantOf(next);
  return c !== null && n !== null && c < n;
};

const evVerifies = (ev, key, datum) => ev.verifies.some(e => e.key === key && equal(e.datum, datum));
const evBurnVerifies = (ev, key, w) => ev.burnVerifies.some(e => e.key === key && equal(e.withdrawal, w));
const evTx = (ev, key) => ev.txSigned.includes(key);
const evWitness = (ev, datum) => ev.witnessSigned.some(d => equal(d, datum));
export const checkpointOf = (view, aid) => view.find(e => e.aid === aid)?.checkpoint ?? null;
export const entryOf = (board, ref) => board.entries.find(e => e.ref === ref) ?? null;
export const withdrawalOf = (e, destination) => ({ ref: e.ref, date: e.datum.date, destination });
const metBy = (c, ok) => thresholdSatisfied(c.threshold, c.keys, c.keys.filter(ok));

export function introductionRefusal(view, writer, ok) {
  const c = checkpointOf(view, writer);
  if (c === null) return REFUSALS.unknownWriter;
  if (!c.live) return REFUSALS.writerNotLive;
  return metBy(c, ok) ? null : REFUSALS.belowThreshold;
}
export const namedKeyRefusal = (ev, key) => (key === null ? REFUSALS.noNamedKey : evTx(ev, key) ? null : REFUSALS.namedKeyDidNotSign);

export function authRefusal(params, ev, view, kind, d) {
  if (kind === 'witnessRecord') {
    if (d.target !== d.writer) return REFUSALS.recordNotOfItsWitness;
    return evWitness(ev, d) ? null : REFUSALS.witnessDidNotSign;
  }
  return params.rule === 'introduction' ? introductionRefusal(view, d.writer, k => evVerifies(ev, k, d)) : namedKeyRefusal(ev, d.key);
}
export function burnAuthRefusal(params, ev, view, e, destination) {
  return params.rule === 'introduction'
    ? introductionRefusal(view, e.datum.writer, k => evBurnVerifies(ev, k, withdrawalOf(e, destination)))
    : namedKeyRefusal(ev, e.datum.key);
}

export function outRefusal(params, ev, view, o) {
  if (o.kind === 'witnessRecord' && !params.witnessRecords) return REFUSALS.witnessRecordsOff;
  if (!hasPrefix(o.name, prefixOf(params, o.datum.target))) return REFUSALS.wrongTokenPrefix;
  if (parseDt(o.datum.date) === null) return REFUSALS.malformedDate;
  if (o.paid !== params.deposit) return REFUSALS.depositNotPaid;
  if (!o.atBoard) return REFUSALS.notAtBoard;
  return authRefusal(params, ev, view, o.kind, o.datum);
}
export function mintRefusal(params, ev, view, outs) {
  for (const o of outs) { const why = outRefusal(params, ev, view, o); if (why !== null) return why; }
  return null;
}
export function updateRefusal(params, ev, view, e, o) {
  if (o.kind !== e.kind) return REFUSALS.kindChanged;
  if (o.name !== e.name) return REFUSALS.tokenChanged;
  if (o.datum.target !== e.datum.target) return REFUSALS.targetChanged;
  if (o.datum.writer !== e.datum.writer || o.datum.key !== e.datum.key) return REFUSALS.writerChanged;
  if (parseDt(o.datum.date) === null) return REFUSALS.malformedDate;
  if (o.paid !== e.deposit) return REFUSALS.depositChanged;
  if (!o.atBoard) return REFUSALS.notAtBoard;
  const why = authRefusal(params, ev, view, e.kind, o.datum);
  if (why !== null) return why;
  return newerThan(e.datum.date, o.datum.date) ? null : REFUSALS.notNewer;
}
export function burnRefusal(params, ev, view, e, bu) {
  if (e.kind === 'witnessRecord') return REFUSALS.witnessRecordBurnOpen;
  if (!bu.tokenBurned) return REFUSALS.tokenKept;
  const why = burnAuthRefusal(params, ev, view, e, bu.destination);
  if (why !== null) return why;
  if (BigInt(bu.donation) !== halfOf(e.deposit)) return REFUSALS.donationNotHalf;
  if (BigInt(bu.toWriter) !== halfOf(e.deposit)) return REFUSALS.writerNotPaidHalf;
  return null;
}

export const halfOf = amount => BigInt(amount) / 2n;
const addEntry = (board, o) => ({ entries: [...board.entries, { ref: board.next, kind: o.kind, name: o.name, datum: o.datum, deposit: o.paid }], next: board.next + 1 });

export function boardStep(params, ev, view, board, move) {
  if (move.kind === 'mint') {
    if (move.outs.length === 0) return { error: REFUSALS.emptyMint };
    need(BigInt(board.next) + BigInt(move.outs.length) <= BigInt(Number.MAX_SAFE_INTEGER), 'board.counter');
    const why = mintRefusal(params, ev, view, move.outs);
    if (why !== null) return { error: why };
    return { ok: move.outs.reduce(addEntry, board) };
  }
  const e = entryOf(board, move.ref);
  if (e === null) return { error: REFUSALS.noSuchEntry };
  if (move.kind === 'update') {
    const why = updateRefusal(params, ev, view, e, move.out);
    if (why !== null) return { error: why };
    return { ok: { entries: board.entries.map(x => (x.ref === move.ref ? { ...x, datum: move.out.datum } : x)), next: board.next } };
  }
  const why = burnRefusal(params, ev, view, e, move.burn);
  if (why !== null) return { error: why };
  return { ok: { entries: board.entries.filter(x => x.ref !== move.ref), next: board.next } };
}

export const ENV_KINDS = ['book', 'rotate', 'retire'];
export function viewApply(view, move) {
  if (move.kind === 'book') return view.some(e => e.aid === move.aid) ? view : [{ aid: move.aid, checkpoint: { keys: move.keys, threshold: move.threshold, live: true } }, ...view];
  if (move.kind === 'rotate') return view.map(e => (e.aid === move.aid ? { aid: e.aid, checkpoint: { keys: move.keys, threshold: move.threshold, live: e.checkpoint.live } } : e));
  return view.map(e => (e.aid === move.aid ? { aid: e.aid, checkpoint: { ...e.checkpoint, live: false } } : e));
}
export const envRefusal = move => (move.kind === 'retire' ? null : rosterRefusal(move.keys, move.threshold));

export function worldStep(params, ev, world, move) {
  if (ENV_KINDS.includes(move.kind)) {
    const why = envRefusal(move);
    return why === null ? { ok: { board: world.board, view: viewApply(world.view, move) } } : { error: why };
  }
  const r = boardStep(params, ev, world.view, world.board, move);
  return r.ok ? { ok: { board: r.ok, view: world.view } } : r;
}

/* ---- shapes ---------------------------------------------------------------- */
const SHAPE = 'invalid-input';
export const isNat = n => Number.isSafeInteger(n) && n >= 0;
const keysOf = o => Object.keys(o).sort().join(',');
const isObj = v => v && typeof v === 'object' && !Array.isArray(v);
const need = (cond, where) => { if (!cond) throw new Error(`${SHAPE}/${where}`); };
export function validateDatum(d, where = 'datum') {
  need(isObj(d) && keysOf(d) === 'date,key,oobi,target,writer', where);
  for (const k of ['date', 'oobi', 'target', 'writer']) need(typeof d[k] === 'string', `${where}.${k}`);
  need(d.key === null || typeof d.key === 'string', `${where}.key`);
}
export function validateOut(o, where = 'out') {
  need(isObj(o) && keysOf(o) === 'atBoard,datum,kind,name,paid', where);
  need(o.kind === 'address' || o.kind === 'witnessRecord', `${where}.kind`);
  need(typeof o.name === 'string' && isNat(o.paid) && o.paid >= 0 && typeof o.atBoard === 'boolean', where);
  validateDatum(o.datum, `${where}.datum`);
}
export function validateThreshold(t, where = 'threshold') {
  need(isObj(t), where);
  if (t.kind === 'count') { need(keysOf(t) === 'kind,required' && isNat(t.required) && t.required >= 0, where); return; }
  need(t.kind === 'weighted' && keysOf(t) === 'clauses,kind' && Array.isArray(t.clauses), where);
  const fr = f => Array.isArray(f) && f.length === 2 && f.every(n => isNat(n) && n >= 0);
  for (const c of t.clauses) {
    need(Array.isArray(c), where);
    for (const w of c) need(isObj(w) && ((keysOf(w) === 'key' && fr(w.key)) || (keysOf(w) === 'group,members' && fr(w.group) && Array.isArray(w.members) && w.members.every(fr))), where);
  }
}
export function validateMove(m) {
  need(isObj(m), 'move');
  if (m.kind === 'mint') { need(keysOf(m) === 'kind,outs' && Array.isArray(m.outs), 'move'); m.outs.forEach((o, i) => validateOut(o, `move.outs[${i}]`)); return; }
  if (m.kind === 'update') { need(keysOf(m) === 'kind,out,ref' && isNat(m.ref), 'move'); validateOut(m.out, 'move.out'); return; }
  if (m.kind === 'burn') {
    need(keysOf(m) === 'burn,kind,ref' && isNat(m.ref) && isObj(m.burn) && keysOf(m.burn) === 'destination,donation,toWriter,tokenBurned', 'move');
    need(typeof m.burn.tokenBurned === 'boolean' && isNat(m.burn.donation) && isNat(m.burn.toWriter) && typeof m.burn.destination === 'string', 'move.burn');
    return;
  }
  if (m.kind === 'retire') { need(keysOf(m) === 'aid,kind' && typeof m.aid === 'string', 'move'); return; }
  need((m.kind === 'book' || m.kind === 'rotate') && keysOf(m) === 'aid,keys,kind,threshold' && typeof m.aid === 'string' && Array.isArray(m.keys) && m.keys.every(isNat), 'move');
  validateThreshold(m.threshold, 'move.threshold');
}
export function validateWorld(w, where = 'world') {
  need(isObj(w) && keysOf(w) === 'board,view', where);
  need(isObj(w.board) && keysOf(w.board) === 'entries,next' && Array.isArray(w.board.entries) && isNat(w.board.next), `${where}.board`);
  need(new Set(w.board.entries.map(e => e.ref)).size === w.board.entries.length && w.board.entries.every(e => e.ref < w.board.next), `${where}.board.refs`);
  w.board.entries.forEach((e, i) => {
    need(isObj(e) && keysOf(e) === 'datum,deposit,kind,name,ref' && isNat(e.ref) && isNat(e.deposit) && typeof e.name === 'string' && (e.kind === 'address' || e.kind === 'witnessRecord'), `${where}.board.entries[${i}]`);
    validateDatum(e.datum, `${where}.board.entries[${i}].datum`);
  });
  need(Array.isArray(w.view), `${where}.view`);
  w.view.forEach((e, i) => {
    need(isObj(e) && keysOf(e) === 'aid,checkpoint' && typeof e.aid === 'string' && isObj(e.checkpoint) && keysOf(e.checkpoint) === 'keys,live,threshold', `${where}.view[${i}]`);
    need(Array.isArray(e.checkpoint.keys) && e.checkpoint.keys.every(isNat) && typeof e.checkpoint.live === 'boolean', `${where}.view[${i}]`);
    validateThreshold(e.checkpoint.threshold, `${where}.view[${i}].threshold`);
  });
}
export function validateParams(p) {
  need(isObj(p) && keysOf(p) === 'deposit,prefixLength,rule,witnessRecords', 'params');
  need((p.rule === 'introduction' || p.rule === 'namedKey') && isNat(p.deposit) && p.deposit >= 0 && p.deposit % 2 === 0 && isNat(p.prefixLength) && p.prefixLength >= 0 && typeof p.witnessRecords === 'boolean', 'params');
}
export function validateEvidence(ev) {
  need(isObj(ev) && keysOf(ev) === 'burnVerifies,txSigned,verifies,witnessSigned', 'evidence');
  for (const e of ev.verifies) { need(isObj(e) && keysOf(e) === 'datum,key' && isNat(e.key), 'evidence.verifies'); validateDatum(e.datum, 'evidence.verifies.datum'); }
  for (const e of ev.burnVerifies) need(isObj(e) && keysOf(e) === 'key,withdrawal' && isNat(e.key) && isObj(e.withdrawal) && keysOf(e.withdrawal) === 'date,destination,ref' && isNat(e.withdrawal.ref) && typeof e.withdrawal.date === 'string' && typeof e.withdrawal.destination === 'string', 'evidence.burnVerifies');
  need(ev.txSigned.every(k => typeof k === 'string'), 'evidence.txSigned');
  ev.witnessSigned.forEach(d => validateDatum(d, 'evidence.witnessSigned'));
}
export const emptyEvidence = () => ({ burnVerifies: [], txSigned: [], verifies: [], witnessSigned: [] });
export const mergeEvidence = (a, b) => ({ burnVerifies: [...a.burnVerifies, ...b.burnVerifies], txSigned: [...a.txSigned, ...b.txSigned], verifies: [...a.verifies, ...b.verifies], witnessSigned: [...a.witnessSigned, ...b.witnessSigned] });
export const normalizeEvidence = ev => ({ burnVerifies: ev?.burnVerifies ?? [], txSigned: ev?.txSigned ?? [], verifies: ev?.verifies ?? [], witnessSigned: ev?.witnessSigned ?? [] });

export function stepWorld(params, ev, world, move) {
  validateParams(params); validateEvidence(ev); validateWorld(world); validateMove(move);
  return worldStep(params, ev, world, move);
}

/* ---- the corpus ------------------------------------------------------------ */
export function resolveCell(corpus, cell) {
  const params = corpus.switches[cell.p], evidence = corpus.evidences[cell.e], world = corpus.worlds[cell.w];
  if (params === undefined || evidence === undefined || world === undefined) throw new Error('table reference out of range');
  const result = cell.r.ok !== undefined ? { ok: corpus.worlds[cell.r.ok] } : cell.r;
  if (cell.r.ok !== undefined && result.ok === undefined) throw new Error('result world out of range');
  return { params, evidence, world, move: cell.m, result };
}

export function checkCell(corpus, cell, where = 'cell') {
  let c;
  try { c = resolveCell(corpus, cell); } catch (e) { return [`${where}: ${e.message}`]; }
  let got;
  try { got = stepWorld(c.params, c.evidence, c.world, c.move); } catch (e) { return [`${where}: ${e.message}`]; }
  return equal(got, c.result) ? [] : [`${where}: result mismatch: core ${canonical(got)} lean ${canonical(c.result)}`];
}

export function checkDates(dates) {
  const reasons = [];
  if (!Array.isArray(dates) || dates.length === 0) return ['dates: empty roster'];
  dates.forEach((row, i) => {
    const d = parseDt(row.text);
    if (!equal(d, row.parse)) reasons.push(`dates[${i}] ${JSON.stringify(row.text)}: parse mismatch: core ${canonical(d)} lean ${canonical(row.parse)}`);
    const t = instantText(row.text);
    if (t !== row.instant) reasons.push(`dates[${i}] ${JSON.stringify(row.text)}: instant mismatch: core ${t} lean ${row.instant}`);
  });
  return reasons;
}

export const storyCells = story => [...story.cells, ...story.forks.flatMap(f => f.cells)];
export const allCells = corpus => [...corpus.grid, ...corpus.stories.flatMap(storyCells)];

export function checkCorpus(corpus) {
  const reasons = [];
  if (!corpus || corpus.schema !== SCHEMA || corpus.version !== VERSION) return { ok: false, reasons: ['schema'], cells: 0 };
  for (const part of ['dates', 'grid', 'stories', 'switches', 'evidences', 'worlds']) if (!Array.isArray(corpus[part]) || corpus[part].length === 0) reasons.push(`${part} census: empty`);
  if (reasons.length) return { ok: false, reasons, cells: 0 };
  reasons.push(...checkDates(corpus.dates));
  let cells = 0;
  corpus.grid.forEach((cell, i) => { cells += 1; reasons.push(...checkCell(corpus, cell, `grid[${i}]`)); });
  for (const story of corpus.stories) {
    story.cells.forEach((cell, i) => { cells += 1; reasons.push(...checkCell(corpus, cell, `story ${story.id}/${i}`)); });
    for (const fork of story.forks) fork.cells.forEach((cell, i) => { cells += 1; reasons.push(...checkCell(corpus, cell, `story ${story.id}/${fork.id}.${i}`)); });
  }
  const names = new Set(allCells(corpus).map(c => c.r.error).filter(Boolean));
  for (const name of REFUSAL_NAMES) if (!names.has(name)) reasons.push(`refusal census: ${name} never refused`);
  return { ok: reasons.length === 0, reasons, cells, dates: corpus.dates.length };
}

/* ---- scenarios: the stories as the page plays them -------------------------- */
export function replayScenario(scenario) {
  const params = scenario.switches;
  let world = { board: { entries: [], next: 0 }, view: scenario.view };
  let evidence = normalizeEvidence(scenario.evidence);
  const trunk = [{ world, evidence }];
  const run = (steps, startWorld, startEvidence) => {
    let w = startWorld, ev = startEvidence;
    return steps.map(step => {
      ev = mergeEvidence(ev, normalizeEvidence(step.evidence));
      const result = stepWorld(params, ev, w, step.move);
      const out = { evidence: ev, world: w, move: step.move, result };
      if (result.ok) w = result.ok;
      return out;
    });
  };
  const trunkCells = run(scenario.steps, world, evidence);
  for (const c of trunkCells) trunk.push({ world: c.result.ok ?? c.world, evidence: c.evidence });
  const forks = scenario.forks.map(f => {
    if (!(f.at >= 0 && f.at <= scenario.steps.length)) throw new Error(`story ${scenario.id}/${f.id}: fork exceeds trunk`);
    const at = trunk[f.at];
    return run(f.steps, at.world, mergeEvidence(at.evidence, normalizeEvidence(f.evidence)));
  });
  return { trunk: trunkCells, forks };
}

export function checkScenario(scenario) {
  const reasons = [];
  let replay;
  try { replay = replayScenario(scenario); } catch (e) { return { ok: false, problems: [e.message] }; }
  const expectOf = (steps, cells, label) => steps.forEach((step, i) => {
    const got = cells[i].result, want = step.expect;
    if (want.ok && !got.ok) reasons.push(`${label}/${i}: expected accepted, refused ${got.error}`);
    if (want.refused && got.error !== want.refused) reasons.push(`${label}/${i}: expected refusal ${want.refused}, got ${canonical(got.ok ? { ok: true } : got)}`);
  });
  expectOf(scenario.steps, replay.trunk, `story ${scenario.id}`);
  scenario.forks.forEach((f, k) => expectOf(f.steps, replay.forks[k], `story ${scenario.id}/${f.id}`));
  return { ok: reasons.length === 0, problems: reasons };
}
