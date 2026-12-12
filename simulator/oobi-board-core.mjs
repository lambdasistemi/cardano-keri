export const SCHEMA = 'cardano-keri.oobi-board.corpus';
export const VERSION = 2;

export const REFUSALS = {
  witnessRecordsOff: 'witness records are off',
  wrongTokenPrefix: 'token name does not start with the target prefix',
  malformedDate: 'malformed date',
  depositNotPaid: 'deposit not paid',
  notAtBoard: 'output not at the board address',
  writerDidNotSign: 'the writer key did not sign',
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
  writerHalfElsewhere: "the writer's half is not paid to the writer key",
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

const prefixOf = (params, aid) => Array.from(aid).slice(0, params.prefixLength).join('');
export const hasPrefix = (name, pre) => name.startsWith(pre);
export const newerThan = (cur, next) => {
  const c = instantOf(cur), n = instantOf(next);
  return c !== null && n !== null && c < n;
};

const evTx = (ev, key) => ev.txSigned.includes(key);
const evWitness = (ev, datum) => ev.witnessSigned.some(d => equal(d, datum));
export const entryOf = (board, ref) => board.entries.find(e => e.ref === ref) ?? null;

export function authRefusal(ev, kind, d) {
  if (kind === 'witnessRecord') {
    if (d.target !== d.writer) return REFUSALS.recordNotOfItsWitness;
    return evWitness(ev, d) ? null : REFUSALS.witnessDidNotSign;
  }
  return evTx(ev, d.writer) ? null : REFUSALS.writerDidNotSign;
}

export function outRefusal(params, ev, o) {
  if (o.kind === 'witnessRecord' && !params.witnessRecords) return REFUSALS.witnessRecordsOff;
  if (!hasPrefix(o.name, prefixOf(params, o.datum.target))) return REFUSALS.wrongTokenPrefix;
  if (parseDt(o.datum.date) === null) return REFUSALS.malformedDate;
  if (o.paid !== params.deposit) return REFUSALS.depositNotPaid;
  if (!o.atBoard) return REFUSALS.notAtBoard;
  return authRefusal(ev, o.kind, o.datum);
}
export function mintRefusal(params, ev, outs) {
  for (const o of outs) { const why = outRefusal(params, ev, o); if (why !== null) return why; }
  return null;
}
export function updateRefusal(ev, e, o) {
  if (o.kind !== e.kind) return REFUSALS.kindChanged;
  if (o.name !== e.name) return REFUSALS.tokenChanged;
  if (o.datum.target !== e.datum.target) return REFUSALS.targetChanged;
  if (o.datum.writer !== e.datum.writer) return REFUSALS.writerChanged;
  if (parseDt(o.datum.date) === null) return REFUSALS.malformedDate;
  if (o.paid !== e.deposit) return REFUSALS.depositChanged;
  if (!o.atBoard) return REFUSALS.notAtBoard;
  const why = authRefusal(ev, e.kind, o.datum);
  if (why !== null) return why;
  return newerThan(e.datum.date, o.datum.date) ? null : REFUSALS.notNewer;
}
export function burnRefusal(ev, e, bu) {
  if (e.kind === 'witnessRecord') return REFUSALS.witnessRecordBurnOpen;
  if (!bu.tokenBurned) return REFUSALS.tokenKept;
  if (!evTx(ev, e.datum.writer)) return REFUSALS.writerDidNotSign;
  if (BigInt(bu.donation) !== halfOf(e.deposit)) return REFUSALS.donationNotHalf;
  if (BigInt(bu.toWriter) !== halfOf(e.deposit)) return REFUSALS.writerNotPaidHalf;
  if (bu.destination !== e.datum.writer) return REFUSALS.writerHalfElsewhere;
  return null;
}

export const halfOf = amount => BigInt(amount) / 2n;
const addEntry = (board, o) => ({ entries: [...board.entries, { ref: board.next, kind: o.kind, name: o.name, datum: o.datum, deposit: o.paid }], next: board.next + 1 });

export function boardStep(params, ev, board, move) {
  if (move.kind === 'mint') {
    if (move.outs.length === 0) return { error: REFUSALS.emptyMint };
    need(BigInt(board.next) + BigInt(move.outs.length) <= BigInt(Number.MAX_SAFE_INTEGER), 'board.counter');
    const why = mintRefusal(params, ev, move.outs);
    if (why !== null) return { error: why };
    return { ok: move.outs.reduce(addEntry, board) };
  }
  const e = entryOf(board, move.ref);
  if (e === null) return { error: REFUSALS.noSuchEntry };
  if (move.kind === 'update') {
    const why = updateRefusal(ev, e, move.out);
    if (why !== null) return { error: why };
    return { ok: { entries: board.entries.map(x => (x.ref === move.ref ? { ...x, datum: move.out.datum } : x)), next: board.next } };
  }
  const why = burnRefusal(ev, e, move.burn);
  if (why !== null) return { error: why };
  return { ok: { entries: board.entries.filter(x => x.ref !== move.ref), next: board.next } };
}

/* ---- shapes ---------------------------------------------------------------- */
const SHAPE = 'invalid-input';
export const isNat = n => Number.isSafeInteger(n) && n >= 0;
const keysOf = o => Object.keys(o).sort().join(',');
const isObj = v => v && typeof v === 'object' && !Array.isArray(v);
const need = (cond, where) => { if (!cond) throw new Error(`${SHAPE}/${where}`); };
export function validateDatum(d, where = 'datum') {
  need(isObj(d) && keysOf(d) === 'date,oobi,target,writer', where);
  for (const k of ['date', 'oobi', 'target', 'writer']) need(typeof d[k] === 'string', `${where}.${k}`);
}
export function validateOut(o, where = 'out') {
  need(isObj(o) && keysOf(o) === 'atBoard,datum,kind,name,paid', where);
  need(o.kind === 'address' || o.kind === 'witnessRecord', `${where}.kind`);
  need(typeof o.name === 'string' && isNat(o.paid) && o.paid >= 0 && typeof o.atBoard === 'boolean', where);
  validateDatum(o.datum, `${where}.datum`);
}
export function validateMove(m) {
  need(isObj(m), 'move');
  if (m.kind === 'mint') { need(keysOf(m) === 'kind,outs' && Array.isArray(m.outs), 'move'); m.outs.forEach((o, i) => validateOut(o, `move.outs[${i}]`)); return; }
  if (m.kind === 'update') { need(keysOf(m) === 'kind,out,ref' && isNat(m.ref), 'move'); validateOut(m.out, 'move.out'); return; }
  need(m.kind === 'burn', 'move.kind');
  need(keysOf(m) === 'burn,kind,ref' && isNat(m.ref) && isObj(m.burn) && keysOf(m.burn) === 'destination,donation,toWriter,tokenBurned', 'move');
  need(typeof m.burn.tokenBurned === 'boolean' && isNat(m.burn.donation) && isNat(m.burn.toWriter) && typeof m.burn.destination === 'string', 'move.burn');
}
export function validateBoard(b, where = 'board') {
  need(isObj(b) && keysOf(b) === 'entries,next' && Array.isArray(b.entries) && isNat(b.next), where);
  need(new Set(b.entries.map(e => e.ref)).size === b.entries.length && b.entries.every(e => e.ref < b.next), `${where}.refs`);
  b.entries.forEach((e, i) => {
    need(isObj(e) && keysOf(e) === 'datum,deposit,kind,name,ref' && isNat(e.ref) && isNat(e.deposit) && typeof e.name === 'string' && (e.kind === 'address' || e.kind === 'witnessRecord'), `${where}.entries[${i}]`);
    validateDatum(e.datum, `${where}.entries[${i}].datum`);
  });
}
export function validateParams(p) {
  need(isObj(p) && keysOf(p) === 'deposit,prefixLength,witnessRecords', 'params');
  need(isNat(p.deposit) && p.deposit >= 0 && p.deposit % 2 === 0 && isNat(p.prefixLength) && p.prefixLength >= 0 && typeof p.witnessRecords === 'boolean', 'params');
}
export function validateEvidence(ev) {
  need(isObj(ev) && keysOf(ev) === 'txSigned,witnessSigned', 'evidence');
  need(Array.isArray(ev.txSigned) && ev.txSigned.every(k => typeof k === 'string'), 'evidence.txSigned');
  need(Array.isArray(ev.witnessSigned), 'evidence.witnessSigned');
  ev.witnessSigned.forEach(d => validateDatum(d, 'evidence.witnessSigned'));
}
export const emptyEvidence = () => ({ txSigned: [], witnessSigned: [] });
export const mergeEvidence = (a, b) => ({ txSigned: [...a.txSigned, ...b.txSigned], witnessSigned: [...a.witnessSigned, ...b.witnessSigned] });
export const normalizeEvidence = ev => ({ txSigned: ev?.txSigned ?? [], witnessSigned: ev?.witnessSigned ?? [] });

export function stepBoard(params, ev, board, move) {
  validateParams(params); validateEvidence(ev); validateBoard(board); validateMove(move);
  return boardStep(params, ev, board, move);
}

/* ---- the corpus ------------------------------------------------------------ */
export function resolveCell(corpus, cell) {
  const params = corpus.switches[cell.p], evidence = corpus.evidences[cell.e], board = corpus.boards[cell.b];
  if (params === undefined || evidence === undefined || board === undefined) throw new Error('table reference out of range');
  const result = cell.r.ok !== undefined ? { ok: corpus.boards[cell.r.ok] } : cell.r;
  if (cell.r.ok !== undefined && result.ok === undefined) throw new Error('result board out of range');
  return { params, evidence, board, move: cell.m, result };
}

export function checkCell(corpus, cell, where = 'cell') {
  let c;
  try { c = resolveCell(corpus, cell); } catch (e) { return [`${where}: ${e.message}`]; }
  let got;
  try { got = stepBoard(c.params, c.evidence, c.board, c.move); } catch (e) { return [`${where}: ${e.message}`]; }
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
  for (const part of ['dates', 'grid', 'stories', 'switches', 'evidences', 'boards']) if (!Array.isArray(corpus[part]) || corpus[part].length === 0) reasons.push(`${part} census: empty`);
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
  const base = normalizeEvidence(scenario.evidence);
  const empty = { entries: [], next: 0 };
  const trunk = [{ board: empty }];
  const run = (steps, startBoard, startEvidence) => {
    let b = startBoard;
    return steps.map(step => {
      const evidence = mergeEvidence(startEvidence, normalizeEvidence(step.evidence));
      const result = stepBoard(params, evidence, b, step.move);
      const out = { evidence, board: b, move: step.move, result };
      if (result.ok) b = result.ok;
      return out;
    });
  };
  const trunkCells = run(scenario.steps, empty, base);
  for (const c of trunkCells) trunk.push({ board: c.result.ok ?? c.board });
  const forks = scenario.forks.map(f => {
    if (!(f.at >= 0 && f.at <= scenario.steps.length)) throw new Error(`story ${scenario.id}/${f.id}: fork exceeds trunk`);
    return run(f.steps, trunk[f.at].board, mergeEvidence(base, normalizeEvidence(f.evidence)));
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
