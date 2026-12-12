import {
  REFUSALS, canonical, equal, parseDt, instantOf, instantText, renderAtOffset, hasPrefix, newerThan, entryOf, authRefusal, outRefusal, updateRefusal, burnRefusal,
  stepBoard, resolveCell, allCells, storyCells, normalizeEvidence,
} from './oobi-board-core.mjs';

const prefixOf = (p, aid) => Array.from(aid).slice(0, p.prefixLength).join('');
const AUTH_NAMES = [REFUSALS.writerDidNotSign, REFUSALS.recordNotOfItsWitness, REFUSALS.witnessDidNotSign];
const isMint = c => c.move.kind === 'mint';
const isUpdate = c => c.move.kind === 'update';
const isBurn = c => c.move.kind === 'burn';
const single = c => isMint(c) && c.move.outs.length === 1;
const acc = c => c.result.ok !== undefined;
const err = c => c.result.error;
const live = c => (isUpdate(c) || isBurn(c) ? entryOf(c.board, c.move.ref) : null);
const after = c => c.result.ok;
const withResult = (c, result) => ({ ...c, result });
const flip = c => (acc(c) ? withResult(c, { error: REFUSALS.emptyMint }) : withResult(c, { ok: c.board }));
const half = n => BigInt(n) / 2n;
const outStructure = (p, o) => (o.kind !== 'witnessRecord' || p.witnessRecords) && hasPrefix(o.name, prefixOf(p, o.datum.target)) && parseDt(o.datum.date) !== null && o.paid === p.deposit && o.atBoard;
const ownerCheck = (c, kind, d) => (kind === 'witnessRecord' ? d.target === d.writer && c.evidence.witnessSigned.some(x => equal(x, d)) : c.evidence.txSigned.includes(d.writer));
const burnSigned = (c, e) => e.kind === 'address' && c.evidence.txSigned.includes(e.datum.writer);
const fixedFields = (e, o) => o.kind === e.kind && o.name === e.name && o.datum.target === e.datum.target && o.datum.writer === e.datum.writer;
const withEntries = (b, f) => ({ ...b, entries: f(b.entries) });
const touchedRefs = c => (isMint(c) ? c.move.outs.map((_, i) => Number(BigInt(c.board.next) + BigInt(i))) : [c.move.ref]);
const prefixOK = (p, e) => hasPrefix(e.name, prefixOf(p, e.datum.target));

const refusalRow = (name, ant, why, extra = {}) => ({ name, ant, concl: c => err(c) === why, fab: flip, ...extra });

export const STEP_ROWS = [
  { name: 'writer_is_authenticated_exactly_when_its_key_signs',
    ant: c => (acc(c) || AUTH_NAMES.includes(err(c))),
    concl: c => {
      const flags = isMint(c) ? c.move.outs.map(o => ownerCheck(c, o.kind, o.datum)) : isUpdate(c) ? [ownerCheck(c, live(c).kind, c.move.out.datum)] : [burnSigned(c, live(c))];
      return acc(c) ? flags.every(x => x) : flags.some(x => !x);
    },
    fab: flip },
  { name: 'reachable_entry_found_by_its_target', ant: c => c.board.entries.length > 0, concl: c => c.board.entries.every(e => prefixOK(c.params, e)),
    fab: c => ({ ...c, board: withEntries(c.board, es => es.map((e, i) => (i === 0 ? { ...e, name: 'ZZZZZZ-x' } : e))) }) },
  { name: 'reachable_entry_date_is_well_formed', ant: c => c.board.entries.length > 0, concl: c => c.board.entries.every(e => parseDt(e.datum.date) !== null),
    fab: c => ({ ...c, board: withEntries(c.board, es => es.map((e, i) => (i === 0 ? { ...e, datum: { ...e.datum, date: 'yesterday' } } : e))) }) },
  { name: 'reachable_entry_holds_the_deposit', ant: c => c.board.entries.length > 0, concl: c => c.board.entries.every(e => e.deposit === c.params.deposit),
    fab: c => ({ ...c, board: withEntries(c.board, es => es.map((e, i) => (i === 0 ? { ...e, deposit: e.deposit + 2 } : e))) }) },
  { name: 'reachable_entries_have_distinct_identities', ant: c => c.board.entries.length > 1,
    concl: c => new Set(c.board.entries.map(e => e.ref)).size === c.board.entries.length && c.board.entries.every(e => e.ref < c.board.next),
    fab: c => ({ ...c, board: withEntries(c.board, es => es.map(e => ({ ...e, ref: 0 }))) }) },
  { name: 'reachable_witness_record_only_when_switched_on', ant: c => c.board.entries.some(e => e.kind === 'witnessRecord'),
    concl: c => c.params.witnessRecords && c.board.entries.filter(e => e.kind === 'witnessRecord').every(e => e.datum.target === e.datum.writer),
    fab: c => ({ ...c, params: { ...c.params, witnessRecords: false } }) },
  { name: 'accepted_step_names_an_authenticated_writer', ant: c => acc(c),
    concl: c => (isMint(c) ? c.move.outs.every(o => ownerCheck(c, o.kind, o.datum)) : isUpdate(c) ? ownerCheck(c, live(c).kind, c.move.out.datum) : burnSigned(c, live(c)) && c.move.burn.destination === live(c).datum.writer),
    fab: c => ({ ...c, evidence: normalizeEvidence({}) }) },
  { name: 'mint_accepted_exactly_when_every_output_is_valid', ant: isMint,
    concl: c => acc(c) === (c.move.outs.length > 0 && c.move.outs.every(o => outRefusal(c.params, c.evidence, o) === null)) && (!acc(c) || equal(after(c).entries, [...c.board.entries, ...c.move.outs.map((o, i) => ({ ref: c.board.next + i, kind: o.kind, name: o.name, datum: o.datum, deposit: o.paid }))])),
    fab: flip },
  { name: 'output_is_valid_exactly_when_every_check_holds', ant: single,
    concl: c => (acc(c) === (outStructure(c.params, c.move.outs[0]) && ownerCheck(c, c.move.outs[0].kind, c.move.outs[0].datum))) && ((outRefusal(c.params, c.evidence, c.move.outs[0]) === null) === acc(c)),
    fab: flip },
  { name: 'mint_adds_exactly_its_outputs', ant: c => isMint(c) && acc(c),
    concl: c => BigInt(after(c).next) === BigInt(c.board.next) + BigInt(c.move.outs.length) && after(c).entries.length === c.board.entries.length + c.move.outs.length && equal(after(c).entries.slice(0, c.board.entries.length), c.board.entries) && after(c).entries.slice(c.board.entries.length).every((e, i) => e.ref === c.board.next + i && equal(e.datum, c.move.outs[i].datum) && e.name === c.move.outs[i].name && e.kind === c.move.outs[i].kind && e.deposit === c.move.outs[i].paid),
    fab: c => withResult(c, { ok: { ...after(c), entries: after(c).entries.slice(0, -1) } }) },
  { name: 'mint_is_all_or_nothing', ant: c => isMint(c) && c.move.outs.length > 1 && c.move.outs.some(o => outRefusal(c.params, c.evidence, o) !== null),
    concl: c => !acc(c), fab: c => withResult(c, { ok: c.board }) },
  refusalRow('mint_of_nothing_refused', c => isMint(c) && c.move.outs.length === 0, REFUSALS.emptyMint),
  refusalRow('mint_with_wrong_token_prefix_refused', c => single(c) && (c.move.outs[0].kind !== 'witnessRecord' || c.params.witnessRecords) && !hasPrefix(c.move.outs[0].name, prefixOf(c.params, c.move.outs[0].datum.target)), REFUSALS.wrongTokenPrefix),
  refusalRow('mint_with_malformed_date_refused', c => single(c) && (c.move.outs[0].kind !== 'witnessRecord' || c.params.witnessRecords) && hasPrefix(c.move.outs[0].name, prefixOf(c.params, c.move.outs[0].datum.target)) && parseDt(c.move.outs[0].datum.date) === null, REFUSALS.malformedDate),
  refusalRow('mint_without_the_deposit_refused', c => single(c) && (c.move.outs[0].kind !== 'witnessRecord' || c.params.witnessRecords) && hasPrefix(c.move.outs[0].name, prefixOf(c.params, c.move.outs[0].datum.target)) && parseDt(c.move.outs[0].datum.date) !== null && c.move.outs[0].paid !== c.params.deposit, REFUSALS.depositNotPaid),
  refusalRow('mint_off_the_board_address_refused', c => single(c) && (c.move.outs[0].kind !== 'witnessRecord' || c.params.witnessRecords) && hasPrefix(c.move.outs[0].name, prefixOf(c.params, c.move.outs[0].datum.target)) && parseDt(c.move.outs[0].datum.date) !== null && c.move.outs[0].paid === c.params.deposit && !c.move.outs[0].atBoard, REFUSALS.notAtBoard),
  { name: 'mint_by_an_unauthenticated_writer_refused', ant: c => single(c) && outStructure(c.params, c.move.outs[0]) && !ownerCheck(c, c.move.outs[0].kind, c.move.outs[0].datum),
    concl: c => AUTH_NAMES.includes(err(c)), fab: flip },
  refusalRow('mint_not_signed_by_the_writer_key_refused', c => single(c) && c.move.outs[0].kind === 'address' && outStructure(c.params, c.move.outs[0]) && !c.evidence.txSigned.includes(c.move.outs[0].datum.writer), REFUSALS.writerDidNotSign),
  refusalRow('witness_record_refused_when_switched_off', c => single(c) && c.move.outs[0].kind === 'witnessRecord' && !c.params.witnessRecords, REFUSALS.witnessRecordsOff),
  { name: 'anyone_posts_a_signed_witness_record', ant: c => single(c) && c.move.outs[0].kind === 'witnessRecord' && c.params.witnessRecords && c.move.outs[0].datum.target === c.move.outs[0].datum.writer && c.evidence.witnessSigned.some(d => equal(d, c.move.outs[0].datum)) && outStructure(c.params, c.move.outs[0]),
    concl: acc, fab: flip },
  { name: 'two_entries_for_one_pair_live_side_by_side', ant: c => isMint(c) && acc(c) && c.move.outs.length >= 2 && equal(c.move.outs[0].datum.target, c.move.outs[1].datum.target) && c.move.outs[0].datum.writer === c.move.outs[1].datum.writer && c.move.outs[0].name === c.move.outs[1].name,
    concl: c => { const n = c.board.next, a = entryOf(after(c), n), b = entryOf(after(c), n + 1); return a !== null && b !== null && a.ref !== b.ref && a.name === b.name && a.datum.target === b.datum.target && a.datum.writer === b.datum.writer; },
    fab: c => withResult(c, { ok: { ...after(c), entries: after(c).entries.filter(e => e.ref !== c.board.next + 1) } }) },
  { name: 'update_is_valid_exactly_when_every_check_holds', ant: c => isUpdate(c) && live(c) !== null,
    concl: c => { const e = live(c), o = c.move.out; return acc(c) === (fixedFields(e, o) && parseDt(o.datum.date) !== null && o.paid === e.deposit && o.atBoard && ownerCheck(c, e.kind, o.datum) && newerThan(e.datum.date, o.datum.date)) && (updateRefusal(c.evidence, e, o) === null) === acc(c); },
    fab: flip },
  { name: 'update_accepted_exactly_when_the_entry_is_live_and_every_check_holds', ant: isUpdate,
    concl: c => { const e = live(c); return acc(c) === (e !== null && updateRefusal(c.evidence, e, c.move.out) === null) && (!acc(c) || equal(after(c).entries.find(x => x.ref === c.move.ref).datum, c.move.out.datum)); },
    fab: flip },
  refusalRow('update_of_a_missing_entry_refused', c => isUpdate(c) && live(c) === null, REFUSALS.noSuchEntry),
  { name: 'later_instant_replaces', ant: c => isUpdate(c) && live(c) !== null && fixedFields(live(c), c.move.out) && c.move.out.paid === live(c).deposit && c.move.out.atBoard && ownerCheck(c, live(c).kind, c.move.out.datum) && newerThan(live(c).datum.date, c.move.out.datum.date),
    concl: c => acc(c) && equal(entryOf(after(c), c.move.ref).datum, c.move.out.datum), fab: flip },
  refusalRow('older_or_same_instant_refused', c => isUpdate(c) && live(c) !== null && fixedFields(live(c), c.move.out) && parseDt(c.move.out.datum.date) !== null && c.move.out.paid === live(c).deposit && c.move.out.atBoard && ownerCheck(c, live(c).kind, c.move.out.datum) && !newerThan(live(c).datum.date, c.move.out.datum.date), REFUSALS.notNewer),
  { name: 'update_by_an_unauthenticated_writer_refused', ant: c => isUpdate(c) && live(c) !== null && fixedFields(live(c), c.move.out) && parseDt(c.move.out.datum.date) !== null && c.move.out.paid === live(c).deposit && c.move.out.atBoard && !ownerCheck(c, live(c).kind, c.move.out.datum),
    concl: c => AUTH_NAMES.includes(err(c)), fab: flip },
  refusalRow('update_signed_by_another_key_refused', c => isUpdate(c) && live(c) !== null && live(c).kind === 'address' && fixedFields(live(c), c.move.out) && parseDt(c.move.out.datum.date) !== null && c.move.out.paid === live(c).deposit && c.move.out.atBoard && !c.evidence.txSigned.includes(live(c).datum.writer), REFUSALS.writerDidNotSign),
  { name: 'update_cannot_change_target_or_writer', ant: c => isUpdate(c) && live(c) !== null && c.move.out.kind === live(c).kind && c.move.out.name === live(c).name && !(c.move.out.datum.target === live(c).datum.target && c.move.out.datum.writer === live(c).datum.writer),
    concl: c => err(c) === REFUSALS.targetChanged || err(c) === REFUSALS.writerChanged, fab: flip },
  { name: 'accepted_update_keeps_what_is_fixed_and_moves_the_instant', ant: c => isUpdate(c) && acc(c),
    concl: c => { const e = live(c), e2 = entryOf(after(c), c.move.ref); return e2 !== null && e2.ref === e.ref && e2.kind === e.kind && e2.name === e.name && e2.datum.target === e.datum.target && e2.datum.writer === e.datum.writer && e2.deposit === e.deposit && instantOf(e.datum.date) < instantOf(e2.datum.date); },
    fab: c => withResult(c, { ok: withEntries(after(c), es => es.map(e => (e.ref === c.move.ref ? { ...e, deposit: e.deposit + 2 } : e))) }) },
  { name: 'outcome_depends_on_the_instant_only', ant: c => (single(c) || isUpdate(c)) && alternateText(isMint(c) ? c.move.outs[0].datum.date : c.move.out.datum.date) !== null,
    concl: c => {
      const o = isMint(c) ? c.move.outs[0] : c.move.out, alt = alternateText(o.datum.date);
      const d2 = { ...o.datum, date: alt }, o2 = { ...o, datum: d2 };
      const ev = { ...c.evidence, witnessSigned: [...c.evidence.witnessSigned, ...c.evidence.witnessSigned.filter(d => equal(d, o.datum)).map(() => d2)] };
      const move = isMint(c) ? { kind: 'mint', outs: [o2] } : { ...c.move, out: o2 };
      const r2 = stepBoard(c.params, ev, c.board, move);
      return (r2.ok !== undefined) === acc(c) && r2.error === err(c);
    }, fab: flip },
  { name: 'burn_accepted_exactly_when_the_writer_key_signs_and_the_split_is_even', ant: isBurn,
    concl: c => { const e = live(c); const b = c.move.burn; return acc(c) === (e !== null && e.kind === 'address' && b.tokenBurned && burnSigned(c, e) && BigInt(b.donation) === half(e.deposit) && BigInt(b.toWriter) === half(e.deposit) && b.destination === e.datum.writer) && (!acc(c) || entryOf(after(c), c.move.ref) === null); },
    fab: flip },
  { name: 'burn_splits_the_deposit_in_half', ant: c => isBurn(c) && acc(c), concl: c => BigInt(c.move.burn.donation) === half(live(c).deposit) && BigInt(c.move.burn.toWriter) === half(live(c).deposit) && c.move.burn.destination === live(c).datum.writer,
    fab: c => ({ ...c, move: { ...c.move, burn: { ...c.move.burn, toWriter: c.move.burn.toWriter + 1 } } }) },
  { name: 'burn_pays_out_exactly_the_deposit', ant: c => isBurn(c) && acc(c), concl: c => BigInt(c.move.burn.donation) + BigInt(c.move.burn.toWriter) === BigInt(c.params.deposit),
    fab: c => ({ ...c, move: { ...c.move, burn: { ...c.move.burn, donation: c.move.burn.donation - 2 } } }) },
  refusalRow('burn_that_keeps_the_token_refused', c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && !c.move.burn.tokenBurned, REFUSALS.tokenKept),
  refusalRow('burn_with_the_donation_not_half_refused', c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && c.move.burn.tokenBurned && burnSigned(c, live(c)) && BigInt(c.move.burn.donation) !== half(live(c).deposit), REFUSALS.donationNotHalf),
  refusalRow('burn_paying_the_writer_other_than_half_refused', c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && c.move.burn.tokenBurned && burnSigned(c, live(c)) && BigInt(c.move.burn.donation) === half(live(c).deposit) && BigInt(c.move.burn.toWriter) !== half(live(c).deposit), REFUSALS.writerNotPaidHalf),
  { name: 'burn_by_someone_else_refused', ant: c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && c.move.burn.tokenBurned && !burnSigned(c, live(c)),
    concl: c => err(c) === REFUSALS.writerDidNotSign, fab: flip },
  refusalRow('burn_paying_the_writer_half_elsewhere_refused', c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && c.move.burn.tokenBurned && burnSigned(c, live(c)) && BigInt(c.move.burn.donation) === half(live(c).deposit) && BigInt(c.move.burn.toWriter) === half(live(c).deposit) && c.move.burn.destination !== live(c).datum.writer, REFUSALS.writerHalfElsewhere),
  { name: 'burn_reads_only_the_transaction_signatures', ant: isBurn,
    concl: c => { const r2 = stepBoard(c.params, { ...c.evidence, witnessSigned: c.board.entries.map(e => e.datum) }, c.board, c.move); return equal(r2, c.result); },
    fab: c => withResult(c, acc(c) ? { error: REFUSALS.tokenKept } : { ok: c.board }) },
  refusalRow('burn_of_a_witness_record_refused', c => isBurn(c) && live(c) !== null && live(c).kind === 'witnessRecord', REFUSALS.witnessRecordBurnOpen),
  refusalRow('burn_of_a_missing_entry_refused', c => isBurn(c) && live(c) === null, REFUSALS.noSuchEntry),
  { name: 'burned_entry_is_gone', ant: c => isBurn(c) && acc(c), concl: c => entryOf(after(c), c.move.ref) === null, fab: c => withResult(c, { ok: c.board }) },
  { name: 'other_entries_untouched', ant: c => acc(c),
    concl: c => { const t = touchedRefs(c); const keep = es => es.filter(e => !t.includes(e.ref)); return equal(keep(c.board.entries), keep(after(c).entries)); },
    fab: c => withResult(c, { ok: withEntries(after(c), es => es.map((e, i) => (!touchedRefs(c).includes(e.ref) && i === 0 ? { ...e, name: e.name + 'x' } : e))) }) },
  { name: 'instant_never_decreases_along_a_run', ant: c => isUpdate(c) && acc(c),
    concl: c => { const e = live(c), e2 = entryOf(after(c), e.ref); return instantOf(e2.datum.date) > instantOf(e.datum.date); },
    fab: c => withResult(c, { ok: withEntries(after(c), es => es.map(e => (e.ref === c.move.ref ? { ...e, datum: { ...e.datum, date: live(c).datum.date } } : e))) }) },
  { name: 'every_accepted_step_is_a_guarded_case', ant: c => acc(c),
    concl: c => (isMint(c) ? c.move.outs.length > 0 && c.move.outs.every(o => outRefusal(c.params, c.evidence, o) === null) : isUpdate(c) ? live(c) !== null && updateRefusal(c.evidence, live(c), c.move.out) === null && newerThan(live(c).datum.date, c.move.out.datum.date) : live(c) !== null && burnRefusal(c.evidence, live(c), c.move.burn) === null && live(c).kind === 'address'),
    fab: c => ({ ...c, move: isMint(c) ? { ...c.move, outs: [] } : c.move, evidence: normalizeEvidence({}) }) },
  { name: 'output_refusal_follows_guard_order', ant: c => isMint(c) && c.move.outs.length > 0,
    concl: c => {
      const first = o => (o.kind === 'witnessRecord' && !c.params.witnessRecords ? REFUSALS.witnessRecordsOff : !hasPrefix(o.name, prefixOf(c.params, o.datum.target)) ? REFUSALS.wrongTokenPrefix : parseDt(o.datum.date) === null ? REFUSALS.malformedDate : o.paid !== c.params.deposit ? REFUSALS.depositNotPaid : !o.atBoard ? REFUSALS.notAtBoard : null);
      const refusedOut = c.move.outs.find(o => first(o) !== null || !ownerCheck(c, o.kind, o.datum));
      if (acc(c)) return refusedOut === undefined;
      if (refusedOut === undefined) return false;
      const g = first(refusedOut);
      return g !== null ? err(c) === g : AUTH_NAMES.includes(err(c));
    },
    fab: flip },
];

/* rows whose subject is a fixed example or the roster of dates: they take the operations they exercise, so the self-test can hand them a faulty one */
export function alternateText(text) {
  const i = instantOf(text);
  if (i === null) return null;
  for (const offset of [60, -90, 330, 0]) {
    const t = renderAtOffset(i, offset);
    if (t !== null && t !== text && instantOf(t) === i) return t;
  }
  return null;
}
const D0 = { target: 'EAAA', oobi: 'http://oobi.example/EAAA', writer: 'ck', date: '2026-12-11T10:00:00.000000+00:00' };
const EV = signers => ({ txSigned: signers, witnessSigned: [] });
export const defaultOps = { parseDt, instantOf, authRefusal, refusalNames: Object.values(REFUSALS) };
const refuses = (ops, text) => ops.parseDt(text) === null;

export const STATIC_ROWS = [
  { name: 'unix_epoch_is_719528_days', check: ops => ops.instantOf('1970-01-01T00:00:00.000000+00:00') === 719528n * 86400000000n, fab: { instantOf: () => 0n } },
  { name: 'one_instant_at_two_offsets', check: ops => { const a = ops.instantOf('2026-12-11T10:00:00.000000+00:00'); return a !== null && a === ops.instantOf('2026-12-11T11:00:00.000000+01:00') && a === ops.instantOf('2026-12-11T09:00:00.000000-01:00'); }, fab: { instantOf: t => (t.includes('+01:00') ? 1n : 2n) } },
  { name: 'text_order_and_instant_order_disagree', check: ops => { const a = '2026-12-11T09:30:00.000000-04:00', b = '2026-12-11T10:00:00.000000+00:00'; return a < b && ops.instantOf(b) < ops.instantOf(a); }, fab: { instantOf: t => BigInt(t.length) } },
  { name: 'text_order_is_instant_order_at_utc', check: (ops, corpus) => { const utc = corpus.dates.filter(r => r.parse && !r.parse.negative && r.parse.offsetHour === 0 && r.parse.offsetMinute === 0); return utc.length > 1 && utc.every(a => utc.every(b => (a.text < b.text) === (ops.instantOf(a.text) < ops.instantOf(b.text)))); }, fab: { instantOf: t => -BigInt(t.charCodeAt(2)) } },
  { name: 'parsed_date_is_in_range', check: (ops, corpus) => corpus.dates.filter(r => ops.parseDt(r.text) !== null).length > 1 && corpus.dates.every(r => { const d = ops.parseDt(r.text); return d === null || (d.month >= 1 && d.month <= 12 && d.day >= 1 && d.hour <= 23 && d.minute <= 59 && d.second <= 59 && d.micro < 1000000 && d.offsetHour <= 23 && d.offsetMinute <= 59); }), fab: { parseDt: () => ({ month: 13, day: 1, hour: 0, minute: 0, second: 0, micro: 0, offsetHour: 0, offsetMinute: 0 }) } },
  { name: 'every_range_check_refuses', check: ops => ['2026-00-11T10:00:00.000000+00:00', '2026-13-11T10:00:00.000000+00:00', '2026-12-00T10:00:00.000000+00:00', '2026-12-32T10:00:00.000000+00:00', '2026-02-30T10:00:00.000000+00:00', '2026-02-29T10:00:00.000000+00:00', '1900-02-29T10:00:00.000000+00:00', '2026-12-11T24:00:00.000000+00:00', '2026-12-11T10:60:00.000000+00:00', '2026-12-11T10:00:60.000000+00:00', '2026-12-11T10:00:00.000000+24:00', '2026-12-11T10:00:00.000000+00:60'].every(t => refuses(ops, t)) && ['2028-02-29T10:00:00.000000+00:00', '2000-02-29T10:00:00.000000+00:00', '2026-12-31T23:59:59.999999-23:59'].every(t => !refuses(ops, t)), fab: { parseDt: () => ({}) } },
  { name: 'every_other_form_is_malformed', check: ops => ['2026-12-11T10:00:00.000000Z', '2026-12-11t10:00:00.000000+00:00', '2026-12-11T10:00:00.00000+00:00', '2026-12-11T10:00:00.0000000+00:00', '2026-12-11T10:00:00+00:00', '2026-12-11 10:00:00.000000+00:00', '2026-12-11T10:00:00.000000', '2026-12-11T10:0x:00.000000+00:00', '2026-12-11T10:00:00.000000+0000', '2026-12-11T10:00:00.000000*00:00', '2026/12/11T10:00:00.000000+00:00', '2026-12-11T10:00:00.000000+00:00 ', '2026-12-11T10:00:00.00000/+00:00', '2026-12-11T10:00:00.00000:+00:00', '202/-12-11T10:00:00.000000+00:00', ''].every(t => refuses(ops, t)), fab: { parseDt: t => (t === '' ? null : {}) } },
  { name: 'every_month_starts_one_day_after_the_one_before_it_ends', check: ops => [['2026-01-31', '2026-02-01'], ['2026-02-28', '2026-03-01'], ['2026-03-31', '2026-04-01'], ['2026-04-30', '2026-05-01'], ['2026-12-31', '2027-01-01'], ['2028-02-28', '2028-02-29'], ['2028-02-29', '2028-03-01'], ['1900-02-28', '1900-03-01'], ['2000-02-28', '2000-02-29']].every(([a, b]) => ops.instantOf(a + 'T00:00:00.000000+00:00') + 86400000000n === ops.instantOf(b + 'T00:00:00.000000+00:00')), fab: { instantOf: t => (t.startsWith('2026-03') ? 5n : BigInt(t.length)) } },
  { name: 'only_the_named_writer_key_authenticates_an_address', check: ops => ops.authRefusal(EV(['other']), 'address', D0) === REFUSALS.writerDidNotSign && ops.authRefusal(EV(['ck']), 'address', D0) === null && ops.authRefusal(EV(['other', 'ck']), 'address', D0) === null, fab: { authRefusal: () => null } },
  { name: 'every_refusal_name_is_reachable', check: (ops, corpus) => { const names = new Set(allCells(corpus).map(c => c.r.error).filter(Boolean)); return Object.values(REFUSALS).every(n => names.has(n)); }, fab: {}, fabCorpus: corpus => ({ ...corpus, grid: corpus.grid.filter(c => c.r.error !== REFUSALS.tokenKept), stories: [] }) },
  { name: 'refusal_names_are_distinct', check: ops => new Set(ops.refusalNames).size === ops.refusalNames.length && ops.refusalNames.length === 21, fab: { refusalNames: [...Object.values(REFUSALS).slice(1), Object.values(REFUSALS)[1]] } },
];

export const THEOREM_NAMES = [...STEP_ROWS.map(r => r.name), ...STATIC_ROWS.map(r => r.name)];

export function stepProperties(cell) {
  const out = {};
  for (const row of STEP_ROWS) { const relevant = row.ant(cell); out[row.name] = { relevant, holds: !relevant || row.concl(cell) }; }
  return out;
}
export function staticProperties(corpus, ops = defaultOps) {
  const out = {};
  for (const row of STATIC_ROWS) { let holds = false; try { holds = row.check({ ...defaultOps, ...ops }, corpus) === true; } catch { holds = false; } out[row.name] = { holds }; }
  return out;
}
export const resolvedCells = corpus => allCells(corpus).map(cell => resolveCell(corpus, cell));
export const resolvedStoryCells = corpus => corpus.stories.flatMap(s => storyCells(s)).map(cell => resolveCell(corpus, cell));
export { allCells, resolveCell, storyCells, canonical };
