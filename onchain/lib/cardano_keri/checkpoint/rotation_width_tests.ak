//// The width of the next threshold a rotation declares. Lean's `rotationValid` admits a rotation whose next threshold
//// covers at most as many positions as the next commitments it declares (`Threshold.fitsNextKeys`), and keripy 1.3.5
//// persists them (a threshold of fewer weights than commitments), refusing more weights than commitments. The state
//// such a rotation creates can authorize no later rotation: `Threshold.satisfied` needs the weights to number exactly
//// the keys. Each case is keripy's own signed rotation (offchain/test/keri-fixtures/rotation_width.py), W00 the control.

use aiken/collection/list
use cardano_keri/checkpoint/advance.{
  AdvEventBinding, AdvMessageInvalid, AdvanceEvidence, AdvancePredicateInvalid,
  AdvancePredicateValid, advance_predicate,
}
use cardano_keri/checkpoint/datum.{
  DatumInvalid, DatumValid, KeyStateView, NextIllFormed,
  key_state_after_rotation_well_formed,
}
use cardano_keri/checkpoint/message.{
  Eq8CreatedIllFormed, SpentCheckpoint, deriveAidAssetName,
}
use cardano_keri/checkpoint/registration.{QualifiedSpelling}
use cardano_keri/checkpoint/rotation_width_expected as expected
use cardano_keri/checkpoint/split.{SignedFact, signed_ok, transition_ok}
use cardano_keri/checkpoint/threshold.{
  DeclarationWidth, UnsatisfiableClause, Unweighted, Weight, Weighted, evaluate,
  spans,
}

fn half() -> Weight {
  Weight { num: 1, den: 2 }
}

fn spent(aid_raw: ByteArray, next_keys: List<ByteArray>) -> SpentCheckpoint {
  SpentCheckpoint {
    network_id: 0,
    policy_id: #"00",
    aid_asset_name: deriveAidAssetName(aid_raw),
    txid: #"00",
    index: 0,
    cesr_aid: aid_raw,
    witnesses: [],
    next_keys,
    next_threshold: Unweighted(2),
    seq: 0,
    native_sn: 0,
  }
}

fn successor(
  aid_raw: ByteArray,
  cur_keys: List<ByteArray>,
  next_keys: List<ByteArray>,
  next_threshold: threshold.Threshold,
) -> KeyStateView {
  KeyStateView {
    cesr_aid: aid_raw,
    cur_keys,
    cur_threshold: Unweighted(2),
    next_keys,
    next_threshold,
    witnesses: [],
    toad: 0,
    seq: 1,
    native_sn: 1,
  }
}

fn evidence(body: ByteArray, sigs: List<(Int, ByteArray)>) -> AdvanceEvidence {
  AdvanceEvidence {
    event_bytes: body,
    wit_cut: [],
    wit_add: [],
    ctrl_sigs: sigs,
    wit_receipts: [],
  }
}

fn fact_of(
  spent: SpentCheckpoint,
  new: KeyStateView,
  e: AdvanceEvidence,
) -> SignedFact {
  SignedFact {
    event_bytes: e.event_bytes,
    cur_keys: new.cur_keys,
    cur_threshold: new.cur_threshold,
    witnesses: new.witnesses,
    toad: new.toad,
    spent_next_keys: spent.next_keys,
    spent_next_threshold: spent.next_threshold,
    ctrl_sigs: e.ctrl_sigs,
    wit_receipts: e.wit_receipts,
  }
}

/// Whether the rotation is admitted by the advance predicate and by both policies' checks.
fn admitted(
  aid_raw: ByteArray,
  aid: ByteArray,
  cur_keys: List<ByteArray>,
  cur_texts: List<ByteArray>,
  spent_next: List<ByteArray>,
  body: ByteArray,
  sigs: List<(Int, ByteArray)>,
  next_keys: List<ByteArray>,
  next_threshold: threshold.Threshold,
) -> (Bool, Bool) {
  let s = spent(aid_raw, spent_next)
  let new = successor(aid_raw, cur_keys, next_keys, next_threshold)
  let q = QualifiedSpelling { aid, cur_keys: cur_texts }
  let e = evidence(body, sigs)
  (
    advance_predicate(s, new, q, e) == AdvancePredicateValid,
    signed_ok(fact_of(s, new, e)) && transition_ok(s, new, q, e),
  )
}

test the_control_with_as_many_weights_as_commitments_is_admitted() {
  admitted(
    expected.w00_aid_raw,
    expected.w00_aid,
    expected.w00_cur_keys,
    expected.w00_cur_texts,
    expected.w00_spent_next_keys,
    expected.w00_body,
    expected.w00_ctrl_sigs,
    expected.w00_next_keys,
    Weighted([[half(), half()]]),
  ) == (True, True)
}

test a_rotation_declaring_two_weights_over_three_commitments_is_admitted() {
  admitted(
    expected.w01_aid_raw,
    expected.w01_aid,
    expected.w01_cur_keys,
    expected.w01_cur_texts,
    expected.w01_spent_next_keys,
    expected.w01_body,
    expected.w01_ctrl_sigs,
    expected.w01_next_keys,
    Weighted([[half(), half()]]),
  ) == (True, True)
}

test a_rotation_declaring_one_weight_over_three_commitments_is_admitted() {
  admitted(
    expected.w02_aid_raw,
    expected.w02_aid,
    expected.w02_cur_keys,
    expected.w02_cur_texts,
    expected.w02_spent_next_keys,
    expected.w02_body,
    expected.w02_ctrl_sigs,
    expected.w02_next_keys,
    Weighted([[Weight { num: 1, den: 1 }]]),
  ) == (True, True)
}

test a_rotation_declaring_more_weights_than_commitments_is_refused() {
  let s = spent(expected.w03_aid_raw, expected.w03_spent_next_keys)
  let new = successor(
    expected.w03_aid_raw,
    expected.w03_cur_keys,
    expected.w03_next_keys,
    Weighted([[half(), half(), half()]]),
  )
  let q = QualifiedSpelling {
    aid: expected.w03_aid,
    cur_keys: expected.w03_cur_texts,
  }
  let e = evidence(expected.w03_body, expected.w03_ctrl_sigs)
  advance_predicate(s, new, q, e) == AdvancePredicateInvalid(
    AdvMessageInvalid(Eq8CreatedIllFormed(NextIllFormed(DeclarationWidth))),
  ) && !transition_ok(s, new, q, e)
}

// ---- the declaration verdict of the created state

test the_created_state_may_declare_fewer_weights_than_commitments() {
  let new = successor(
    expected.w01_aid_raw,
    expected.w01_cur_keys,
    expected.w01_next_keys,
    Weighted([[half(), half()]]),
  )
  key_state_after_rotation_well_formed(new) == DatumValid
}

test the_created_state_still_needs_each_clause_to_reach_one() {
  let new = successor(
    expected.w01_aid_raw,
    expected.w01_cur_keys,
    expected.w01_next_keys,
    Weighted([[half()]]),
  )
  key_state_after_rotation_well_formed(new) == DatumInvalid(
    NextIllFormed(UnsatisfiableClause),
  )
}

// ---- what such a state can authorize afterwards: nothing

test a_state_declaring_fewer_weights_than_commitments_authorizes_no_rotation() {
  let rule = Weighted([[half(), half()]])
  let every_subset = [[], [0], [1], [2], [0, 1], [0, 2], [1, 2], [0, 1, 2]]
  !spans(rule, 3) && list.all(every_subset, fn(who) { !evaluate(rule, 3, who) })
}
