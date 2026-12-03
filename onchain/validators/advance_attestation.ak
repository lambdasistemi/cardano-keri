//// The change policy of the two-policy advance (rotation, freeze and depositing rotation): for each claim named in its
//// redeemer, the spent checkpoint's datum transition to the output at the claimed successor index, with the fact
//// policy's asset at +1 in the same mint field. The asset name is the digest of the claim: action, checkpoint policy,
//// spent reference and successor index. A mint handler only; Burn needs no evidence.

use aiken/builtin
use aiken/collection/dict
use aiken/collection/list
use aiken/crypto.{blake2b_256}
use cardano/address.{Credential, Script}
use cardano/assets.{PolicyId, quantity_of, tokens}
use cardano/transaction.{InlineDatum, OutputReference, Transaction, find_input}
use cardano_keri/application/configuration.{configuration_of}
use cardano_keri/checkpoint/advance.{AdvanceEvidence, verified_indices}
use cardano_keri/checkpoint/attest.{
  validate_advance_change, validate_freeze_change,
}
use cardano_keri/checkpoint/datum.{Live}
use cardano_keri/checkpoint/observer.{
  FreezeEvidence, ObserverEnvelope, observe_advance, observe_freeze,
}
use singular_state/preimage.{RegistryIdentity}

type Claimed {
  tag: ByteArray,
  action: Int,
  checkpoint_policy: PolicyId,
  spent: OutputReference,
  successor_index: Int,
}

type Claim {
  envelope: ObserverEnvelope,
  successor_index: Int,
}

type Redeemer {
  Issue { claims: List<Claim> }
  Burn
}

fn name_of(c: Claim) -> ByteArray {
  let envelope = c.envelope
  expect Some(spent) = envelope.claim.own_ref
  let claim: Data = Claimed {
    tag: "cardano-keri/advance/v1",
    action: envelope.claim.action,
    checkpoint_policy: envelope.claim.checkpoint_policy,
    spent,
    successor_index: c.successor_index,
  }
  blake2b_256(builtin.serialise_data(claim))
}

fn change_mint(
  action: Redeemer,
  event_policy: PolicyId,
  policy_id: PolicyId,
  tx: Transaction,
) -> Bool {
  let own = dict.to_pairs(tokens(tx.mint, policy_id))
  when action is {
    Burn -> list.all(own, fn(Pair(_, quantity)) { quantity < 0 })
    Issue { claims } -> {
      let names = list.map(claims, name_of)
      and {
        !list.is_empty(claims),
        list.length(list.unique(names)) == list.length(names),
        list.all(
          claims,
          fn(c) {
            let envelope = c.envelope
            if envelope.claim.action == observe_freeze {
              validate_freeze_change(
                event_policy,
                envelope,
                c.successor_index,
                tx,
              )
            } else {
              envelope.claim.action == observe_advance && validate_advance_change(
                event_policy,
                envelope,
                c.successor_index,
                tx,
              )
            }
          },
        ),
        list.all(names, fn(name) { quantity_of(tx.mint, policy_id, name) == 1 }),
        list.all(
          own,
          fn(Pair(name, quantity)) {
            if list.has(names, name) {
              True
            } else {
              quantity < 0
            }
          },
        ),
      }
    }
  }
}

validator advance_attestation(_version: Int, event_policy: PolicyId) {
  mint(redeemer: Data, policy_id: PolicyId, tx: Transaction) {
    expect action: Redeemer = redeemer
    change_mint(action, event_policy, policy_id, tx)
  }

  else(_) {
    fail
  }
}

type JointClaim {
  claim: Claim,
  outgoing_receipts: List<(Int, ByteArray)>,
}

type JointRedeemer {
  Confirm { claims: List<JointClaim> }
  BurnConfirmed
}

/// Outgoing receipts use positions in the spent roster. A receipt by a
/// retained witness can be presented with its position in each roster.
fn confirm(
  fault_bound: Int,
  checkpoint: Credential,
  entry: JointClaim,
  tx: Transaction,
) -> Claim {
  let envelope = entry.claim.envelope
  expect checkpoint == Script(envelope.claim.checkpoint_policy)
  expect Some(ref) = envelope.claim.own_ref
  expect Some(input) = find_input(tx.inputs, ref)
  expect InlineDatum(raw) = input.output.datum
  expect Live { keys, .. } = datum.read(raw)
  let rotation = if envelope.claim.action == observe_freeze {
    expect evidence: FreezeEvidence = envelope.payload
    evidence.rotation
  } else {
    expect evidence: AdvanceEvidence = envelope.payload
    evidence
  }
  let roster = keys.witnesses
  expect list.unique(roster) == roster
  let positions = verified_indices(
    roster,
    rotation.event_bytes,
    entry.outgoing_receipts,
  )
  expect list.length(positions) >= ( list.length(roster) + fault_bound ) / 2 + 1
  entry.claim
}

/// The installed checkpoint commits to this applied policy via advance_hash.
/// Registry genesis fixes that checkpoint credential in its authenticated record.
validator joint_advance(
  application_policy: PolicyId,
  registry: RegistryIdentity,
  event_policy: PolicyId,
) {
  mint(redeemer: Data, policy_id: PolicyId, tx: Transaction) {
    expect joint: JointRedeemer = redeemer
    let action = when joint is {
      Confirm { claims } -> {
        expect Some(record) = configuration_of(
          application_policy,
          registry,
          tx.reference_inputs,
        )
        expect Some(fault_bound) = record.max_equivocators
        Issue {
          claims: list.map(
            claims,
            fn(c) { confirm(fault_bound, record.checkpoint_credential, c, tx) },
          ),
        }
      }
      BurnConfirmed -> Burn
    }
    change_mint(action, event_policy, policy_id, tx)
  }

  else(_) {
    fail
  }
}
