//// The claim policy: it attests one claim of a missing outgoing quorum, under the asset name of the claim's
//// checkpoint, spent reference and successor index. A mint handler only: Burn needs no evidence, and every own name
//// other than the attested one is strictly negative.

use aiken/collection/dict
use aiken/collection/list
use cardano/assets.{PolicyId, quantity_of, tokens}
use cardano/transaction.{Transaction}
use cardano_keri/checkpoint/claim.{ClaimRequest, claim_name, claim_ok}

type Redeemer {
  Attest { request: ClaimRequest }
  Burn
}

validator suspension_claim(_version: Int, event_policy: PolicyId) {
  mint(redeemer: Data, policy_id: PolicyId, tx: Transaction) {
    expect action: Redeemer = redeemer
    let own = dict.to_pairs(tokens(tx.mint, policy_id))
    when action is {
      Burn -> list.all(own, fn(Pair(_, quantity)) { quantity < 0 })
      Attest { request } -> {
        let name = claim_name(
          request.checkpoint_policy,
          request.spent,
          request.successor_index,
        )
        and {
          claim_ok(event_policy, request, tx),
          quantity_of(tx.mint, policy_id, name) == 1,
          list.all(
            own,
            fn(Pair(own_name, quantity)) { own_name == name || quantity < 0 },
          ),
        }
      }
    }
  }

  else(_) {
    fail
  }
}
