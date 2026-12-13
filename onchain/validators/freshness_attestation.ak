//// The attestation minting policy of checkpoint freshness (#731, slice 2): one token states that witness-signed key-state
//// replies of an identifier's witnesses all equal the identifier's checkpoint, at a date.
////
//// Applied only to the two release constants the registries share (the Singular state policy and the application policy),
//// never to a registry: the registry and the identifier are bound by the token name (D1), so a policy hash serves every
//// registry created by the release, with no new registration (D8).
////
//// A mint requires the replies the redeemer carries to pass `freshness_mint.mint_verdict` and mints exactly one unit of one
//// name, the token name of the attested facts (`freshness.attestation_name`, D14). A burn is any transaction whose
//// quantities under this policy are all negative: nothing else is checked, the ledger enforces that the burner holds the
//// tokens (D14).
////
//// Trust note: the policy attests that witnesses' signed replies equal the checkpoint at a date. A token says nothing about
//// whether the checkpoint is right about the world (the model's R9: it attests that the checkpoint is right, never that it
//// is wrong).

use aiken/collection/dict
use cardano/assets.{PolicyId, tokens}
use cardano/transaction.{Transaction}
use cardano_keri/burns.{all_burns}
use cardano_keri/freshness.{attestation_name}
use cardano_keri/freshness_mint.{MintRedeemer, Minted, Refused, mint_verdict}

validator freshness_attestation(
  state_policy: PolicyId,
  application_policy: PolicyId,
) {
  mint(redeemer: Data, policy_id: PolicyId, tx: Transaction) {
    let entries = dict.to_pairs(tokens(tx.mint, policy_id))
    if all_burns(entries) {
      True
    } else {
      expect request: MintRedeemer = redeemer
      when
        mint_verdict(
          state_policy,
          application_policy,
          request,
          tx.reference_inputs,
          tx.validity_range,
        )
      is {
        // exactly one entry under this policy, at quantity one, named by the attested facts
        Minted(attested) ->
          when entries is {
            [Pair(name, 1)] -> name == attestation_name(attested)
            _ -> False
          }
        Refused(_) -> False
      }
    }
  }

  else(_) {
    fail
  }
}
