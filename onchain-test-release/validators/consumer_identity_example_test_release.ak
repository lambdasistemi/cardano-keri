//// The test release of the example relying contract (#343): the same predicate
//// as `consumer_identity_example` with the test release's waiting time as its
//// compiled constant. A registry is its release: the shipped release keeps 300,000
//// milliseconds, and this contract is another release whose waiting time is short
//// enough for the local-chain specifications to wait. It belongs to a project of
//// its own, outside the shipped blueprint, and no switch of the shipped binary or
//// of its validators selects it. Not for mainnet.

use aiken/collection/list
use aiken/interval.{Finite}
use cardano/transaction.{OutputReference, Transaction}
use cardano_keri/consumer.{Context, Environment, Params, consumable_holding}
use cardano_keri/consumer_checkpoint_datum as decoder
use cardano_keri/consumer_identity_bytes as concrete

/// The test release's waiting time W: 3 seconds, 3,000 milliseconds, thirty of the local chain's 100 ms slots, past the time the next reading takes to build.
const test_release_waiting_time: Int = 3_000

/// The earliest time the transaction can be valid at; the chain is at or past it.
fn now_of(tx: Transaction) -> Int {
  expect Finite(lower) = tx.validity_range.lower_bound.bound_type
  if tx.validity_range.lower_bound.is_inclusive {
    lower
  } else {
    lower + 1
  }
}

validator consumer_identity_example_test_release(
  context: Context,
  params: Params,
) {
  spend(
    _datum: Option<Data>,
    _redeemer: Data,
    _self: OutputReference,
    tx: Transaction,
  ) {
    let environment = Environment {
      network: context.network,
      release: Some(context.release),
      checkpoint_credential: Some(context.checkpoint_credential),
    }
    let now = now_of(tx)
    params.w == test_release_waiting_time && list.any(
      tx.reference_inputs,
      fn(input) {
        consumable_holding(
          concrete.hash,
          concrete.code,
          concrete.key_of,
          decoder.decode,
          context,
          environment,
          params,
          now,
          input.output,
        )
      },
    )?
  }

  else(_) {
    fail
  }
}
