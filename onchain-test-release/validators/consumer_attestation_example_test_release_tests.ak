//// The example consumer of the freshness attestation, against hand-built transactions (#731, slice 3a). The consumer authenticates the
//// checkpoint with the consumer predicate of the registry and applies the check of the attestation library (`wallet_fresh`) with the
//// attestation token read as a reference input; each refusal is a failure of the script. Test-only; not a part of the shipped blueprint.

use aiken/builtin
use aiken/interval.{Finite, Interval, IntervalBound}
use cardano/address.{Address, Script}
use cardano/assets.{PolicyId, from_lovelace}
use cardano/transaction.{
  InlineDatum, Input, Output, OutputReference, Transaction, placeholder,
}
use cardano_keri/consumer.{Context, Params, Token, registry_asset}
use cardano_keri/consumer_checkpoint_datum_check.{live_datum}
use cardano_keri/consumer_identity_bytes as concrete
use cardano_keri/consumer_identity_check.{IdentityVector, context_of}
use cardano_keri/consumer_identity_vectors.{vector_transferable_aid}
use cardano_keri/freshness.{
  Attestation, Position, PresentedAttestation, attestation_name, live_position,
}
use consumer_attestation_example_test_release

/// The attestation policy the contract fixes.
const attestation_policy: PolicyId =
  #"a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7"

fn params() -> Params {
  Params { d: 3, b: 2, p: 1, w: 3_000 }
}

fn checkpoint_output(t: Token, datum: Data) -> Output {
  Output {
    address: Address {
      payment_credential: Script(
        #"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
      ),
      stake_credential: None,
    },
    value: from_lovelace(3000000) |> assets.add(t.policy, t.name, 1),
    datum: InlineDatum(datum),
    reference_script: None,
  }
}

fn attestation_output(policy: PolicyId, name: ByteArray, facts: Data) -> Output {
  Output {
    address: Address {
      payment_credential: Script(
        #"cccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
      ),
      stake_credential: None,
    },
    value: from_lovelace(2000000) |> assets.add(policy, name, 1),
    datum: InlineDatum(facts),
    reference_script: None,
  }
}

fn reference(n: Int, output: Output) -> Input {
  Input {
    output_reference: OutputReference {
      transaction_id: #"0101010101010101010101010101010101010101010101010101010101010101",
      output_index: n,
    },
    output,
  }
}

/// The transaction is valid from `lower` until `upper` (inclusive); none: no finite upper bound.
fn between(lower: Int, upper: Option<Int>) -> Interval<Int> {
  Interval {
    lower_bound: IntervalBound { bound_type: Finite(lower), is_inclusive: True },
    upper_bound: when upper is {
      Some(u) -> IntervalBound { bound_type: Finite(u), is_inclusive: True }
      None ->
        IntervalBound {
          bound_type: interval.PositiveInfinity,
          is_inclusive: True,
        }
    },
  }
}

fn position_of(v: IdentityVector) -> Position {
  expect Some(c) = live_position(live_datum(v.aid, 0))
  c
}

fn registry_of(v: IdentityVector) -> ByteArray {
  let context: Context = context_of(v)
  registry_asset(concrete.hash, concrete.code, context).name
}

/// The facts of the genuine checkpoint of the vector, attested at `attested_at`, as of the establishment event `ee`.
fn facts_of(
  v: IdentityVector,
  ee: Int,
  attested_at: Int,
) -> PresentedAttestation {
  let c = position_of(v)
  PresentedAttestation {
    registry: registry_of(v),
    aid: c.aid,
    attestation: Attestation {
      s: ee,
      d: #"1111111111111111111111111111111111111111111111111111111111111111",
      ee,
      k: c.k,
      n: c.n,
      attested_at,
      count: 6,
    },
  }
}

fn facts_data(p: PresentedAttestation) -> Data {
  freshness.attestation_data(p)
}

/// The contract (the vector's context, the window of ten minutes) spending with the references given, valid from `lower` until `upper`.
fn spends_with(
  v: IdentityVector,
  references: List<Input>,
  lower: Int,
  upper: Option<Int>,
) -> Bool {
  spends_in_window(v, 10, references, lower, upper)
}

/// The same for a contract whose window is `window` minutes.
fn spends_in_window(
  v: IdentityVector,
  window: Int,
  references: List<Input>,
  lower: Int,
  upper: Option<Int>,
) -> Bool {
  let context: Context = context_of(v)
  consumer_attestation_example_test_release.consumer_attestation_example_test_release.spend(
    context,
    params(),
    attestation_policy,
    window,
    None,
    Void,
    OutputReference {
      transaction_id: #"0202020202020202020202020202020202020202020202020202020202020202",
      output_index: 0,
    },
    Transaction {
      ..placeholder,
      reference_inputs: references,
      validity_range: between(lower, upper),
    },
  )
}

/// The checkpoint and the attestation of the facts given, as the two reference inputs.
fn references_of(v: IdentityVector, facts: PresentedAttestation) -> List<Input> {
  [
    reference(0, checkpoint_output(v.asset, live_datum(v.aid, 0))),
    reference(
      1,
      attestation_output(
        attestation_policy,
        attestation_name(facts),
        facts_data(facts),
      ),
    ),
  ]
}

const now: Int = 4_000_000

const ten_minutes: Int = 600_000

/// `wallet_fresh` with the attestation read as a reference input: the genuine checkpoint, an attestation of its establishment event made a minute ago, accepted.
test accepts_an_attestation_of_the_checkpoint_state_within_the_window() {
  let v = vector_transferable_aid()
  let facts = facts_of(v, position_of(v).sn, now - 60_000)
  spends_with(v, references_of(v, facts), now, Some(now + 1_000))
}

/// One attestation, many spends (the model's `spend_keeps_tokens`): the same references serve two transactions.
test the_same_attestation_serves_two_spends() {
  let v = vector_transferable_aid()
  let facts = facts_of(v, position_of(v).sn, now - 60_000)
  let references = references_of(v, facts)
  spends_with(v, references, now, Some(now + 1_000)) && spends_with(
    v,
    references,
    now + 5_000,
    Some(now + 6_000),
  )
}

/// Lean `noAttestation`.
test refuses_a_spend_with_no_attestation() {
  let v = vector_transferable_aid()
  let facts = facts_of(v, position_of(v).sn, now - 60_000)
  spends_with(v, references_of(v, facts), now, Some(now + 1_000)) && !spends_with(
    v,
    [reference(0, checkpoint_output(v.asset, live_datum(v.aid, 0)))],
    now,
    Some(now + 1_000),
  )
}

/// Lean `notCheckpointState`, `attestation_stops_matching_after_advance`: the facts name another establishment event than the checkpoint's
/// (the position after the checkpoint's own stands for a state the checkpoint is not in).
test refuses_an_attestation_of_the_state_before_an_advance() {
  let v = vector_transferable_aid()
  let facts = facts_of(v, position_of(v).sn, now - 60_000)
  let other_state = facts_of(v, position_of(v).sn + 1, now - 60_000)
  spends_with(v, references_of(v, facts), now, Some(now + 1_000)) && !spends_with(
    v,
    references_of(v, other_state),
    now,
    Some(now + 1_000),
  )
}

/// Lean `tooOld`, `one_attestation_two_maximum_ages`: the window is the contract's ten minutes, measured to the upper bound.
test refuses_an_attestation_older_than_the_window_at_the_upper_bound() {
  let v = vector_transferable_aid()
  let facts = facts_of(v, position_of(v).sn, now)
  spends_with(v, references_of(v, facts), now, Some(now + ten_minutes)) && !spends_with(
    v,
    references_of(v, facts),
    now,
    Some(now + ten_minutes + 1),
  )
}

/// A token of another policy is no attestation of this contract.
test refuses_a_token_of_another_policy() {
  let v = vector_transferable_aid()
  let facts = facts_of(v, position_of(v).sn, now - 60_000)
  let other = #"b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8b8"
  spends_with(v, references_of(v, facts), now, Some(now + 1_000)) && !spends_with(
    v,
    [
      reference(0, checkpoint_output(v.asset, live_datum(v.aid, 0))),
      reference(
        1,
        attestation_output(other, attestation_name(facts), facts_data(facts)),
      ),
    ],
    now,
    Some(now + 1_000),
  )
}

/// The datum carries no authority: facts the token's name does not hash to are not minted.
test refuses_facts_that_the_token_name_does_not_hash_to() {
  let v = vector_transferable_aid()
  let facts = facts_of(v, position_of(v).sn, now - 60_000)
  let forged = facts_of(v, position_of(v).sn, now - 1_000)
  spends_with(v, references_of(v, facts), now, Some(now + 1_000)) && !spends_with(
    v,
    [
      reference(0, checkpoint_output(v.asset, live_datum(v.aid, 0))),
      reference(
        1,
        attestation_output(
          attestation_policy,
          attestation_name(facts),
          facts_data(forged),
        ),
      ),
    ],
    now,
    Some(now + 1_000),
  )
}

/// A transaction with no finite upper bound cannot be judged: it is refused before `fresh`.
test refuses_a_transaction_without_a_finite_upper_bound() {
  let v = vector_transferable_aid()
  let facts = facts_of(v, position_of(v).sn, now - 60_000)
  spends_with(v, references_of(v, facts), now, Some(now + 1_000)) && !spends_with(
    v,
    references_of(v, facts),
    now,
    None,
  )
}

/// Lean `one_attestation_two_maximum_ages` (R20): one attestation at one upper bound, two windows on the two sides of its age. The
/// attestation is seven minutes old at the upper bound: the contract of five minutes refuses it (`tooOld`), the contract of ten accepts.
test one_attestation_two_windows_on_both_sides_of_its_age() {
  let v = vector_transferable_aid()
  let upper = now + 1_000
  let facts = facts_of(v, position_of(v).sn, upper - 420_000)
  let references = references_of(v, facts)
  !spends_in_window(v, 5, references, now, Some(upper)) && spends_in_window(
    v,
    10,
    references,
    now,
    Some(upper),
  ) && spends_in_window(v, 7, references, now, Some(upper)) && !spends_in_window(
    v,
    6,
    references,
    now,
    Some(upper),
  )
}

/// The facts of the datum as the output holds them are what the name hashes: a datum that differs from the genuine record in the domain
/// tag alone, beside the genuine token, is no attestation, though every other field is the genuine one.
test refuses_a_datum_that_differs_from_the_record_only_in_its_domain_tag() {
  let v = vector_transferable_aid()
  let facts = facts_of(v, position_of(v).sn, now - 60_000)
  let genuine = facts_data(facts)
  let other_tag = when builtin.un_constr_data(genuine) is {
    Pair(index, [_, ..rest]) ->
      builtin.constr_data(index, [builtin.b_data(#""), ..rest])
    _ -> fail
  }
  spends_with(v, references_of(v, facts), now, Some(now + 1_000)) && !spends_with(
    v,
    [
      reference(0, checkpoint_output(v.asset, live_datum(v.aid, 0))),
      reference(
        1,
        attestation_output(
          attestation_policy,
          attestation_name(facts),
          other_tag,
        ),
      ),
    ],
    now,
    Some(now + 1_000),
  )
}
