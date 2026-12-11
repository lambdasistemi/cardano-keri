#!/usr/bin/env node
import { readFileSync, writeFileSync } from 'node:fs';
import { execFileSync, spawnSync } from 'node:child_process';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const LEAN = dirname(fileURLToPath(import.meta.url));
const FILES = {
  model: join(LEAN, 'CardanoKeri/OobiBoard.lean'),
  date: join(LEAN, 'CardanoKeri/OobiBoardDate.lean'),
};
const GOALS = join(LEAN, 'CardanoKeri/OobiBoardGoals.lean');
const LAKE = process.env.LAKE_BIN || 'lake';
const run = (args, cwd = LEAN) => spawnSync(LAKE, args, { cwd, encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });

export const MUTANTS = [
  ['OB-01', 'a mint of no output is accepted', 'model', 'if outs.isEmpty then .error .emptyMint', 'if false then .error .emptyMint', 'mint_of_nothing_refused'],
  ['OB-02', 'the witness-record switch is ignored on a mint', 'model', 'if o.kind = .witnessRecord ∧ p.witnessRecords = false then some .witnessRecordsOff', 'if false then some .witnessRecordsOff', 'witness_record_refused_when_switched_off'],
  ['OB-03', 'the token-name prefix is not checked on a mint', 'model', 'else if hasPrefix o.name (p.prefixOf o.datum.target) = false then some .wrongTokenPrefix', 'else if false then some .wrongTokenPrefix', 'mint_with_wrong_token_prefix_refused'],
  ['OB-04', 'the token-name prefix is taken from the writer, not the target', 'model', 'hasPrefix o.name (p.prefixOf o.datum.target) = false', 'hasPrefix o.name (p.prefixOf o.datum.writer) = false', 'output_is_valid_exactly_when_every_check_holds'],
  ['OB-05', 'the date is not checked on a mint', 'model', 'else if (parseDt o.datum.date).isNone then some .malformedDate\n  else if o.paid ≠ p.deposit', 'else if false then some .malformedDate\n  else if o.paid ≠ p.deposit', 'mint_with_malformed_date_refused'],
  ['OB-06', 'the deposit is not checked on a mint', 'model', 'else if o.paid ≠ p.deposit then some .depositNotPaid', 'else if false then some .depositNotPaid', 'mint_without_the_deposit_refused'],
  ['OB-07', 'a mint that pays more than the deposit is accepted', 'model', 'else if o.paid ≠ p.deposit then some .depositNotPaid', 'else if o.paid < p.deposit then some .depositNotPaid', 'output_is_valid_exactly_when_every_check_holds'],
  ['OB-08', 'the board address is not checked on a mint', 'model', 'else if o.atBoard = false then some .notAtBoard\n  else authRefusal', 'else if false then some .notAtBoard\n  else authRefusal', 'mint_off_the_board_address_refused'],
  ['OB-09', 'the writer is not authenticated on a mint', 'model', '  else authRefusal p ev v o.kind o.datum', '  else none', 'mint_by_an_unauthenticated_writer_refused'],
  ['OB-10', 'a mint checks its first output only', 'model', '      | none => mintRefusal p ev v os', '      | none => none', 'mint_is_all_or_nothing'],
  ['OB-11', 'a mint does not move the next identity', 'model', 'o.paid⟩], b.next + 1⟩', 'o.paid⟩], b.next⟩', 'reachable_entries_have_distinct_identities'],
  ['OB-12', 'an update of an identity that is not live is accepted', 'model', '      | none => .error .noSuchEntry\n      | some e =>\n          match updateRefusal', '      | none => .ok b\n      | some e =>\n          match updateRefusal', 'update_of_a_missing_entry_refused'],
  ['OB-13', 'an update may change the kind', 'model', 'if o.kind ≠ e.kind then some .kindChanged', 'if false then some .kindChanged', 'update_is_valid_exactly_when_every_check_holds'],
  ['OB-14', 'an update may change the token name', 'model', 'else if o.name ≠ e.name then some .tokenChanged', 'else if false then some .tokenChanged', 'update_is_valid_exactly_when_every_check_holds'],
  ['OB-15', 'an update may change the target', 'model', 'else if o.datum.target ≠ e.datum.target then some .targetChanged', 'else if false then some .targetChanged', 'update_cannot_change_target_or_writer'],
  ['OB-16', 'an update may change the writer', 'model', 'else if o.datum.writer ≠ e.datum.writer ∨ o.datum.key ≠ e.datum.key then', 'else if o.datum.key ≠ e.datum.key then', 'update_cannot_change_target_or_writer'],
  ['OB-17', 'an update may change the named key', 'model', 'else if o.datum.writer ≠ e.datum.writer ∨ o.datum.key ≠ e.datum.key then', 'else if o.datum.writer ≠ e.datum.writer then', 'update_cannot_change_target_or_writer'],
  ['OB-18', 'the date is not checked on an update', 'model', 'else if (parseDt o.datum.date).isNone then some .malformedDate\n  else if o.paid ≠ e.deposit', 'else if false then some .malformedDate\n  else if o.paid ≠ e.deposit', 'update_is_valid_exactly_when_every_check_holds'],
  ['OB-19', 'an update may change the deposit', 'model', 'else if o.paid ≠ e.deposit then some .depositChanged', 'else if false then some .depositChanged', 'update_is_valid_exactly_when_every_check_holds'],
  ['OB-20', 'the board address is not checked on an update', 'model', 'else if o.atBoard = false then some .notAtBoard\n  else\n    match', 'else if false then some .notAtBoard\n  else\n    match', 'update_is_valid_exactly_when_every_check_holds'],
  ['OB-21', 'the writer is not authenticated on an update', 'model', 'match authRefusal p ev v e.kind o.datum with', 'match (none : Option Refusal) with', 'update_by_an_unauthenticated_writer_refused'],
  ['OB-22', 'an update authenticates the old datum, not the new one', 'model', 'match authRefusal p ev v e.kind o.datum with', 'match authRefusal p ev v e.kind e.datum with', 'update_by_an_unauthenticated_writer_refused'],
  ['OB-23', 'an update with the same instant is accepted', 'model', '| some c, some n => decide (c < n)', '| some c, some n => decide (c ≤ n)', 'older_or_same_instant_refused'],
  ['OB-24', 'an update is accepted when its text sorts later', 'model', '| some c, some n => decide (c < n)', '| some _, some _ => decide (cur < next)', 'later_instant_replaces'],
  ['OB-25', 'a stale update is refused with another name', 'model', 'else some .notNewer', 'else some .depositChanged', 'older_or_same_instant_refused'],
  ['OB-26', 'an update replaces every entry', 'model', 'if e.ref = r then { e with datum := d } else e', 'if true then { e with datum := d } else e', 'other_entries_untouched'],
  ['OB-27', 'an update resets the deposit of its entry', 'model', '{ e with datum := d }', '{ e with datum := d, deposit := 0 }', 'accepted_update_keeps_what_is_fixed_and_moves_the_instant'],
  ['OB-28', 'a witness record may be burned', 'model', 'if e.kind = .witnessRecord then some .witnessRecordBurnOpen', 'if false then some .witnessRecordBurnOpen', 'burn_of_a_witness_record_refused'],
  ['OB-29', 'the writer is not authorized on a burn', 'model', '    match burnAuthRefusal p ev v e bu.destination with', '    match (none : Option Refusal) with', 'burn_by_someone_else_refused'],
  ['OB-30', 'a burn may pay the writer less than half', 'model', 'else if bu.toWriter ≠ e.deposit / 2 then some .writerNotPaidHalf', 'else if bu.toWriter > e.deposit / 2 then some .writerNotPaidHalf', 'burn_paying_the_writer_other_than_half_refused'],
  ['OB-31', 'a burn may donate less than half to the treasury', 'model', 'if bu.donation ≠ e.deposit / 2 then some .donationNotHalf', 'if bu.donation > e.deposit / 2 then some .donationNotHalf', 'burn_with_the_donation_not_half_refused'],
  ['OB-32', 'a burn may keep the board token', 'model', 'else if bu.tokenBurned = false then some .tokenKept', 'else if false then some .tokenKept', 'burn_that_keeps_the_token_refused'],
  ['OB-33', 'a burn leaves the entry on the board', 'model', '| none => .ok (b.remove r)', '| none => .ok b', 'burned_entry_is_gone'],
  ['OB-34', 'a burn removes every other entry', 'model', '⟨b.entries.filter fun e => e.ref ≠ r, b.next⟩', '⟨b.entries.filter fun e => e.ref = r, b.next⟩', 'other_entries_untouched'],
  ['OB-35', 'a witness record may be about another identifier', 'model', 'if d.target ≠ d.writer then some .recordNotOfItsWitness', 'if false then some .recordNotOfItsWitness', 'writer_is_authenticated_exactly_when_the_selected_rule_accepts'],
  ['OB-36', 'a witness record needs no signature of its witness', 'model', 'else if ev.witnessSigned d = false then some .witnessDidNotSign', 'else if false then some .witnessDidNotSign', 'anyone_posts_a_signed_witness_record'],
  ['OB-37', 'a writer that is not live is authenticated', 'model', 'if c.live = false then some .writerNotLive', 'if false then some .writerNotLive', 'writer_is_authenticated_exactly_when_the_selected_rule_accepts'],
  ['OB-38', 'a writer with no checkpoint is authenticated', 'model', '| none => some .unknownWriter', '| none => none', 'writer_is_authenticated_exactly_when_the_selected_rule_accepts'],
  ['OB-39', 'an introduction signed by no key is authenticated', 'model', 'else if c.met ok then none', 'else if true then none', 'signers_that_do_not_satisfy_the_threshold_refused'],
  ['OB-40', 'the named key is not required to sign', 'model', '| some k => if ev.txSigned k then none else some .namedKeyDidNotSign', '| some k => none', 'writer_is_authenticated_exactly_when_the_selected_rule_accepts'],
  ['OB-41', 'a datum that names no key is authenticated under the named-key rule', 'model', '| none => some .noNamedKey', '| none => none', 'writer_is_authenticated_exactly_when_the_selected_rule_accepts'],
  ['OB-42', 'a rotation keeps the old keys', 'model', '(a, ⟨ks, t, e.2.live⟩)', '(a, ⟨e.2.keys ++ ks, t, e.2.live⟩)', 'old_keys_cannot_authenticate_after_rotation'],
  ['OB-43', 'a board step changes the view', 'model', '.map fun b => { w with board := b }', '.map fun b => { w with board := b, view := [] }', 'board_steps_never_change_the_view'],
  ['OB-44', 'an environment move changes the board', 'model', '| .ok v => .ok { w with view := v }', '| .ok v => .ok { w with view := v, board := Board.empty }', 'environment_moves_never_change_the_board'],
  ['OB-45', 'the signing threshold is ignored: one signing key suffices', 'model', 'c.threshold.satisfied c.keys (c.keys.filter ok)', 'decide (0 < (c.keys.filter ok).length)', 'one_key_of_a_two_of_two_checkpoint_is_refused'],
  ['OB-46', 'the weights of a threshold are counted as signatures', 'model', 'c.threshold.satisfied c.keys (c.keys.filter ok)', 'decide (c.threshold.width ≤ (c.keys.filter ok).length)', 'the_heavy_key_of_a_weighted_checkpoint_speaks_for_it_and_the_light_key_does_not'],
  ['OB-47', 'every key of the checkpoint counts as signing', 'model', 'c.threshold.satisfied c.keys (c.keys.filter ok)', 'c.threshold.satisfied c.keys c.keys', 'one_key_of_a_two_of_two_checkpoint_is_refused'],
  ['OB-48', 'a burn reads the evidence that published the entry', 'model', '(fun k => ev.burnVerifies k (e.withdrawal destination))', '(fun k => ev.verifies k e.datum)', 'burn_reads_no_publication_evidence'],
  ['OB-49', 'a withdrawal does not name the payment destination', 'model', '⟨e.ref, e.datum.date, destination⟩', '⟨e.ref, e.datum.date, ""⟩', 'a_withdrawal_authorizes_only_this_entry_this_date_and_this_destination'],
  ['OB-50', 'a withdrawal does not name the entry', 'model', '⟨e.ref, e.datum.date, destination⟩', '⟨0, e.datum.date, destination⟩', 'a_withdrawal_authorizes_only_this_entry_this_date_and_this_destination'],
  ['OB-51', 'a withdrawal does not name the date of the datum', 'model', '⟨e.ref, e.datum.date, destination⟩', '⟨e.ref, "", destination⟩', 'a_withdrawal_authorizes_only_this_entry_this_date_and_this_destination'],
  ['OB-52', 'the treasury donation is not checked on a burn', 'model', 'if bu.donation ≠ e.deposit / 2 then some .donationNotHalf', 'if false then some .donationNotHalf', 'burn_with_the_donation_not_half_refused'],
  ['OB-53', 'the payment to the writer is not checked on a burn', 'model', 'else if bu.toWriter ≠ e.deposit / 2 then some .writerNotPaidHalf', 'else if false then some .writerNotPaidHalf', 'burn_paying_the_writer_other_than_half_refused'],
  ['OB-54', 'a rotation keeps the old threshold', 'model', '(a, ⟨ks, t, e.2.live⟩)', '(a, ⟨ks, e.2.threshold, e.2.live⟩)', 'old_keys_cannot_authenticate_after_rotation'],
  ['OB-55', 'a roster with a repeated key is booked', 'model', 'else if ¬ keys.Nodup then some .duplicateKey', 'else if false then some .duplicateKey', 'booking_refuses_a_roster_the_registry_would_not_admit'],
  ['OB-56', 'a roster with no key is booked', 'model', 'if keys.isEmpty then some .emptyRoster', 'if false then some .emptyRoster', 'booking_refuses_a_roster_the_registry_would_not_admit'],
  ['OB-57', 'a count of zero is booked', 'model', 'decide (1 ≤ m ∧ m ≤ n)', 'decide (0 ≤ m ∧ m ≤ n)', 'booking_refuses_a_roster_the_registry_would_not_admit'],
  ['OB-58', 'a count above the number of keys is booked', 'model', 'decide (1 ≤ m ∧ m ≤ n)', 'decide (1 ≤ m ∧ m ≤ n + 1)', 'booking_refuses_a_roster_the_registry_would_not_admit'],
  ['OB-59', 'a weighted rule that is not admitted is booked', 'model', '.weighted _ => t.admitted && t.weightsAtMostOne && decide (t.width = n)', '.weighted _ => t.weightsAtMostOne && decide (t.width = n)', 'booking_refuses_a_roster_the_registry_would_not_admit'],
  ['OB-60', 'a weighted rule whose clauses do not partition the keys is booked', 'model', 't.admitted && t.weightsAtMostOne && decide (t.width = n)', 't.admitted && t.weightsAtMostOne', 'booking_refuses_a_roster_the_registry_would_not_admit'],
  ['OB-61', 'a weight above one is booked', 'model', 't.admitted && t.weightsAtMostOne && decide (t.width = n)', 't.admitted && decide (t.width = n)', 'booking_refuses_a_roster_the_registry_would_not_admit'],
  ['OB-62', 'a rotation to a roster the registry would not admit is accepted', 'model', '| .rotate _ ks t => rosterRefusal ks t', '| .rotate _ ks t => none', 'rotation_refuses_a_roster_the_registry_would_not_admit'],
  ['OB-63', 'a booking of a roster the registry would not admit is accepted', 'model', '| .book _ ks t => rosterRefusal ks t', '| .book _ ks t => none', 'booking_refuses_a_roster_the_registry_would_not_admit'],
  ['OB-D01', 'month lower bound 0', 'date', '1 ≤ mo ∧', '0 ≤ mo ∧', 'every_range_check_refuses'],
  ['OB-D02', 'month upper bound 13', 'date', 'mo ≤ 12', 'mo ≤ 13', 'every_range_check_refuses'],
  ['OB-D03', 'day lower bound 0', 'date', '1 ≤ d ∧', '0 ≤ d ∧', 'every_range_check_refuses'],
  ['OB-D04', 'day upper bound 31 for every month', 'date', 'd ≤ daysInMonth y mo', 'd ≤ 31', 'every_range_check_refuses'],
  ['OB-D05', 'hour upper bound 24', 'date', '∧ h ≤ 23', '∧ h ≤ 24', 'every_range_check_refuses'],
  ['OB-D06', 'minute upper bound 60', 'date', 'mi ≤ 59', 'mi ≤ 60', 'every_range_check_refuses'],
  ['OB-D07', 'second upper bound 60', 'date', '∧ s ≤ 59', '∧ s ≤ 60', 'every_range_check_refuses'],
  ['OB-D08', 'offset hour upper bound 24', 'date', '∧ oh ≤ 23', '∧ oh ≤ 24', 'every_range_check_refuses'],
  ['OB-D09', 'offset minute upper bound 60', 'date', 'om ≤ 59', 'om ≤ 60', 'every_range_check_refuses'],
  ['OB-D10', 'the century rule of the leap year dropped', 'date', '(y % 100 != 0 || y % 400 == 0)', 'true', 'every_range_check_refuses'],
  ['OB-D11', 'the 400-year rule of the leap year dropped', 'date', '(y % 100 != 0 || y % 400 == 0)', '(y % 100 != 0)', 'every_range_check_refuses'],
  ['OB-D12', 'the sign - is read as +', 'date', "else if sg = '-' then some true", "else if sg = '-' then some false", 'one_instant_at_two_offsets'],
  ['OB-D13', 'any character in the place of T', 'date', "'-', d1, d2, 'T', h1", "'-', d1, d2, _, h1", 'every_other_form_is_malformed'],
  ['OB-D14', 'any character in the place of the offset sign', 'date', "else if sg = '-' then some true else none", "else if sg = '-' then some true else some false", 'every_other_form_is_malformed'],
  ['OB-D15', 'any character in the place of the offset colon', 'date', "o1, o2, ':', p1, p2]", 'o1, o2, _, p1, p2]', 'every_other_form_is_malformed'],
  ['OB-D16', 'March starts one day late in a common year', 'date', '| 3 => if leap then 60 else 59', '| 3 => if leap then 60 else 60', 'every_month_starts_one_day_after_the_one_before_it_ends'],
  ['OB-D17', 'the century count of the year formula is off by one', 'date', '(y + 99) / 100', '(y + 100) / 100', 'text_order_is_instant_order_at_utc'],
  ['OB-D18', 'the offset is not applied to the instant', 'date', ': Int) - d.offsetMicros', ': Int) - 0', 'one_instant_at_two_offsets'],
  ['OB-D19', 'the offset sign of the instant is inverted', 'date', '(if d.negative then -1 else 1)', '(if d.negative then 1 else -1)', 'one_instant_at_two_offsets'],
  ['OB-D20', 'the instant ignores the fraction', 'date', ' + d.micro : Nat)', ' + 0 : Nat)', 'text_order_is_instant_order_at_utc'],
  ['OB-D21', 'the instant ignores the second', 'date', '((d.hour * 60 + d.minute) * 60 + d.second) * 1000000', '((d.hour * 60 + d.minute) * 60) * 1000000', 'text_order_is_instant_order_at_utc'],
  ['OB-D22', 'the digit range starts below 0', 'date', "if '0' ≤ c ∧ c ≤ '9'", "if '/' ≤ c ∧ c ≤ '9'", 'every_other_form_is_malformed'],
  ['OB-D23', 'the digit range ends above 9', 'date', "if '0' ≤ c ∧ c ≤ '9'", "if '0' ≤ c ∧ c ≤ ':'", 'every_other_form_is_malformed'],
];

if (import.meta.url === `file://${process.argv[1]}`) {
  const ledger = process.argv.includes('--needles');
  if (ledger) {
    let bad = 0;
    for (const [id, , file, needle] of MUTANTS) {
      const n = readFileSync(FILES[file], 'utf8').split(needle).length - 1;
      if (n !== 1) { console.log(id, 'NEEDLE-' + n); bad++; }
    }
    console.log(bad === 0 ? 'every needle applies once' : bad + ' needles do not apply once');
    process.exit(bad === 0 ? 0 : 1);
  }
}

const SOURCES = {
  model: 'CardanoKeri/OobiBoard.lean',
  date: 'CardanoKeri/OobiBoardDate.lean',
  calendar: 'CardanoKeri/OobiBoardCalendar.lean',
  support: 'CardanoKeri/OobiBoardSupport.lean',
  goals: 'CardanoKeri/OobiBoardGoals.lean',
};
const modOf = file => 'CardanoKeri.' + file.replace(/^CardanoKeri\//, '').replace(/\.lean$/, '');
const stemOf = file => file.replace(/^CardanoKeri\//, '').replace(/\.lean$/, '');
const read = file => readFileSync(join(LEAN, file), 'utf8');
const write = (file, text) => writeFileSync(join(LEAN, file), text);

function failuresOf(text) {
  const out = [];
  for (const m of text.matchAll(/error: (CardanoKeri\/\w+\.lean):(\d+):\d+:/g)) out.push({ file: m[1], line: +m[2] });
  return out;
}

function declarationAt(source, line) {
  const lines = source.split('\n');
  let found = null;
  for (let i = 0; i < Math.min(line, lines.length); i++) {
    const m = lines[i].match(/^(theorem|def|structure|inductive|abbrev|instance) (\w+)/);
    if (m) found = { kind: m[1], name: m[2], start: i };
  }
  return found;
}

function sorried(source, failing) {
  const lines = source.split('\n');
  const spans = new Map();
  for (const f of failing) {
    const d = declarationAt(source, f.line);
    if (!d || d.kind !== 'theorem') return null;
    spans.set(d.start, d);
  }
  const edits = [...spans.keys()].sort((a, b) => b - a);
  for (const start of edits) {
    let end = start + 1;
    while (end < lines.length && !/^(theorem|def|structure|inductive|abbrev|instance|namespace|end|\/--|\/-!|open|#print|set_option)/.test(lines[end])) end++;
    let k = start;
    while (k < end && !/:=\s*(by\b.*)?$/.test(lines[k])) k++;
    if (k >= end) return null;
    lines.splice(k, end - k, lines[k].slice(0, lines[k].search(/:=\s*(by\b.*)?$/)) + ':= by', '  sorry', '');
  }
  return lines.join('\n');
}

function qualifiedFailures(text) {
  const out = new Set();
  const unresolved = [];
  for (const f of failuresOf(text)) {
    const d = declarationAt(read(f.file), f.line);
    out.add(stemOf(f.file) + ':' + (d ? d.kind + ' ' + d.name : 'outside any declaration'));
  }
  return [...out];
}

function evaluate() {
  const failing = new Set();
  const backups = new Map();
  const save = file => { if (!backups.has(file)) backups.set(file, read(file)); };
  try {
    for (const key of ['date', 'model']) {
      const r = run(['build', modOf(SOURCES[key])]);
      if (r.status !== 0) {
        const q = qualifiedFailures(r.stdout + r.stderr);
        if (q.length === 0) return { setup: (r.stdout + r.stderr).slice(-1500) };
        return { setup: 'the edited ' + key + ' module does not build: ' + q.join(', ') };
      }
    }
    for (const key of ['calendar', 'support']) {
      const r = run(['build', modOf(SOURCES[key])]);
      if (r.status === 0) continue;
      const text = r.stdout + r.stderr;
      const fails = failuresOf(text).filter(f => f.file === SOURCES[key]);
      if (failuresOf(text).some(f => f.file !== SOURCES[key])) {
        for (const q of qualifiedFailures(text)) failing.add(q);
        return { setup: 'a module that the lemma module imports fails: ' + [...failing].join(', ') };
      }
      for (const q of qualifiedFailures(text)) failing.add(q);
      save(SOURCES[key]);
      const variant = sorried(read(SOURCES[key]), fails);
      if (variant === null) return { setup: 'a failing declaration of ' + key + ' is not a theorem', failing: [...failing] };
      write(SOURCES[key], variant);
      const r2 = run(['build', modOf(SOURCES[key])]);
      if (r2.status !== 0) return { setup: 'the variant of ' + key + ' does not build', failing: [...failing] };
    }
    const g = run(['build', modOf(SOURCES.goals)]);
    if (g.status !== 0) for (const q of qualifiedFailures(g.stdout + g.stderr)) failing.add(q);
    return { failing: [...failing].sort() };
  } finally {
    for (const [file, text] of backups) write(file, text);
  }
}

if (import.meta.url === `file://${process.argv[1]}` && !process.argv.includes('--needles')) {
  const only = process.argv.slice(2).filter(a => !a.startsWith('--'));
  const originals = { model: read(SOURCES.model), date: read(SOURCES.date) };
  const results = [];
  try {
    const control = evaluate();
    console.log('CONTROL', JSON.stringify(control));
    if (control.setup || control.failing.length) throw new Error('control is not clean');
    for (const [id, what, file, needle, replacement] of MUTANTS) {
      if (only.length && !only.includes(id)) continue;
      const count = originals[file].split(needle).length - 1;
      if (count !== 1) { results.push({ id, what, verdict: 'NEEDLE-' + count }); console.log(id, 'NEEDLE-' + count); continue; }
      write(SOURCES[file], originals[file].replace(needle, replacement));
      let r;
      try { r = evaluate(); } finally { write(SOURCES[file], originals[file]); }
      const verdict = r.setup ? 'SETUP-FAILURE' : (r.failing.length ? 'KILLED' : 'SURVIVED');
      results.push({ id, what, verdict, failing: r.failing ?? [], setup: r.setup });
      console.log(id, verdict, JSON.stringify(r.failing ?? r.setup));
    }
  } finally {
    write(SOURCES.model, originals.model);
    write(SOURCES.date, originals.date);
    run(['build', modOf(SOURCES.goals)]);
  }
  console.log('RESULT ' + JSON.stringify(results));
}
