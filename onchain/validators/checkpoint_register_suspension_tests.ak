//// The claim, settlement and refutation transactions of the checkpoint validator, one condition broken at a time. The
//// Lean rows decide which actions are accepted; these pin the amounts, the times, the recipients and the successor a
//// transaction must carry.

use aiken/interval.{Finite, Interval, IntervalBound, NegativeInfinity}
use aiken/primitive/bytearray
use cardano/address.{from_verification_key}
use cardano/transaction.{InlineDatum, Output, OutputReference, Transaction}
use cardano_keri/checkpoint/datum.{SuspensionClaim}
use cardano_keri/testing/registry_fixture.{
  application_policy, registry_name, state_policy,
}
use checkpoint_register
use suspension_fixture.{
  advance, change_policy, checkpoint_output, claim, claim_attested, claim_policy,
  claimed, d_reg, donating, freeze_bond, from_slot, key_of, live, mc, network_id,
  no_record, nothing, opening, paid, paid_naming, paid_untagged, premium,
  refute_earlier, rotation_attested, settle, spending, spent_ref, stake, suspend,
  suspended, time, top_up, treasury_amount, unit, window,
}

fn run_spend(redeemer: Data, tx: Transaction) -> Bool {
  expect action: checkpoint_register.SpendRedeemer = redeemer
  checkpoint_register.checkpoint_register.spend(
    state_policy(),
    registry_name(),
    change_policy,
    #"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
    #"ffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
    network_id,
    d_reg,
    freeze_bond,
    premium,
    application_policy(),
    window,
    stake,
    treasury_amount,
    claim_policy,
    None,
    action,
    spent_ref(),
    tx,
  )
}

/// What an unfrozen checkpoint with nothing recorded with a pool of two units holds.
const held: Int = 112_000_000

const claimant: Int = 4

const refuter: Int = 2

fn before() {
  live(0, 0, False, False, False)
}

fn bet() -> SuspensionClaim {
  claim(claimant, 2, 20, 2)
}

// ---------------------------------------------------------------------
// Opening a claim
// ---------------------------------------------------------------------

/// A claim opened at slot 2, its successor holding the claim given and the
/// lovelace given.
fn opened(recorded: SuspensionClaim, lovelace: Int) -> Transaction {
  opening(
    spending(
      no_record(before()),
      held,
      checkpoint_output(claimed(before(), recorded), lovelace),
      [],
      claim_attested(),
      2,
    ),
    2,
  )
}

test a_claim_locks_the_stake_and_records_its_opening() {
  run_spend(suspend(), opened(bet(), held + stake))
}

test a_claim_refuses_a_stake_one_lovelace_short() fail {
  run_spend(suspend(), opened(bet(), held + stake - 1))
}

test a_claim_refuses_a_stake_one_lovelace_over() fail {
  run_spend(suspend(), opened(bet(), held + stake + 1))
}

test a_claim_refuses_a_datum_recording_another_stake() fail {
  run_spend(
    suspend(),
    opened(SuspensionClaim { ..bet(), stake: stake - 1 }, held + stake),
  )
}

test a_claim_refuses_an_opening_one_millisecond_early() fail {
  run_spend(
    suspend(),
    opened(SuspensionClaim { ..bet(), opened_at: time(2) - 1 }, held + stake),
  )
}

test a_claim_refuses_a_claimant_of_another_network() fail {
  run_spend(
    suspend(),
    opened(
      SuspensionClaim {
        ..bet(),
        suspender: bytearray.concat(#"60", key_of(claimant)),
      },
      held + stake,
    ),
  )
}

test a_claim_refuses_a_claimant_no_output_can_pay() fail {
  run_spend(
    suspend(),
    opened(
      SuspensionClaim { ..bet(), suspender: key_of(claimant) },
      held + stake,
    ),
  )
}

fn ranged(from: Int, to: Int) -> Transaction {
  Transaction {
    ..opened(SuspensionClaim { ..bet(), opened_at: to }, held + stake),
    validity_range: Interval {
      lower_bound: IntervalBound(Finite(from), True),
      upper_bound: IntervalBound(Finite(to), False),
    },
  }
}

test a_claim_accepts_a_range_as_wide_as_the_window() {
  run_spend(suspend(), ranged(time(2) - window, time(2)))
}

test a_claim_refuses_a_range_wider_than_the_window() fail {
  run_spend(suspend(), ranged(time(2) - window - 1, time(2)))
}

test a_claim_refuses_a_range_with_no_start() fail {
  run_spend(
    suspend(),
    Transaction {
      ..opened(bet(), held + stake),
      validity_range: Interval {
        lower_bound: IntervalBound(NegativeInfinity, False),
        upper_bound: IntervalBound(Finite(time(2)), False),
      },
    },
  )
}

test a_claim_refuses_a_successor_that_changes_a_live_fact() fail {
  run_spend(
    suspend(),
    opening(
      spending(
        no_record(before()),
        held,
        checkpoint_output(
          claimed(live(0, 1, False, False, False), bet()),
          held + stake,
        ),
        [],
        claim_attested(),
        2,
      ),
      2,
    ),
  )
}

test a_claim_refuses_a_successor_off_the_checkpoint_address() fail {
  let tx = opened(bet(), held + stake)
  expect [successor, ..] = tx.outputs
  run_spend(
    suspend(),
    Transaction {
      ..tx,
      outputs: [
        Output { ..successor, address: from_verification_key(key_of(claimant)) },
      ],
    },
  )
}

// ---------------------------------------------------------------------
// Settlement
// ---------------------------------------------------------------------

/// The claim of slot 2 settled with a validity range starting at `from`, the
/// outputs after the suspended successor given.
fn settling(
  successor: Data,
  lovelace: Int,
  others: List<Output>,
  redeemers: Int,
  from: Int,
) -> Transaction {
  Transaction {
    ..from_slot(
      spending(
        claimed(before(), bet()),
        held + stake,
        checkpoint_output(successor, lovelace),
        others,
        nothing(),
        redeemers,
      ),
      5,
    ),
    validity_range: Interval {
      lower_bound: IntervalBound(Finite(from), True),
      upper_bound: IntervalBound(Finite(from + 1_000), False),
    },
  }
}

fn settled_tip() -> Data {
  suspended(before(), 2, 20)
}

/// What the suspended successor holds: the freeze bond and the stake are gone.
const after_settlement: Int = 107_000_000

fn payout() -> List<Output> {
  [paid(claimant, freeze_bond + stake)]
}

test settlement_is_accepted_at_the_end_of_the_window() {
  run_spend(
    settle(1),
    settling(settled_tip(), after_settlement, payout(), 1, time(2) + window),
  )
}

test settlement_is_refused_one_millisecond_before() fail {
  run_spend(
    settle(1),
    settling(settled_tip(), after_settlement, payout(), 1, time(2) + window - 1),
  )
}

test settlement_refuses_a_claimant_paid_one_lovelace_short() fail {
  run_spend(
    settle(1),
    settling(
      settled_tip(),
      after_settlement,
      [paid(claimant, freeze_bond + stake - 1)],
      1,
      time(5),
    ),
  )
}

test settlement_refuses_a_payment_to_another_address() fail {
  run_spend(
    settle(1),
    settling(
      settled_tip(),
      after_settlement,
      [paid(refuter, freeze_bond + stake)],
      1,
      time(5),
    ),
  )
}

test settlement_refuses_a_second_script_in_its_transaction() fail {
  run_spend(
    settle(1),
    settling(settled_tip(), after_settlement, payout(), 2, time(5)),
  )
}

test settlement_refuses_a_successor_that_keeps_the_freeze_bond() fail {
  run_spend(
    settle(1),
    settling(
      settled_tip(),
      after_settlement + freeze_bond,
      payout(),
      1,
      time(5),
    ),
  )
}

test settlement_refuses_another_recorded_rotation() fail {
  run_spend(
    settle(1),
    settling(suspended(before(), 2, 21), after_settlement, payout(), 1, time(5)),
  )
}

test settlement_refuses_a_successor_with_no_record() fail {
  run_spend(
    settle(1),
    settling(no_record(before()), after_settlement, payout(), 1, time(5)),
  )
}

test settlement_refuses_a_payment_naming_no_input() fail {
  run_spend(
    settle(1),
    settling(
      settled_tip(),
      after_settlement,
      [paid_untagged(claimant, freeze_bond + stake)],
      1,
      time(5),
    ),
  )
}

test settlement_refuses_a_payment_naming_another_input() fail {
  run_spend(
    settle(1),
    settling(
      settled_tip(),
      after_settlement,
      [paid_naming(claimant, freeze_bond + stake, other_ref())],
      1,
      time(5),
    ),
  )
}

test settlement_refuses_a_payment_naming_a_bare_reference() fail {
  let reference: Data = spent_ref()
  let bare = Output {
    ..paid_untagged(claimant, freeze_bond + stake),
    datum: InlineDatum(reference),
  }
  run_spend(
    settle(1),
    settling(settled_tip(), after_settlement, [bare], 1, time(5)),
  )
}

/// Some other input of the transaction, whose payments the settlement's must not be taken for.
fn other_ref() -> OutputReference {
  OutputReference { transaction_id: #"0b", output_index: 3 }
}

// ---------------------------------------------------------------------
// Refutation
// ---------------------------------------------------------------------

/// What the refuter is due: the premium and the stake less the treasury's.
const refuter_due: Int = 6_000_000

/// What the advanced successor holds: its pool paid the premium.
const after_refutation: Int = 110_000_000

fn refuting(others: List<Output>, redeemers: Int) -> Transaction {
  spending(
    claimed(before(), bet()),
    held + stake,
    checkpoint_output(
      no_record(live(2, 1, False, False, False)),
      after_refutation,
    ),
    others,
    rotation_attested(),
    redeemers,
  )
}

fn refuted(others: List<Output>) -> Transaction {
  donating(refuting(others, 3), treasury_amount)
}

test a_refutation_pays_the_refuter_and_donates_the_treasury_amount() {
  run_spend(advance(1, False), refuted([paid(refuter, refuter_due)]))
}

test a_refutation_refuses_a_refuter_paid_one_lovelace_short() fail {
  run_spend(advance(1, False), refuted([paid(refuter, refuter_due - 1)]))
}

test a_refutation_refuses_a_refuter_paid_by_an_output_naming_no_input() fail {
  run_spend(advance(1, False), refuted([paid_untagged(refuter, refuter_due)]))
}

test a_refutation_refuses_a_missing_payee_output() fail {
  run_spend(advance(1, False), refuted([]))
}

test a_refutation_refuses_the_successor_as_its_payee() fail {
  run_spend(advance(0, False), refuted([paid(refuter, refuter_due)]))
}

test a_refutation_refuses_no_donation() fail {
  run_spend(
    advance(1, False),
    refuting([paid(refuter, refuter_due + treasury_amount)], 3),
  )
}

test a_refutation_refuses_a_donation_one_lovelace_short() fail {
  run_spend(
    advance(1, False),
    donating(refuting([paid(refuter, refuter_due + 1)], 3), treasury_amount - 1),
  )
}

test a_refutation_refuses_a_donation_one_lovelace_over() fail {
  run_spend(
    advance(1, False),
    donating(refuting([paid(refuter, refuter_due)], 3), treasury_amount + 1),
  )
}

test a_refutation_refuses_a_fourth_script_in_its_transaction() fail {
  run_spend(
    advance(1, False),
    donating(refuting([paid(refuter, refuter_due)], 4), treasury_amount),
  )
}

/// A claim whose checkpoint has an empty pool: the refuter is still due its share.
test a_refutation_of_an_unfunded_checkpoint_still_pays_the_share() {
  let empty = held - premium
  run_spend(
    advance(1, False),
    donating(
      spending(
        claimed(before(), bet()),
        empty + stake,
        checkpoint_output(no_record(live(2, 1, False, False, False)), empty),
        [paid(refuter, stake - treasury_amount)],
        rotation_attested(),
        3,
      ),
      treasury_amount,
    ),
  )
}

// ---------------------------------------------------------------------
// Refuting a claim by an earlier rotation
// ---------------------------------------------------------------------

/// The claim at sequence number 4, refuted by the rotation at 2 that precedes it: the successor is the rotation's.
fn refuting_earlier(others: List<Output>, redeemers: Int) -> Transaction {
  spending(
    claimed(before(), claim(claimant, 4, 40, 2)),
    held + stake,
    checkpoint_output(
      no_record(live(2, 1, False, False, False)),
      after_refutation,
    ),
    others,
    rotation_attested(),
    redeemers,
  )
}

fn refuted_earlier(others: List<Output>) -> Transaction {
  donating(refuting_earlier(others, 3), treasury_amount)
}

test an_earlier_refutation_pays_the_refuter_and_donates_the_treasury_amount() {
  run_spend(refute_earlier(1), refuted_earlier([paid(refuter, refuter_due)]))
}

test an_earlier_refutation_refuses_a_refuter_paid_one_lovelace_short() fail {
  run_spend(
    refute_earlier(1),
    refuted_earlier([paid(refuter, refuter_due - 1)]),
  )
}

test an_earlier_refutation_refuses_a_refuter_paid_by_an_output_naming_no_input() fail {
  run_spend(
    refute_earlier(1),
    refuted_earlier([paid_untagged(refuter, refuter_due)]),
  )
}

test an_earlier_refutation_refuses_a_missing_payee_output() fail {
  run_spend(refute_earlier(1), refuted_earlier([]))
}

test an_earlier_refutation_refuses_the_successor_as_its_payee() fail {
  run_spend(refute_earlier(0), refuted_earlier([paid(refuter, refuter_due)]))
}

test an_earlier_refutation_refuses_no_donation() fail {
  run_spend(
    refute_earlier(1),
    refuting_earlier([paid(refuter, refuter_due + treasury_amount)], 3),
  )
}

test an_earlier_refutation_refuses_a_donation_one_lovelace_short() fail {
  run_spend(
    refute_earlier(1),
    donating(
      refuting_earlier([paid(refuter, refuter_due + 1)], 3),
      treasury_amount - 1,
    ),
  )
}

test an_earlier_refutation_refuses_a_donation_one_lovelace_over() fail {
  run_spend(
    refute_earlier(1),
    donating(
      refuting_earlier([paid(refuter, refuter_due)], 3),
      treasury_amount + 1,
    ),
  )
}

test an_earlier_refutation_refuses_a_fourth_script_in_its_transaction() fail {
  run_spend(
    refute_earlier(1),
    donating(refuting_earlier([paid(refuter, refuter_due)], 4), treasury_amount),
  )
}

test an_earlier_refutation_refuses_the_refuter_paid_only_the_premium() fail {
  run_spend(refute_earlier(1), refuted_earlier([paid(refuter, premium)]))
}

// ---------------------------------------------------------------------
// Lifting a suspension
// ---------------------------------------------------------------------

/// The lift of the suspension at sequence number 2 with the redeemer's
/// successor option.
fn lifting(lovelace: Int) -> Transaction {
  spending(
    suspended(before(), 2, 20),
    after_settlement,
    checkpoint_output(no_record(live(2, 1, False, False, False)), lovelace),
    [paid(refuter, premium)],
    rotation_attested(),
    3,
  )
}

test a_lift_posts_the_freeze_bond_again() {
  run_spend(advance(1, False), lifting(after_refutation))
}

test a_lift_refuses_a_successor_without_the_freeze_bond() fail {
  run_spend(advance(1, False), lifting(after_refutation - freeze_bond))
}

test a_lift_refuses_the_deposit_option() fail {
  run_spend(advance(1, True), lifting(after_refutation))
}

// ---------------------------------------------------------------------
// Topping up while claimed
// ---------------------------------------------------------------------

fn topping_up(successor: Data, lovelace: Int) -> Transaction {
  spending(
    claimed(before(), bet()),
    held + stake,
    checkpoint_output(successor, lovelace),
    [],
    nothing(),
    1,
  )
}

test a_top_up_keeps_the_claim() {
  run_spend(
    top_up(2 * unit),
    topping_up(
      claimed(live(0, 0, False, False, True), bet()),
      held + stake + 2 * unit,
    ),
  )
}

test a_top_up_refuses_another_claimed_digest() fail {
  run_spend(
    top_up(2 * unit),
    topping_up(
      claimed(live(0, 0, False, False, True), claim(claimant, 2, 21, 2)),
      held + stake + 2 * unit,
    ),
  )
}

test a_top_up_refuses_a_successor_that_drops_the_claim() fail {
  run_spend(
    top_up(2 * unit),
    topping_up(
      no_record(live(0, 0, False, False, True)),
      held + stake + 2 * unit,
    ),
  )
}

test a_top_up_refuses_to_take_the_stake() fail {
  run_spend(
    top_up(2 * unit),
    topping_up(claimed(live(0, 0, False, False, True), bet()), held + 2 * unit),
  )
}

test the_amounts_are_the_rows_amounts() {
  held == mc + 107 * unit && after_settlement == mc + 102 * unit && after_refutation == mc + 105 * unit
}
