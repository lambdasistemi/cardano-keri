import {
  REFUSALS, canonical, equal, parseDt, instantOf, instantText, renderAtOffset, hasPrefix, newerThan, entryOf, checkpointOf, withdrawalOf,
  thresholdSatisfied, thresholdWellFormed, rosterRefusal, authRefusal, outRefusal, updateRefusal, burnRefusal, burnAuthRefusal,
  stepWorld, viewApply, resolveCell, allCells, storyCells, ENV_KINDS, normalizeEvidence,
} from './oobi-board-core.mjs';

const prefixOf = (p, aid) => Array.from(aid).slice(0, p.prefixLength).join('');
const AUTH_NAMES = [REFUSALS.unknownWriter, REFUSALS.writerNotLive, REFUSALS.belowThreshold, REFUSALS.noNamedKey, REFUSALS.namedKeyDidNotSign, REFUSALS.recordNotOfItsWitness, REFUSALS.witnessDidNotSign];
const isMint = c => c.move.kind === 'mint';
const isUpdate = c => c.move.kind === 'update';
const isBurn = c => c.move.kind === 'burn';
const isEnv = c => ENV_KINDS.includes(c.move.kind);
const isBoard = c => !isEnv(c);
const single = c => isMint(c) && c.move.outs.length === 1;
const acc = c => c.result.ok !== undefined;
const err = c => c.result.error;
const live = c => (isUpdate(c) || isBurn(c) ? entryOf(c.world.board, c.move.ref) : null);
const after = c => c.result.ok;
const withResult = (c, result) => ({ ...c, result });
const flip = c => (acc(c) ? withResult(c, { error: REFUSALS.emptyMint }) : withResult(c, { ok: c.world }));
const half = n => BigInt(n) / 2n;
const outStructure = (p, o) => (o.kind !== 'witnessRecord' || p.witnessRecords) && hasPrefix(o.name, prefixOf(p, o.datum.target)) && parseDt(o.datum.date) !== null && o.paid === p.deposit && o.atBoard;
const ownerCheck = (c, kind, d) => {
  const ev = c.evidence;
  if (kind === 'witnessRecord') return d.target === d.writer && ev.witnessSigned.some(x => equal(x, d));
  if (c.params.rule === 'namedKey') return d.key !== null && ev.txSigned.includes(d.key);
  const cp = checkpointOf(c.world.view, d.writer);
  return cp !== null && cp.live && thresholdSatisfied(cp.threshold, cp.keys, cp.keys.filter(k => ev.verifies.some(e => e.key === k && equal(e.datum, d))));
};
const burnAuthorized = (c, e, dest) => {
  if (e.kind !== 'address') return false;
  if (c.params.rule === 'namedKey') return e.datum.key !== null && c.evidence.txSigned.includes(e.datum.key);
  const cp = checkpointOf(c.world.view, e.datum.writer), w = withdrawalOf(e, dest);
  return cp !== null && cp.live && thresholdSatisfied(cp.threshold, cp.keys, cp.keys.filter(k => c.evidence.burnVerifies.some(x => x.key === k && equal(x.withdrawal, w))));
};
const fixedFields = (e, o) => o.kind === e.kind && o.name === e.name && o.datum.target === e.datum.target && o.datum.writer === e.datum.writer && o.datum.key === e.datum.key;
const withEntries = (w, f) => ({ ...w, board: { ...w.board, entries: f(w.board.entries) } });
const touchedRefs = c => (isMint(c) ? c.move.outs.map((_, i) => Number(BigInt(c.world.board.next) + BigInt(i))) : [c.move.ref]);
const reachableWorld = c => ({ board: c.world.board, p: c.params });
const prefixOK = (p, e) => hasPrefix(e.name, prefixOf(p, e.datum.target));

const refusalRow = (name, ant, why, extra = {}) => ({ name, ant, concl: c => err(c) === why, fab: flip, ...extra });

export const STEP_ROWS = [
  { name: 'writer_is_authenticated_exactly_when_the_selected_rule_accepts',
    ant: c => isBoard(c) && (acc(c) || AUTH_NAMES.includes(err(c))),
    concl: c => {
      const flags = isMint(c) ? c.move.outs.map(o => ownerCheck(c, o.kind, o.datum)) : isUpdate(c) ? [ownerCheck(c, live(c).kind, c.move.out.datum)] : [burnAuthorized(c, live(c), c.move.burn.destination)];
      return acc(c) ? flags.every(x => x) : flags.some(x => !x);
    },
    fab: flip },
  { name: 'signers_that_do_not_satisfy_the_threshold_refused',
    ant: c => single(c) && c.params.rule === 'introduction' && c.move.outs[0].kind === 'address' && outStructure(c.params, c.move.outs[0]) && (() => { const cp = checkpointOf(c.world.view, c.move.outs[0].datum.writer); return cp !== null && cp.live && !ownerCheck(c, 'address', c.move.outs[0].datum); })(),
    concl: c => err(c) === REFUSALS.belowThreshold, fab: flip },
  { name: 'reachable_entry_found_by_its_target', ant: c => c.world.board.entries.length > 0, concl: c => c.world.board.entries.every(e => prefixOK(c.params, e)),
    fab: c => ({ ...c, world: withEntries(c.world, es => es.map((e, i) => (i === 0 ? { ...e, name: 'ZZZZZZ-x' } : e))) }) },
  { name: 'reachable_entry_date_is_well_formed', ant: c => c.world.board.entries.length > 0, concl: c => c.world.board.entries.every(e => parseDt(e.datum.date) !== null),
    fab: c => ({ ...c, world: withEntries(c.world, es => es.map((e, i) => (i === 0 ? { ...e, datum: { ...e.datum, date: 'yesterday' } } : e))) }) },
  { name: 'reachable_entry_holds_the_deposit', ant: c => c.world.board.entries.length > 0, concl: c => c.world.board.entries.every(e => e.deposit === c.params.deposit),
    fab: c => ({ ...c, world: withEntries(c.world, es => es.map((e, i) => (i === 0 ? { ...e, deposit: e.deposit + 2 } : e))) }) },
  { name: 'reachable_entries_have_distinct_identities', ant: c => c.world.board.entries.length > 1,
    concl: c => new Set(c.world.board.entries.map(e => e.ref)).size === c.world.board.entries.length && c.world.board.entries.every(e => e.ref < c.world.board.next),
    fab: c => ({ ...c, world: withEntries(c.world, es => es.map(e => ({ ...e, ref: 0 }))) }) },
  { name: 'reachable_witness_record_only_when_switched_on', ant: c => c.world.board.entries.some(e => e.kind === 'witnessRecord'),
    concl: c => c.params.witnessRecords && c.world.board.entries.filter(e => e.kind === 'witnessRecord').every(e => e.datum.target === e.datum.writer),
    fab: c => ({ ...c, params: { ...c.params, witnessRecords: false } }) },
  { name: 'accepted_step_names_an_authenticated_writer', ant: c => isBoard(c) && acc(c),
    concl: c => (isMint(c) ? c.move.outs.every(o => ownerCheck(c, o.kind, o.datum)) : isUpdate(c) ? ownerCheck(c, live(c).kind, c.move.out.datum) : burnAuthorized(c, live(c), c.move.burn.destination)),
    fab: c => ({ ...c, evidence: normalizeEvidence({}), params: { ...c.params, rule: 'introduction' } }) },
  { name: 'mint_accepted_exactly_when_every_output_is_valid', ant: isMint,
    concl: c => acc(c) === (c.move.outs.length > 0 && c.move.outs.every(o => outRefusal(c.params, c.evidence, c.world.view, o) === null)) && (!acc(c) || equal(after(c).board.entries, [...c.world.board.entries, ...c.move.outs.map((o, i) => ({ ref: c.world.board.next + i, kind: o.kind, name: o.name, datum: o.datum, deposit: o.paid }))])),
    fab: flip },
  { name: 'output_is_valid_exactly_when_every_check_holds', ant: single,
    concl: c => (acc(c) === (outStructure(c.params, c.move.outs[0]) && ownerCheck(c, c.move.outs[0].kind, c.move.outs[0].datum))) && ((outRefusal(c.params, c.evidence, c.world.view, c.move.outs[0]) === null) === acc(c)),
    fab: flip },
  { name: 'mint_adds_exactly_its_outputs', ant: c => isMint(c) && acc(c),
    concl: c => BigInt(after(c).board.next) === BigInt(c.world.board.next) + BigInt(c.move.outs.length) && after(c).board.entries.length === c.world.board.entries.length + c.move.outs.length && equal(after(c).board.entries.slice(0, c.world.board.entries.length), c.world.board.entries) && after(c).board.entries.slice(c.world.board.entries.length).every((e, i) => e.ref === c.world.board.next + i && equal(e.datum, c.move.outs[i].datum) && e.name === c.move.outs[i].name && e.kind === c.move.outs[i].kind && e.deposit === c.move.outs[i].paid),
    fab: c => withResult(c, { ok: { ...after(c), board: { ...after(c).board, entries: after(c).board.entries.slice(0, -1) } } }) },
  { name: 'mint_is_all_or_nothing', ant: c => isMint(c) && c.move.outs.length > 1 && c.move.outs.some(o => outRefusal(c.params, c.evidence, c.world.view, o) !== null),
    concl: c => !acc(c), fab: c => withResult(c, { ok: c.world }) },
  refusalRow('mint_of_nothing_refused', c => isMint(c) && c.move.outs.length === 0, REFUSALS.emptyMint),
  refusalRow('mint_with_wrong_token_prefix_refused', c => single(c) && (c.move.outs[0].kind !== 'witnessRecord' || c.params.witnessRecords) && !hasPrefix(c.move.outs[0].name, prefixOf(c.params, c.move.outs[0].datum.target)), REFUSALS.wrongTokenPrefix),
  refusalRow('mint_with_malformed_date_refused', c => single(c) && (c.move.outs[0].kind !== 'witnessRecord' || c.params.witnessRecords) && hasPrefix(c.move.outs[0].name, prefixOf(c.params, c.move.outs[0].datum.target)) && parseDt(c.move.outs[0].datum.date) === null, REFUSALS.malformedDate),
  refusalRow('mint_without_the_deposit_refused', c => single(c) && (c.move.outs[0].kind !== 'witnessRecord' || c.params.witnessRecords) && hasPrefix(c.move.outs[0].name, prefixOf(c.params, c.move.outs[0].datum.target)) && parseDt(c.move.outs[0].datum.date) !== null && c.move.outs[0].paid !== c.params.deposit, REFUSALS.depositNotPaid),
  refusalRow('mint_off_the_board_address_refused', c => single(c) && (c.move.outs[0].kind !== 'witnessRecord' || c.params.witnessRecords) && hasPrefix(c.move.outs[0].name, prefixOf(c.params, c.move.outs[0].datum.target)) && parseDt(c.move.outs[0].datum.date) !== null && c.move.outs[0].paid === c.params.deposit && !c.move.outs[0].atBoard, REFUSALS.notAtBoard),
  { name: 'mint_by_an_unauthenticated_writer_refused', ant: c => single(c) && outStructure(c.params, c.move.outs[0]) && !ownerCheck(c, c.move.outs[0].kind, c.move.outs[0].datum),
    concl: c => AUTH_NAMES.includes(err(c)), fab: flip },
  refusalRow('witness_record_refused_when_switched_off', c => single(c) && c.move.outs[0].kind === 'witnessRecord' && !c.params.witnessRecords, REFUSALS.witnessRecordsOff),
  { name: 'anyone_posts_a_signed_witness_record', ant: c => single(c) && c.move.outs[0].kind === 'witnessRecord' && c.params.witnessRecords && c.move.outs[0].datum.target === c.move.outs[0].datum.writer && c.evidence.witnessSigned.some(d => equal(d, c.move.outs[0].datum)) && outStructure(c.params, c.move.outs[0]),
    concl: acc, fab: flip },
  { name: 'two_entries_for_one_pair_live_side_by_side', ant: c => isMint(c) && acc(c) && c.move.outs.length >= 2 && equal(c.move.outs[0].datum.target, c.move.outs[1].datum.target) && c.move.outs[0].datum.writer === c.move.outs[1].datum.writer && c.move.outs[0].name === c.move.outs[1].name,
    concl: c => { const n = c.world.board.next, a = entryOf(after(c).board, n), b = entryOf(after(c).board, n + 1); return a !== null && b !== null && a.ref !== b.ref && a.name === b.name && a.datum.target === b.datum.target && a.datum.writer === b.datum.writer; },
    fab: c => withResult(c, { ok: { ...after(c), board: { ...after(c).board, entries: after(c).board.entries.filter(e => e.ref !== c.world.board.next + 1) } } }) },
  { name: 'update_is_valid_exactly_when_every_check_holds', ant: c => isUpdate(c) && live(c) !== null,
    concl: c => { const e = live(c), o = c.move.out; return acc(c) === (fixedFields(e, o) && parseDt(o.datum.date) !== null && o.paid === e.deposit && o.atBoard && ownerCheck(c, e.kind, o.datum) && newerThan(e.datum.date, o.datum.date)) && (updateRefusal(c.params, c.evidence, c.world.view, e, o) === null) === acc(c); },
    fab: flip },
  { name: 'update_accepted_exactly_when_the_entry_is_live_and_every_check_holds', ant: isUpdate,
    concl: c => { const e = live(c); return acc(c) === (e !== null && updateRefusal(c.params, c.evidence, c.world.view, e, c.move.out) === null) && (!acc(c) || equal(after(c).board.entries.find(x => x.ref === c.move.ref).datum, c.move.out.datum)); },
    fab: flip },
  refusalRow('update_of_a_missing_entry_refused', c => isUpdate(c) && live(c) === null, REFUSALS.noSuchEntry),
  { name: 'later_instant_replaces', ant: c => isUpdate(c) && live(c) !== null && fixedFields(live(c), c.move.out) && c.move.out.paid === live(c).deposit && c.move.out.atBoard && ownerCheck(c, live(c).kind, c.move.out.datum) && newerThan(live(c).datum.date, c.move.out.datum.date),
    concl: c => acc(c) && equal(entryOf(after(c).board, c.move.ref).datum, c.move.out.datum), fab: flip },
  refusalRow('older_or_same_instant_refused', c => isUpdate(c) && live(c) !== null && fixedFields(live(c), c.move.out) && parseDt(c.move.out.datum.date) !== null && c.move.out.paid === live(c).deposit && c.move.out.atBoard && ownerCheck(c, live(c).kind, c.move.out.datum) && !newerThan(live(c).datum.date, c.move.out.datum.date), REFUSALS.notNewer),
  { name: 'update_by_an_unauthenticated_writer_refused', ant: c => isUpdate(c) && live(c) !== null && fixedFields(live(c), c.move.out) && parseDt(c.move.out.datum.date) !== null && c.move.out.paid === live(c).deposit && c.move.out.atBoard && !ownerCheck(c, live(c).kind, c.move.out.datum),
    concl: c => AUTH_NAMES.includes(err(c)), fab: flip },
  { name: 'update_cannot_change_target_or_writer', ant: c => isUpdate(c) && live(c) !== null && c.move.out.kind === live(c).kind && c.move.out.name === live(c).name && !(c.move.out.datum.target === live(c).datum.target && c.move.out.datum.writer === live(c).datum.writer && c.move.out.datum.key === live(c).datum.key),
    concl: c => err(c) === REFUSALS.targetChanged || err(c) === REFUSALS.writerChanged, fab: flip },
  { name: 'accepted_update_keeps_what_is_fixed_and_moves_the_instant', ant: c => isUpdate(c) && acc(c),
    concl: c => { const e = live(c), e2 = entryOf(after(c).board, c.move.ref); return e2 !== null && e2.ref === e.ref && e2.kind === e.kind && e2.name === e.name && e2.datum.target === e.datum.target && e2.datum.writer === e.datum.writer && e2.datum.key === e.datum.key && e2.deposit === e.deposit && instantOf(e.datum.date) < instantOf(e2.datum.date); },
    fab: c => withResult(c, { ok: withEntries(after(c), es => es.map(e => (e.ref === c.move.ref ? { ...e, deposit: e.deposit + 2 } : e))) }) },
  { name: 'outcome_depends_on_the_instant_only', ant: c => (single(c) || isUpdate(c)) && alternateText(isMint(c) ? c.move.outs[0].datum.date : c.move.out.datum.date) !== null,
    concl: c => {
      const o = isMint(c) ? c.move.outs[0] : c.move.out, alt = alternateText(o.datum.date);
      const d2 = { ...o.datum, date: alt }, o2 = { ...o, datum: d2 };
      const ev = { ...c.evidence, verifies: [...c.evidence.verifies, ...c.evidence.verifies.filter(e => equal(e.datum, o.datum)).map(e => ({ key: e.key, datum: d2 }))], witnessSigned: [...c.evidence.witnessSigned, ...c.evidence.witnessSigned.filter(d => equal(d, o.datum)).map(() => d2)] };
      const move = isMint(c) ? { kind: 'mint', outs: [o2] } : { ...c.move, out: o2 };
      const r2 = stepWorld(c.params, ev, c.world, move);
      return (r2.ok !== undefined) === acc(c) && r2.error === err(c);
    }, fab: flip },
  { name: 'burn_accepted_exactly_when_the_writer_authorizes_and_the_split_is_even', ant: isBurn,
    concl: c => { const e = live(c); const b = c.move.burn; return acc(c) === (e !== null && e.kind === 'address' && b.tokenBurned && burnAuthorized(c, e, b.destination) && BigInt(b.donation) === half(e.deposit) && BigInt(b.toWriter) === half(e.deposit)) && (!acc(c) || entryOf(after(c).board, c.move.ref) === null); },
    fab: flip },
  { name: 'burn_splits_the_deposit_in_half', ant: c => isBurn(c) && acc(c), concl: c => BigInt(c.move.burn.donation) === half(live(c).deposit) && BigInt(c.move.burn.toWriter) === half(live(c).deposit),
    fab: c => ({ ...c, move: { ...c.move, burn: { ...c.move.burn, toWriter: c.move.burn.toWriter + 1 } } }) },
  { name: 'burn_pays_out_exactly_the_deposit', ant: c => isBurn(c) && acc(c), concl: c => BigInt(c.move.burn.donation) + BigInt(c.move.burn.toWriter) === BigInt(c.params.deposit),
    fab: c => ({ ...c, move: { ...c.move, burn: { ...c.move.burn, donation: c.move.burn.donation - 2 } } }) },
  refusalRow('burn_that_keeps_the_token_refused', c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && !c.move.burn.tokenBurned, REFUSALS.tokenKept),
  refusalRow('burn_with_the_donation_not_half_refused', c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && c.move.burn.tokenBurned && burnAuthRefusal(c.params, c.evidence, c.world.view, live(c), c.move.burn.destination) === null && BigInt(c.move.burn.donation) !== half(live(c).deposit), REFUSALS.donationNotHalf),
  refusalRow('burn_paying_the_writer_other_than_half_refused', c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && c.move.burn.tokenBurned && burnAuthRefusal(c.params, c.evidence, c.world.view, live(c), c.move.burn.destination) === null && BigInt(c.move.burn.donation) === half(live(c).deposit) && BigInt(c.move.burn.toWriter) !== half(live(c).deposit), REFUSALS.writerNotPaidHalf),
  { name: 'burn_by_someone_else_refused', ant: c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && c.move.burn.tokenBurned && !burnAuthorized(c, live(c), c.move.burn.destination),
    concl: c => AUTH_NAMES.includes(err(c)), fab: flip },
  { name: 'burn_with_only_the_publication_evidence_refused', ant: c => isBurn(c) && live(c) !== null && live(c).kind === 'address' && c.params.rule === 'introduction' && c.move.burn.tokenBurned && c.evidence.verifies.some(e => equal(e.datum, live(c).datum)) && c.evidence.burnVerifies.every(e => !equal(e.withdrawal, withdrawalOf(live(c), c.move.burn.destination))),
    concl: c => !acc(c), fab: c => withResult(c, { ok: c.world }) },
  { name: 'burn_reads_no_publication_evidence', ant: c => isBurn(c) && c.evidence.verifies.length + c.evidence.witnessSigned.length > 0,
    concl: c => { const r2 = stepWorld(c.params, { ...c.evidence, verifies: [], witnessSigned: [] }, c.world, c.move); return equal(r2, c.result); },
    fab: c => withResult(c, acc(c) ? { error: REFUSALS.tokenKept } : { ok: c.world }) },
  refusalRow('burn_of_a_witness_record_refused', c => isBurn(c) && live(c) !== null && live(c).kind === 'witnessRecord', REFUSALS.witnessRecordBurnOpen),
  refusalRow('burn_of_a_missing_entry_refused', c => isBurn(c) && live(c) === null, REFUSALS.noSuchEntry),
  { name: 'burned_entry_is_gone', ant: c => isBurn(c) && acc(c), concl: c => entryOf(after(c).board, c.move.ref) === null, fab: c => withResult(c, { ok: c.world }) },
  { name: 'other_entries_untouched', ant: c => isBoard(c) && acc(c),
    concl: c => { const t = touchedRefs(c); const keep = es => es.filter(e => !t.includes(e.ref)); return equal(keep(c.world.board.entries), keep(after(c).board.entries)); },
    fab: c => withResult(c, { ok: withEntries(after(c), es => es.map((e, i) => (!touchedRefs(c).includes(e.ref) && i === 0 ? { ...e, name: e.name + 'x' } : e))) }) },
  { name: 'instant_never_decreases_along_a_run', ant: c => isUpdate(c) && acc(c),
    concl: c => { const e = live(c), e2 = entryOf(after(c).board, e.ref); return instantOf(e2.datum.date) > instantOf(e.datum.date); },
    fab: c => withResult(c, { ok: withEntries(after(c), es => es.map(e => (e.ref === c.move.ref ? { ...e, datum: { ...e.datum, date: live(c).datum.date } } : e))) }) },
  { name: 'board_steps_never_change_the_view', ant: c => isBoard(c) && acc(c), concl: c => equal(after(c).view, c.world.view),
    fab: c => withResult(c, { ok: { ...after(c), view: [] } }) },
  { name: 'environment_moves_never_change_the_board', ant: c => isEnv(c) && acc(c), concl: c => equal(after(c).board, c.world.board),
    fab: c => withResult(c, { ok: { ...after(c), board: { entries: [], next: 0 } } }) },
  { name: 'reachable_view_holds_only_admitted_checkpoints', ant: c => c.world.view.length > 0,
    concl: c => c.world.view.every(e => rosterRefusal(e.checkpoint.keys, e.checkpoint.threshold) === null),
    fab: c => ({ ...c, world: { ...c.world, view: [{ aid: 'EX', checkpoint: { keys: [1, 1], threshold: { kind: 'count', required: 2 }, live: true } }, ...c.world.view] } }) },
  { name: 'reachable_checkpoint_has_distinct_keys', ant: c => c.world.view.length > 0, concl: c => c.world.view.every(e => new Set(e.checkpoint.keys).size === e.checkpoint.keys.length),
    fab: c => ({ ...c, world: { ...c.world, view: c.world.view.map((e, i) => (i === 0 ? { ...e, checkpoint: { ...e.checkpoint, keys: [...e.checkpoint.keys, e.checkpoint.keys[0]] } } : e)) } }) },
  { name: 'every_accepted_step_is_a_guarded_case', ant: c => isBoard(c) && acc(c),
    concl: c => (isMint(c) ? c.move.outs.length > 0 && c.move.outs.every(o => outRefusal(c.params, c.evidence, c.world.view, o) === null) : isUpdate(c) ? live(c) !== null && updateRefusal(c.params, c.evidence, c.world.view, live(c), c.move.out) === null && newerThan(live(c).datum.date, c.move.out.datum.date) : live(c) !== null && burnRefusal(c.params, c.evidence, c.world.view, live(c), c.move.burn) === null && live(c).kind === 'address'),
    fab: c => ({ ...c, move: isMint(c) ? { ...c.move, outs: [] } : c.move, evidence: normalizeEvidence({}), params: { ...c.params, rule: c.params.rule === 'introduction' ? 'namedKey' : 'introduction' } }) },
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
const D0 = { target: 'EAAA', oobi: 'http://oobi.example/EAAA', writer: 'EAAA', date: '2026-12-11T10:00:00.000000+00:00', key: null };
const CP2 = (t, keys = [1, 2]) => [{ aid: 'EAAA', checkpoint: { keys, threshold: t, live: true } }];
const EV = (keys, d = D0) => ({ verifies: keys.map(key => ({ key, datum: d })), burnVerifies: [], txSigned: [], witnessSigned: [] });
const PI = { rule: 'introduction', deposit: 2000000, witnessRecords: false, prefixLength: 4 };
const ROSTER_BAD = [['EAAA', [1, 1], { kind: 'count', required: 2 }, REFUSALS.duplicateKey], ['EAAA', [], { kind: 'count', required: 1 }, REFUSALS.emptyRoster], ['EAAA', [1, 2], { kind: 'count', required: 0 }, REFUSALS.thresholdNotWellFormed], ['EAAA', [1, 2], { kind: 'count', required: 3 }, REFUSALS.thresholdNotWellFormed], ['EAAA', [1, 2], { kind: 'weighted', clauses: [[{ key: [1, 1] }]] }, REFUSALS.thresholdNotWellFormed], ['EAAA', [1, 2], { kind: 'weighted', clauses: [[{ key: [1, 4] }, { key: [1, 4] }]] }, REFUSALS.thresholdNotWellFormed], ['EAAA', [1], { kind: 'weighted', clauses: [[{ key: [3, 2] }]] }, REFUSALS.thresholdNotWellFormed]];
export const defaultOps = { parseDt, instantOf, authRefusal, burnAuthRefusal, rosterRefusal, rotateView: viewApply, refusalNames: Object.values(REFUSALS) };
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
  { name: 'one_key_of_a_two_of_two_checkpoint_is_refused', check: ops => ops.authRefusal(PI, EV([1]), CP2({ kind: 'count', required: 2 }), 'address', D0) === REFUSALS.belowThreshold && ops.authRefusal(PI, EV([1, 2]), CP2({ kind: 'count', required: 2 }), 'address', D0) === null, fab: { authRefusal: () => null } },
  { name: 'the_heavy_key_of_a_weighted_checkpoint_speaks_for_it_and_the_light_key_does_not', check: ops => { const t = { kind: 'weighted', clauses: [[{ key: [1, 1] }, { key: [1, 2] }]] }; return ops.authRefusal(PI, EV([1]), CP2(t), 'address', D0) === null && ops.authRefusal(PI, EV([2]), CP2(t), 'address', D0) === REFUSALS.belowThreshold; }, fab: { authRefusal: () => REFUSALS.belowThreshold } },
  { name: 'a_withdrawal_authorizes_only_this_entry_this_date_and_this_destination', check: ops => { const e = { ref: 0, kind: 'address', name: 'EAAA01', datum: D0, deposit: 2000000 }; const ev = { verifies: [], burnVerifies: [{ key: 1, withdrawal: { ref: 0, date: D0.date, destination: 'addrW' } }], txSigned: [], witnessSigned: [] }; const view = CP2({ kind: 'count', required: 1 }, [1]); const r = (x, dest) => ops.burnAuthRefusal(PI, ev, view, x, dest); return r(e, 'addrW') === null && r(e, 'elsewhere') === REFUSALS.belowThreshold && r({ ...e, ref: 1 }, 'addrW') === REFUSALS.belowThreshold && r({ ...e, datum: { ...D0, date: '2026-12-12T10:00:00.000000+00:00' } }, 'addrW') === REFUSALS.belowThreshold; }, fab: { burnAuthRefusal: () => null } },
  { name: 'booking_refuses_a_roster_the_registry_would_not_admit', check: ops => ROSTER_BAD.every(([, keys, t, why]) => ops.rosterRefusal(keys, t) === why) && ops.rosterRefusal([1, 2], { kind: 'count', required: 2 }) === null && ops.rosterRefusal([1, 2], { kind: 'weighted', clauses: [[{ key: [1, 1] }, { key: [1, 2] }]] }) === null, fab: { rosterRefusal: () => null } },
  { name: 'rotation_refuses_a_roster_the_registry_would_not_admit', check: ops => ops.rosterRefusal([3, 3], { kind: 'count', required: 2 }) === REFUSALS.duplicateKey && ops.rosterRefusal([3, 4], { kind: 'count', required: 2 }) === null, fab: { rosterRefusal: () => null } },
  { name: 'old_keys_cannot_authenticate_after_rotation', check: ops => { const t = { kind: 'count', required: 1 }; const rotated = ops.rotateView(CP2(t, [1]), { kind: 'rotate', aid: 'EAAA', keys: [11], threshold: t }); return ops.authRefusal(PI, EV([1]), rotated, 'address', D0) === REFUSALS.belowThreshold && ops.authRefusal(PI, EV([11]), rotated, 'address', D0) === null; }, fab: { rotateView: v => v } },
  { name: 'every_refusal_name_is_reachable', check: (ops, corpus) => { const names = new Set(allCells(corpus).map(c => c.r.error).filter(Boolean)); return Object.values(REFUSALS).every(n => names.has(n)); }, fab: {}, fabCorpus: corpus => ({ ...corpus, grid: corpus.grid.filter(c => c.r.error !== REFUSALS.tokenKept), stories: [] }) },
  { name: 'refusal_names_are_distinct', check: ops => new Set(ops.refusalNames).size === ops.refusalNames.length && ops.refusalNames.length === 27, fab: { refusalNames: [...Object.values(REFUSALS).slice(1), Object.values(REFUSALS)[1]] } },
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
