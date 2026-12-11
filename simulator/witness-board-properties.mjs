import { daysInMonth, parseDt, instantOf, instantOfParsed, renderAtOffset, recordRefusal, verifies, entryOf, witnessId, keyOfId, stepFn, REFUSALS, REFUSAL_NAMES, equal, canonical } from './witness-board-core.mjs';

const names = Object.values(REFUSALS);
const isEnter = c => c.action.kind === 'enter';
const present = c => entryOf(c.board, c.action.key) !== null;
const after = c => c.result.ok ?? null;
const validRecord = c => recordRefusal(c.evidence, c.action.key, c.action.record) === null;
const replaced = c => c.board.map(e => (e.key === c.action.key ? { key: c.action.key, record: c.action.record } : e));
const consed = c => [{ key: c.action.key, record: c.action.record }, ...c.board];
const instants = c => {
  const cur = entryOf(c.board, c.action.key);
  return [cur === null ? null : instantOf(cur.dt), instantOf(c.action.record.dt)];
};
const flipOk = c => ({ ...c, result: c.result.ok ? { error: REFUSALS.alreadyOnBoard } : { ok: c.board } });
const sameBoard = c => ({ ...c, result: { ok: c.board } });
const withAfter = (c, board) => ({ ...c, result: { ok: board } });
const changedEntry = (c, patch) => withAfter(c, [{ key: c.action.key, record: { ...c.action.record, ...patch } }, ...c.board.filter(e => e.key !== c.action.key)]);
const earlierThanAll = record => ({ ...record, dt: '0000-01-01T00:00:00.000000+00:00' });

const both = ([a, b]) => a !== null && b !== null;
const later = c => { const t = instants(c); return both(t) && t[0] < t[1]; };
const notLater = c => { const t = instants(c); return both(t) && t[1] <= t[0]; };
const verdict = result => (result.ok ? 'accepted' : result.error);
function alternateText(record) {
  const i = instantOf(record.dt);
  if (i === null) return null;
  for (const offset of [60, -90, 330, 0]) {
    const text = renderAtOffset(i, offset);
    if (text !== null && text !== record.dt && instantOf(text) === i) return text;
  }
  return null;
}

export const STEP_ROWS = [
  { name: 'enter_accepted_exactly_when_key_absent_and_record_valid', ant: isEnter,
    concl: c => (c.result.ok !== undefined) === (!present(c) && validRecord(c)) && (!c.result.ok || equal(c.result.ok, consed(c))),
    fab: flipOk },
  { name: 'enter_on_board_refused', ant: c => isEnter(c) && present(c), concl: c => c.result.error === REFUSALS.alreadyOnBoard, fab: flipOk },
  { name: 'record_is_valid_exactly_when_signed_named_and_dated',
    ant: c => (isEnter(c) && !present(c)) || (!isEnter(c) && present(c)),
    concl: c => {
      const why = recordRefusal(c.evidence, c.action.key, c.action.record);
      const rec = [REFUSALS.badSignature, REFUSALS.otherWitness, REFUSALS.malformedDate];
      const ok = verifies(c.evidence, c.action.key, c.action.record) && c.action.record.eid === witnessId(c.action.key) && parseDt(c.action.record.dt) !== null;
      return (why === null) === ok && (why === null ? !rec.includes(c.result.error) : c.result.error === why);
    }, fab: flipOk },
  { name: 'enter_with_unverified_signature_refused', ant: c => isEnter(c) && !present(c) && !verifies(c.evidence, c.action.key, c.action.record),
    concl: c => c.result.error === REFUSALS.badSignature, fab: flipOk },
  { name: 'enter_naming_another_witness_refused', ant: c => isEnter(c) && !present(c) && verifies(c.evidence, c.action.key, c.action.record) && c.action.record.eid !== witnessId(c.action.key),
    concl: c => c.result.error === REFUSALS.otherWitness, fab: flipOk },
  { name: 'enter_with_malformed_date_refused', ant: c => isEnter(c) && !present(c) && verifies(c.evidence, c.action.key, c.action.record) && c.action.record.eid === witnessId(c.action.key) && parseDt(c.action.record.dt) === null,
    concl: c => c.result.error === REFUSALS.malformedDate, fab: flipOk },
  { name: 'update_off_board_refused', ant: c => !isEnter(c) && !present(c), concl: c => c.result.error === REFUSALS.notOnBoard, fab: flipOk },
  { name: 'newer_instant_replaces', ant: c => !isEnter(c) && present(c) && validRecord(c) && later(c),
    concl: c => equal(c.result.ok, replaced(c)), fab: sameBoard },
  { name: 'older_or_same_instant_refused', ant: c => !isEnter(c) && present(c) && validRecord(c) && notLater(c),
    concl: c => c.result.error === REFUSALS.notNewer, fab: flipOk },
  { name: 'accepted_update_is_valid_and_later', ant: c => !isEnter(c) && c.result.ok !== undefined,
    concl: c => present(c) && validRecord(c) && later(c) && equal(c.result.ok, replaced(c)), fab: sameBoard },
  { name: 'update_with_invalid_record_refused', ant: c => !isEnter(c) && present(c) && !validRecord(c),
    concl: c => c.result.error === recordRefusal(c.evidence, c.action.key, c.action.record), fab: flipOk },
  { name: 'outcome_depends_on_the_instant_only',
    ant: c => alternateText(c.action.record) !== null,
    concl: c => {
      const alt = { ...c.action.record, dt: alternateText(c.action.record) };
      const signed = verifies(c.evidence, c.action.key, c.action.record);
      const evidence = signed ? [...c.evidence, { key: c.action.key, record: alt }] : c.evidence;
      return verdict(stepFn(evidence, c.board, { ...c.action, record: alt })) === verdict(c.result);
    }, fab: flipOk },
  { name: 'other_entries_untouched', ant: c => c.result.ok !== undefined && c.board.some(e => e.key !== c.action.key),
    concl: c => c.board.filter(e => e.key !== c.action.key).every(e => equal(entryOf(c.result.ok, e.key), e.record)),
    fab: c => { const o = c.board.find(e => e.key !== c.action.key); return withAfter(c, c.result.ok.map(e => (e.key === o.key ? { key: e.key, record: { ...e.record, url: e.record.url + 'x' } } : e))); } },
  { name: 'every_accepted_step_is_a_guarded_case', ant: c => c.result.ok !== undefined,
    concl: c => isEnter(c) ? (!present(c) && validRecord(c) && equal(c.result.ok, consed(c)))
      : (present(c) && validRecord(c) && later(c) && equal(c.result.ok, replaced(c))),
    fab: c => withAfter(c, []) },
  { name: 'record_refusal_follows_guard_order', ant: c => (isEnter(c) && !present(c)) || (!isEnter(c) && present(c)),
    concl: c => {
      const k = c.action.key, r = c.action.record;
      const first = !verifies(c.evidence, k, r) ? REFUSALS.badSignature : r.eid !== witnessId(k) ? REFUSALS.otherWitness : parseDt(r.dt) === null ? REFUSALS.malformedDate : null;
      return first === null ? (c.result.error === undefined || c.result.error === REFUSALS.notNewer) : c.result.error === first;
    }, fab: flipOk },
  { name: 'reachable_entry_verified_by_its_key', ant: c => c.result.ok !== undefined,
    concl: c => verifies(c.evidence, c.action.key, entryOf(c.result.ok, c.action.key)), fab: c => changedEntry(c, { signature: 'forged signature' }) },
  { name: 'reachable_entry_describes_its_witness', ant: c => c.result.ok !== undefined,
    concl: c => entryOf(c.result.ok, c.action.key).eid === witnessId(c.action.key), fab: c => changedEntry(c, { eid: 'Bforged' }) },
  { name: 'reachable_entry_date_is_well_formed', ant: c => c.result.ok !== undefined,
    concl: c => parseDt(entryOf(c.result.ok, c.action.key).dt) !== null, fab: c => changedEntry(c, { dt: 'not a date' }) },
  { name: 'reachable_board_has_one_entry_per_key', ant: c => c.result.ok !== undefined,
    concl: c => new Set(c.result.ok.map(e => e.key)).size === c.result.ok.length,
    fab: c => withAfter(c, [{ key: c.action.key, record: c.action.record }, { key: c.action.key, record: c.action.record }, ...c.board]) },
  { name: 'instant_never_decreases_along_a_run', ant: c => c.result.ok !== undefined && c.board.length > 0,
    concl: c => c.board.every(e => { const n = entryOf(c.result.ok, e.key); if (n === null) return false; if (equal(n, e.record)) return true; const a = instantOf(e.record.dt), b = instantOf(n.dt); return a !== null && b !== null && a < b; }),
    fab: c => withAfter(c, c.result.ok.map((e, i) => (i === c.result.ok.findIndex(x => c.board.some(b => b.key === x.key)) ? { key: e.key, record: earlierThanAll(e.record) } : e))) },
];

const PINNED_RANGE = [
  '2026-00-11T10:00:00.000000+00:00', '2026-13-11T10:00:00.000000+00:00', '2026-12-00T10:00:00.000000+00:00',
  '2026-12-32T10:00:00.000000+00:00', '2026-02-30T10:00:00.000000+00:00', '2026-02-29T10:00:00.000000+00:00',
  '1900-02-29T10:00:00.000000+00:00', '2026-12-11T24:00:00.000000+00:00', '2026-12-11T10:60:00.000000+00:00',
  '2026-12-11T10:00:60.000000+00:00', '2026-12-11T10:00:00.000000+24:00', '2026-12-11T10:00:00.000000+00:60'];
const PINNED_RANGE_OK = ['2028-02-29T10:00:00.000000+00:00', '2000-02-29T10:00:00.000000+00:00', '2026-12-31T23:59:59.999999-23:59'];
const PINNED_FORMS = [
  '2026-12-11T10:00:00.000000Z', '2026-12-11t10:00:00.000000+00:00', '2026-12-11T10:00:00.00000+00:00',
  '2026-12-11T10:00:00.0000000+00:00', '2026-12-11T10:00:00+00:00', '2026-12-11 10:00:00.000000+00:00',
  '2026-12-11T10:00:00.000000', '2026-12-11T10:0x:00.000000+00:00', '2026-12-11T10:00:00.000000+0000',
  '2026-12-11T10:00:00.000000*00:00', '2026/12/11T10:00:00.000000+00:00', '2026-12-11T10:00:00.000000+00:00 ', ''];
const isUtc = d => d !== null && d.negative === false && d.offsetHour === 0 && d.offsetMinute === 0;
const inRange = d => d.month >= 1 && d.month <= 12 && d.day >= 1 && d.day <= daysInMonth(d.year, d.month) && d.hour <= 23 && d.minute <= 59 && d.second <= 59 && d.micro < 1000000 && d.offsetHour <= 23 && d.offsetMinute <= 59;

export const STATIC_ROWS = [
  { name: 'unix_epoch_is_719528_days', check: o => ({ exhibited: true, holds: o.instantOf('1970-01-01T00:00:00.000000+00:00') === 719528n * 86400000000n }) },
  { name: 'one_instant_at_two_offsets', check: o => { const a = o.instantOf('2026-12-11T10:00:00.000000+00:00'), b = o.instantOf('2026-12-11T11:00:00.000000+01:00'), c = o.instantOf('2026-12-11T09:00:00.000000-01:00'); return { exhibited: a !== null, holds: a !== null && a === b && a === c }; } },
  { name: 'text_order_and_instant_order_disagree', check: o => {
    const pair = ['2026-12-11T09:30:00.000000-04:00', '2026-12-11T10:00:00.000000+00:00'];
    const a = o.instantOf(pair[0]), b = o.instantOf(pair[1]);
    return { exhibited: true, holds: pair[0] < pair[1] && a !== null && b !== null && b < a };
  } },
  { name: 'text_order_is_instant_order_at_utc', check: o => {
    const utc = o.texts.filter(t => isUtc(o.parseDt(t)));
    let holds = true;
    for (const a of utc) for (const b of utc) if ((a < b) !== (o.instantOf(a) < o.instantOf(b))) holds = false;
    return { exhibited: utc.length >= 2, holds, notes: `${utc.length} texts at +00:00` };
  } },
  { name: 'parsed_date_is_in_range', check: o => {
    const parsed = o.texts.map(t => o.parseDt(t)).filter(d => d !== null);
    return { exhibited: parsed.length > 0, holds: parsed.every(d => inRange(d)), notes: `${parsed.length} parsed` };
  } },
  { name: 'every_range_check_refuses', check: o => ({ exhibited: true, holds: PINNED_RANGE.every(t => o.parseDt(t) === null) && PINNED_RANGE_OK.every(t => o.parseDt(t) !== null) }) },
  { name: 'every_other_form_is_malformed', check: o => ({ exhibited: true, holds: PINNED_FORMS.every(t => o.parseDt(t) === null) }) },
  { name: 'every_refusal_name_is_reachable', check: o => ({ exhibited: true, holds: REFUSAL_NAMES.every(n => o.refusalsSeen.has(n)), notes: `${o.refusalsSeen.size} of ${REFUSAL_NAMES.length} refusal names seen` }) },
  { name: 'witness_identifier_round_trips', check: o => {
    const keys = [...o.keys];
    const holds = keys.every(k => { const id = o.witnessId(k); return id === null || o.keyOfId(id) === k; });
    return { exhibited: keys.length > 0, holds, notes: keys.length + ' keys' };
  } },
  { name: 'observed_witness_identifiers_round_trip', check: o => ({ exhibited: o.observed.length > 0,
    holds: o.observed.every(([k, id]) => o.witnessId(k) === id && o.keyOfId(id) === k), notes: o.observed.length + ' observed witnesses' }) },
  { name: 'key_text_that_is_not_32_hex_bytes_has_no_identifier', check: o => ({ exhibited: true,
    holds: ['18a5738f', '18a5738f8bded1549df33fc09af84b83896a702ffd5985fdd24d37abe47f61da00', '18A5738F8BDED1549DF33FC09AF84B83896A702FFD5985FDD24D37ABE47F61DA',
      '18a5738f8bded1549df33fc09af84b83896a702ffd5985fdd24d37abe47f61dg', ''].every(k => o.witnessId(k) === null) }) },
  { name: 'refusal_names_are_distinct', check: o => ({ exhibited: true, holds: new Set(o.refusalNames).size === o.refusalNames.length && o.refusalNames.length === 6 }) },
];

export const OBSERVED_WITNESSES = [
  [ "392adf92d453adf19c599f8658d8611634ca690283b828c9e0b1377d2db2f992", "BDkq35LUU63xnFmfhljYYRY0ymkCg7goyeCxN30tsvmS" ],
  [ "b9af2d2b759834a1592ebb68934fe20055061b4e737604bbc4b2b6a552b327f0", "BLmvLSt1mDShWS67aJNP4gBVBhtOc3YEu8SytqVSsyfw" ],
  [ "7c73f020d2fe637102103141ed6ac5d108cd2eb6e47a18804320aa3647fe0d97", "BHxz8CDS_mNxAhAxQe1qxdEIzS625HoYgEMgqjZH_g2X" ],
  [ "6609c0f0338f2260b22a4eec663d66c0537a8509addce3236c3fe4df8d97a806", "BGYJwPAzjyJgsipO7GY9ZsBTeoUJrdzjI2w_5N-Nl6gG" ],
  [ "597a9375339f398456e32904eb5452247644ed8d66447798aad990d45a65e768", "BFl6k3UznzmEVuMpBOtUUiR2RO2NZkR3mKrZkNRaZedo" ],
  [ "0c4af6e0777972a23f1290d5015b53ec323ad878bc7d4537ee4cb08cee0bec8a", "BAxK9uB3eXKiPxKQ1QFbU-wyOth4vH1FN-5MsIzuC-yK" ],
  [ "68d2117d12e1fd4907cdf1705d3da11ee3f6b0a731faab7c4c1cb623f03cd5db", "BGjSEX0S4f1JB83xcF09oR7j9rCnMfqrfEwctiPwPNXb" ],
  [ "692b972f25206f67b65647682aab3853daff1129250b1ea74d5659cf627465e1", "BGkrly8lIG9ntlZHaCqrOFPa_xEpJQsep01WWc9idGXh" ],
  [ "fe0104c47e955a2f6481b40c831643b156fcabb3f5d4b5a732ea6ded8183f0a2", "BP4BBMR-lVovZIG0DIMWQ7FW_Kuz9dS1pzLqbe2Bg_Ci" ],
  [ "b3ac7e09ab3d530946a1e844d3e818eca0a72afd35a52bab2680717bff8ee9ba", "BLOsfgmrPVMJRqHoRNPoGOygpyr9NaUrqyaAcXv_jum6" ],
  [ "09bb991d2b15391f648c104e7aff07fab99d4d581a374eb6b156739ba729a014", "BAm7mR0rFTkfZIwQTnr_B_q5nU1YGjdOtrFWc5unKaAU" ],
  [ "18a5738f8bded1549df33fc09af84b83896a702ffd5985fdd24d37abe47f61da", "BBilc4-L3tFUnfM_wJr4S4OJanAv_VmF_dJNN6vkf2Ha" ],
  [ "bb244532275e733159a1aa7294b2320a349d86da956f7d7066444abcf7cdaa4c", "BLskRTInXnMxWaGqcpSyMgo0nYbalW99cGZESrz3zapM" ],
  [ "828abaf070a660d50380ecf84a4be5bb7d3aa3f358f8dad8b8a015864dd987d7", "BIKKuvBwpmDVA4Ds-EpL5bt9OqPzWPja2LigFYZN2YfX" ],
  [ "cdf924df177894847e9c68a639f98ebeed007084e7be3d7f43a86e130b0a8ac4", "BM35JN8XeJSEfpxopjn5jr7tAHCE5749f0OobhMLCorE" ],
  [ "88f5e6ee55d756e46ed031300ee070d25971ac7eed381a04c2ec427307a581cf", "BIj15u5V11bkbtAxMA7gcNJZcax-7TgaBMLsQnMHpYHP" ],
  [ "5dab6535bbf73e085e87184509e38ec3aebc5510bfea6d09ff1896d77b3dfb0c", "BF2rZTW79z4IXocYRQnjjsOuvFUQv-ptCf8Yltd7PfsM" ]
];

export const THEOREM_NAMES = [...STEP_ROWS.map(r => r.name), ...STATIC_ROWS.map(r => r.name)].sort();

export function stepProperties(cell) {
  const out = {};
  for (const row of STEP_ROWS) {
    const exhibited = row.ant(cell);
    out[row.name] = { exhibited, holds: !exhibited || row.concl(cell), by: [row.name] };
  }
  return out;
}

export function realOracle(corpus) {
  const cells = [...corpus.grid, ...corpus.stories.flatMap(s => [...s.cells, ...s.forks.flatMap(f => f.cells)])];
  const keys = new Set(cells.flatMap(c => [c.action.key, ...c.board.map(e => e.key), ...c.evidence.map(e => e.key)]));
  return { witnessId, keyOfId, keys, observed: OBSERVED_WITNESSES, parseDt, instantOf, texts: corpus.dates.map(d => d.text), refusalNames: names,
    refusalsSeen: new Set(cells.map(c => c.result.error).filter(Boolean)) };
}
export function staticProperties(oracle) {
  const out = {};
  for (const row of STATIC_ROWS) out[row.name] = { ...row.check(oracle), by: [row.name] };
  return out;
}

export function allCells(corpus) {
  return [...corpus.grid, ...corpus.stories.flatMap(s => [...s.cells, ...s.forks.flatMap(f => f.cells)])];
}
export function storyCells(story) { return [...story.cells, ...story.forks.flatMap(f => f.cells)]; }
export { canonical };
