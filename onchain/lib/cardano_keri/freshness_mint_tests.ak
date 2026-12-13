//// Stories of the attestation minting policy (#731, slice 2), each bound to its Lean name and to the invariant of the
//// slice it carries. The expected verdicts below are written here from the Lean's statements and from the real
//// signed bytes, not read from the generated rows, so a row that the generator mislabels cannot hide a policy that
//// agrees with it. The rows themselves are run by `freshness_mint_vectors`.

use aiken/collection/list
use cardano_keri/freshness.{attestation_name}
use cardano_keri/freshness_mint.{
  DuplicateWitness, ExpiredValidity, FutureDated, MalformedReply, Minted,
  NoReplies, NotCheckpointState, Refused, ReplyNotHeld, UnlistedWitness,
}
use cardano_keri/freshness_mint_vectors.{
  MintRow, row_date_equal_to_upper, row_date_floors_999999_micro,
  row_date_floors_one_micro, row_date_oldest_is_not_first,
  row_date_one_micro_after_upper, row_real_sn0_against_sn0,
  row_real_sn0_against_sn1, row_real_sn1_all_six, row_real_sn1_file_order,
  row_real_sn1_flipped_signature, row_real_sn1_four, row_real_sn1_one,
  row_real_sn1_roster_differs, row_real_sn1_threshold_differs, rows, run,
}

fn minted_count(r: MintRow) -> Int {
  when run(r) is {
    Minted(p) -> p.attestation.count
    Refused(_) -> -1
  }
}

fn attested_at(r: MintRow) -> Int {
  when run(r) is {
    Minted(p) -> p.attestation.attested_at
    Refused(_) -> -1
  }
}

// --- real-replies-accepted -------------------------------------------------------------------------

test real_replies_of_the_state_mint() {
  minted_count(row_real_sn1_all_six()) == 6 && minted_count(row_real_sn1_four()) == 4 && minted_count(
    row_real_sn1_one(),
  ) == 1
}

test real_replies_of_the_earlier_state_mint_against_their_own_datum() {
  minted_count(row_real_sn0_against_sn0()) == 6
}

test real_replies_of_the_earlier_state_are_refused_by_the_advanced_checkpoint() {
  run(row_real_sn0_against_sn1()) == Refused(NotCheckpointState)
}

test one_flipped_signature_byte_is_refused() {
  run(row_real_sn1_flipped_signature()) == Refused(ReplyNotHeld)
}

test replies_in_file_order_are_not_strictly_increasing() {
  run(row_real_sn1_file_order()) == Refused(DuplicateWitness)
}

// --- roster-bound (forged-roster-refused) ------------------------------------------------------------

test a_roster_other_than_the_checkpoints_is_refused() {
  run(row_real_sn1_roster_differs()) == Refused(NotCheckpointState)
}

test a_threshold_other_than_the_checkpoints_is_refused() {
  run(row_real_sn1_threshold_differs()) == Refused(NotCheckpointState)
}

// --- dates (mint_dates_bounded) ------------------------------------------------------------------------

test the_attested_time_floors_to_the_millisecond() {
  attested_at(row_date_floors_999999_micro()) == 1_767_225_605_999 && attested_at(
    row_date_floors_one_micro(),
  ) == 1_767_225_607_000
}

test the_attested_time_is_the_oldest_reply() {
  attested_at(row_date_oldest_is_not_first()) == 1_767_225_603_000
}

test a_reply_at_the_upper_bound_is_accepted_and_one_microsecond_after_is_not() {
  attested_at(row_date_equal_to_upper()) == 1_767_225_650_000 && run(
    row_date_one_micro_after_upper(),
  ) == Refused(FutureDated)
}

// --- mint-follows-the-model: every refusal of the model the chain decides is exercised -----------------

fn has_row(expect_refusal: freshness_mint.MintRefusal) -> Bool {
  list.any(rows(), fn(r) { r.expected == Refused(expect_refusal) })
}

test every_refusal_of_the_chain_has_a_row() {
  and {
    has_row(ExpiredValidity),
    has_row(NoReplies),
    has_row(ReplyNotHeld),
    has_row(DuplicateWitness),
    has_row(NotCheckpointState),
    has_row(UnlistedWitness),
    has_row(FutureDated),
    has_row(MalformedReply),
  }
}

test accepted_rows_name_what_they_attest() {
  list.all(
    rows(),
    fn(r) {
      when r.expected is {
        Minted(p) -> attestation_name(p) == r.name
        Refused(_) -> r.name == #""
      }
    },
  )
}
