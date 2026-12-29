//// The amounts and times of the claimed and suspended checkpoint (Lean `Suspension`): what the output of each form
//// holds beside the version 2 facts, when a claim was opened and when its window has passed, and who must be paid.

use aiken/interval.{Finite, Interval, IntervalBound}
use cardano/assets.{lovelace_of}
use cardano/transaction.{Output, ValidityRange}
use cardano_keri/checkpoint/datum.{
  CheckpointClaimed, CheckpointDatumV2, CheckpointSuspended, ClaimRecorded,
  NoRecord, Recorded, RotationRecorded,
}
use cardano_keri/checkpoint/refund

/// The freeze bond the output holds (Lean `SState.bHeld`, before the frozen flag): a suspended checkpoint paid it out.
pub fn bond_of(recorded: Recorded, freeze_bond: Int) -> Int {
  when recorded is {
    RotationRecorded(_) -> 0
    _ -> freeze_bond
  }
}

/// The claimant's stake the output holds (Lean `SState.stakeHeld`).
pub fn stake_of(recorded: Recorded) -> Int {
  when recorded is {
    ClaimRecorded(claim) -> claim.stake
    _ -> 0
  }
}

/// The datum of the same form over other live facts.
pub fn write_form(live: CheckpointDatumV2, recorded: Recorded) -> Data {
  when recorded is {
    NoRecord -> datum.write(live)
    ClaimRecorded(claim) ->
      datum.write_suspension(CheckpointClaimed { live, claim })
    RotationRecorded(rotation) ->
      datum.write_suspension(CheckpointSuspended { live, rotation })
  }
}

/// The exclusive upper bound of a validity range with both bounds finite and at most `window` apart: the time a claim
/// records as its opening. `None` for any other range.
pub fn opening_time(range: ValidityRange, window: Int) -> Option<Int> {
  let Interval { lower_bound, upper_bound } = range
  when (lower_bound.bound_type, upper_bound.bound_type) is {
    (Finite(from), Finite(to)) -> {
      let until = if upper_bound.is_inclusive {
        to + 1
      } else {
        to
      }
      if until - from <= window {
        Some(until)
      } else {
        None
      }
    }
    _ -> None
  }
}

/// The claim's window has passed for the whole validity range (Lean `settle`, `c.openedAt + p.window ≤ t`).
pub fn window_passed(range: ValidityRange, opened_at: Int, window: Int) -> Bool {
  let IntervalBound { bound_type, .. } = range.lower_bound
  when bound_type is {
    Finite(from) -> opened_at + window <= from
    _ -> False
  }
}

/// The output pays the recorded address bytes on this network at least `required` lovelace.
pub fn pays(
  network_id: Int,
  output: Output,
  recipient: ByteArray,
  required: Int,
) -> Bool {
  refund.ledger_bytes(network_id, output.address) == Some(recipient) && lovelace_of(
    output.value,
  ) >= required
}
