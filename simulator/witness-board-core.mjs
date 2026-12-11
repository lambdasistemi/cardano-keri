export const SCHEMA = 'cardano-keri.witness-board.corpus';
export const VERSION = 1;

export const REFUSALS = {
  alreadyOnBoard: 'already on board',
  notOnBoard: 'not on board',
  badSignature: 'signature does not verify',
  otherWitness: 'names another witness',
  malformedDate: 'malformed date',
  notNewer: 'not newer',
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

const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
const keyBytes = key => (typeof key === 'string' && /^[0-9a-f]{64}$/.test(key) ? Array.from({ length: 32 }, (_, i) => parseInt(key.slice(2 * i, 2 * i + 2), 16)) : null);
const encodeGroups = bytes => {
  const out = [];
  for (let i = 0; i + 2 < bytes.length; i += 3) {
    const [x, y, z] = [bytes[i], bytes[i + 1], bytes[i + 2]];
    out.push(Math.floor(x / 4), (x % 4) * 16 + Math.floor(y / 16), (y % 16) * 4 + Math.floor(z / 64), z % 64);
  }
  return out;
};
const decodeGroups = sextets => {
  const out = [];
  for (let i = 0; i + 3 < sextets.length; i += 4) {
    const [a, b, c, d] = sextets.slice(i, i + 4);
    out.push(a * 4 + Math.floor(b / 16), (b % 16) * 16 + Math.floor(c / 4), (c % 4) * 64 + d);
  }
  return out;
};
export function witnessId(key) {
  const bytes = keyBytes(key);
  if (bytes === null) return null;
  return 'B' + encodeGroups([0, ...bytes]).slice(1).map(i => ALPHABET[i]).join('');
}
export function keyOfId(id) {
  if (typeof id !== 'string') return null;
  const c = Array.from(id);
  if (c[0] !== 'B' || c.length !== 44) return null;
  const idx = c.slice(1).map(ch => ALPHABET.indexOf(ch));
  if (idx.some(i => i < 0)) return null;
  const bytes = decodeGroups([0, ...idx]);
  if (bytes[0] !== 0) return null;
  return bytes.slice(1).map(b => b.toString(16).padStart(2, '0')).join('');
}
export const verifies = (evidence, key, record) => evidence.some(e => e.key === key && equal(e.record, record));
export const entryOf = (board, key) => board.find(e => e.key === key)?.record ?? null;

export function recordRefusal(evidence, key, record) {
  if (!verifies(evidence, key, record)) return REFUSALS.badSignature;
  if (witnessId(key) !== record.eid) return REFUSALS.otherWitness;
  if (parseDt(record.dt) === null) return REFUSALS.malformedDate;
  return null;
}

export function newerThan(cur, next) {
  const c = instantOf(cur.dt), n = instantOf(next.dt);
  return c !== null && n !== null && c < n;
}

const SHAPE = 'invalid-input';
export function validateRecord(r, where = 'record') {
  if (!r || typeof r !== 'object' || Array.isArray(r)) throw new Error(`${SHAPE}/${where}`);
  const keys = Object.keys(r).sort().join(',');
  if (keys !== 'dt,eid,scheme,signature,url') throw new Error(`${SHAPE}/${where}: ${keys}`);
  for (const k of ['dt', 'eid', 'scheme', 'signature', 'url']) if (typeof r[k] !== 'string') throw new Error(`${SHAPE}/${where}.${k}`);
}
export function validateAction(a) {
  if (!a || typeof a !== 'object' || Array.isArray(a) || Object.keys(a).sort().join(',') !== 'key,kind,record') throw new Error(`${SHAPE}/action`);
  if (a.kind !== 'enter' && a.kind !== 'update') throw new Error(`${SHAPE}/action.kind`);
  if (typeof a.key !== 'string') throw new Error(`${SHAPE}/action.key`);
  validateRecord(a.record, 'action.record');
}
export function validateBoard(board, where = 'board') {
  if (!Array.isArray(board)) throw new Error(`${SHAPE}/${where}`);
  board.forEach((e, i) => {
    if (!e || typeof e !== 'object' || Object.keys(e).sort().join(',') !== 'key,record' || typeof e.key !== 'string') throw new Error(`${SHAPE}/${where}[${i}]`);
    validateRecord(e.record, `${where}[${i}].record`);
  });
}
export function validateEvidence(evidence) { validateBoard(evidence, 'evidence'); }

export function stepFn(evidence, board, action) {
  validateEvidence(evidence); validateBoard(board); validateAction(action);
  const { kind, key, record } = action;
  if (kind === 'enter') {
    if (entryOf(board, key) !== null) return { error: REFUSALS.alreadyOnBoard };
    const why = recordRefusal(evidence, key, record);
    if (why !== null) return { error: why };
    return { ok: [{ key, record }, ...board] };
  }
  const cur = entryOf(board, key);
  if (cur === null) return { error: REFUSALS.notOnBoard };
  const why = recordRefusal(evidence, key, record);
  if (why !== null) return { error: why };
  if (!newerThan(cur, record)) return { error: REFUSALS.notNewer };
  return { ok: board.map(e => (e.key === key ? { key, record } : e)) };
}

export function checkCell(cell, where = 'cell') {
  const reasons = [];
  let got;
  try { got = stepFn(cell.evidence, cell.board, cell.action); } catch (e) { return [`${where}: ${e.message}`]; }
  if (!equal(got, cell.result)) reasons.push(`${where}: result mismatch: core ${canonical(got)} lean ${canonical(cell.result)}`);
  return reasons;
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

export function checkCorpus(corpus) {
  const reasons = [];
  if (!corpus || corpus.schema !== SCHEMA || corpus.version !== VERSION) return { ok: false, reasons: ['schema'], cells: 0 };
  for (const part of ['dates', 'grid', 'stories']) if (!Array.isArray(corpus[part]) || corpus[part].length === 0) reasons.push(`${part} census: empty`);
  if (reasons.length) return { ok: false, reasons, cells: 0 };
  reasons.push(...checkDates(corpus.dates));
  let cells = 0;
  corpus.grid.forEach((cell, i) => { cells += 1; reasons.push(...checkCell(cell, `grid[${i}]`)); });
  for (const story of corpus.stories) {
    story.cells.forEach((cell, i) => { cells += 1; reasons.push(...checkCell(cell, `story ${story.id}/${i}`)); });
    for (const fork of story.forks) fork.cells.forEach((cell, i) => { cells += 1; reasons.push(...checkCell(cell, `story ${story.id}/${fork.id}.${i}`)); });
  }
  const names = new Set([...corpus.grid, ...corpus.stories.flatMap(s => [...s.cells, ...s.forks.flatMap(f => f.cells)])].map(c => c.result.error).filter(Boolean));
  for (const name of REFUSAL_NAMES) if (!names.has(name)) reasons.push(`refusal census: ${name} never refused`);
  return { ok: reasons.length === 0, reasons, cells, dates: corpus.dates.length };
}

export function replayStory(story, evidenceFor) {
  let board = [];
  const cells = [];
  story.steps.forEach((step, i) => {
    const evidence = evidenceFor(i);
    const result = stepFn(evidence, board, step.action);
    cells.push({ evidence, board, action: step.action, result });
    if (result.ok) board = result.ok;
  });
  return { cells, final: board };
}

export function checkScenario(scenario) {
  const reasons = [];
  const run = (steps, startBoard, evidence, label) => {
    let board = startBoard;
    steps.forEach((step, i) => {
      const result = stepFn(evidence, board, step.action);
      const want = step.expect;
      if (want.ok && !result.ok) reasons.push(`${label}/${i}: expected accepted, refused ${result.error}`);
      if (want.refused && result.error !== want.refused) reasons.push(`${label}/${i}: expected refusal ${want.refused}, got ${canonical(result)}`);
      if (result.ok) board = result.ok;
    });
    return board;
  };
  const trunkBoards = [[]];
  let board = [];
  scenario.steps.forEach(step => {
    const r = stepFn(scenario.evidence, board, step.action);
    if (r.ok) board = r.ok;
    trunkBoards.push(board);
  });
  run(scenario.steps, [], scenario.evidence, `story ${scenario.id}`);
  for (const fork of scenario.forks) {
    if (!(fork.at >= 0 && fork.at <= scenario.steps.length)) { reasons.push(`story ${scenario.id}/${fork.id}: fork exceeds trunk`); continue; }
    run(fork.steps, trunkBoards[fork.at], [...scenario.evidence, ...(fork.evidence ?? [])], `story ${scenario.id}/${fork.id}`);
  }
  return { ok: reasons.length === 0, problems: reasons };
}
