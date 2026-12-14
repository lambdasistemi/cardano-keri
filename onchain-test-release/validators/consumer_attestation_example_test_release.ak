//// The test release of the example consumer of the freshness attestation (#731, slice 3a): a relying contract that spends only
//// when the registry's checkpoint is consumable and an attestation of that checkpoint, read as a reference input beside it, is
//// fresh enough.
////
//// It is parameterised like the wallet of the design (R20): the window in minutes, no minimum count of witnesses, the
//// establishment comparison (`wallet_fresh`). It authenticates the checkpoint with the consumer predicate of the registry
//// (`consumable_holding`, the waiting time W of its own release) and applies the check of the attestation library with the
//// attestation read as a reference input: neither the token nor its holder is read beyond that, and reading spends nothing, so
//// one attestation serves many spends.
////
//// The facts of the attestation are the inline datum of the output that holds its token (D17). The datum carries no authority:
//// `wallet_fresh` hashes it and finds the token of that name under the attestation policy, so a datum the name does not hash to
//// only fails to match.
////
//// A transaction with no finite upper bound cannot be judged and is refused before `wallet_fresh`.
////
//// It belongs to the test release, a project of its own outside the shipped blueprint: the shipped binary and its validators do
//// not select it. Not for mainnet.

use aiken/builtin
use aiken/collection/dict
use aiken/collection/list
use aiken/interval.{Finite}
use cardano/assets.{PolicyId, quantity_of, tokens}
use cardano/transaction.{
  InlineDatum, Input, Output, OutputReference, Transaction,
}
use cardano_keri/consumer.{
  Context, Environment, Params, consumable_holding, registry_asset,
}
use cardano_keri/consumer_checkpoint_datum as decoder
use cardano_keri/consumer_identity_bytes as concrete
use cardano_keri/freshness.{
  Accepted, Attestation, Keys, PresentedAttestation, attestation_domain,
  wallet_fresh,
}

/// The test release's waiting time W: 3 seconds, 3,000 milliseconds, as the test release of the identity example fixes it.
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

/// The last instant the transaction is valid at, when its upper bound is finite.
fn upper_of(tx: Transaction) -> Option<Int> {
  when tx.validity_range.upper_bound.bound_type is {
    Finite(upper) ->
      if tx.validity_range.upper_bound.is_inclusive {
        Some(upper)
      } else {
        Some(upper - 1)
      }
    _ -> None
  }
}

/// The record of the facts the token name hashes (D1), which is the datum of the output that holds the token (D17): the domain tag of
/// the name, the registry, the identifier and the attestation, in the order the name is hashed.
type FactsRecord {
  domain: ByteArray,
  registry: ByteArray,
  aid: ByteArray,
  s: Int,
  d: ByteArray,
  ee: Int,
  k: Keys,
  n: Keys,
  attested_at: Int,
  count: Int,
}

/// The attestation presented: the inline datum of the first reference input that holds a token of the attestation policy.
fn presented_in(
  policy: PolicyId,
  inputs: List<Input>,
) -> Option<PresentedAttestation> {
  when
    list.find(
      inputs,
      fn(input) { !dict.is_empty(tokens(input.output.value, policy)) },
    )
  is {
    Some(input) ->
      when input.output.datum is {
        InlineDatum(facts) -> {
          expect record: FactsRecord = facts
          // the datum as it was read, the whole record and its tag, must hash to the name of a token of the policy that this output holds:
          // nothing is parsed and then replaced before the hash
          let name = builtin.blake2b_256(builtin.serialise_data(facts))
          if quantity_of(input.output.value, policy, name) > 0 && record.domain == attestation_domain {
            Some(
              PresentedAttestation {
                registry: record.registry,
                aid: record.aid,
                attestation: Attestation {
                  s: record.s,
                  d: record.d,
                  ee: record.ee,
                  k: record.k,
                  n: record.n,
                  attested_at: record.attested_at,
                  count: record.count,
                },
              },
            )
          } else {
            None
          }
        }
        _ -> None
      }
    None -> None
  }
}

validator consumer_attestation_example_test_release(
  context: Context,
  params: Params,
  attestation_policy: PolicyId,
  window_minutes: Int,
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
    when upper_of(tx) is {
      None -> False
      Some(upper) -> {
        let registry = registry_asset(concrete.hash, concrete.code, context).name
        let presented = presented_in(attestation_policy, tx.reference_inputs)
        let held: List<Output> = list.map(
          tx.reference_inputs,
          fn(input) { input.output },
        )
        params.w == test_release_waiting_time && list.any(
          tx.reference_inputs,
          fn(input) {
            and {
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
              ),
              when input.output.datum is {
                InlineDatum(checkpoint) ->
                  wallet_fresh(
                    attestation_policy,
                    registry,
                    window_minutes,
                    upper,
                    presented,
                    checkpoint,
                    held,
                  ) == Accepted
                _ -> False
              },
            }
          },
        )?
      }
    }
  }

  else(_) {
    fail
  }
}
